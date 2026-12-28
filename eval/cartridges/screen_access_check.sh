#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
ID="com.tylerjnewman.claret.check.$$"
trap 'rm -rf "$WORK_DIR"; defaults delete "$ID" >/dev/null 2>&1 || true' EXIT

for build in 1 2; do
  app="$WORK_DIR/$build/Check.app"
  mkdir -p "$app/Contents/MacOS"
  printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleExecutable</key><string>check</string><key>CFBundleVersion</key><string>%s</string></dict></plist>' "$ID" "$build" > "$app/Contents/Info.plist"
  clang -std=c23 -fobjc-arc -Wall -Wextra -I"$ROOT_DIR/blood" -framework AppKit -framework ApplicationServices -framework Carbon -framework Security \
    "$ROOT_DIR/eval/cartridges/screen_access_check.m" -o "$app/Contents/MacOS/check"
  codesign --force --sign - "$app" 2>/dev/null
done

failed=0
expect() {
  local got
  got="$("$WORK_DIR/$1/Check.app/Contents/MacOS/check" "$2")"
  if [[ "$got" == "$3" ]]; then echo "ok: $4"; else echo "FAILED: $4 (it said $got)"; failed=1; fi
}
expect 1 refused no "a first use gets the steps to turn Claret on"
expect 1 allowed allowed "access is seen"
expect 1 refused no "the same build losing access gets the steps to turn Claret on"
expect 2 refused updated "a new build that is refused says Claret was updated"
expect 2 refused updated "and keeps saying so until access is back"
expect 2 allowed allowed "access is seen for the new build"
expect 2 refused no "the new build is now the one remembered"
expect 1 refused updated "going back to an older build counts as a change too"
exit "$failed"
