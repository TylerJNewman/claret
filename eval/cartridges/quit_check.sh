#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -I"$ROOT_DIR/blood" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
  "$ROOT_DIR/eval/cartridges/quit_check.m" -o "$WORK_DIR/quit_check"
for how in fine big slow hang click spin; do
  app="$WORK_DIR/$how.app/Contents"
  mkdir -p "$app/MacOS"
  cp "$WORK_DIR/quit_check" "$app/MacOS/$how"
  plutil -create xml1 "$app/Info.plist"
  plutil -insert CFBundleIdentifier -string "test.claret.$how" "$app/Info.plist"
  plutil -insert CFBundleExecutable -string "$how" "$app/Info.plist"
  plutil -insert CFBundleName -string "$how" "$app/Info.plist"
done
"$WORK_DIR/quit_check" "$WORK_DIR"
