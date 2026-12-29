#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE/out/terminal}"
IDENTITY="${2:--}"
APPS="${TERMINAL_APPS_SOURCE:-$HERE/src/apps.m}"
FLAGS=()
if [[ -n "${TERMINAL_CHECK_SHELL:-}" ]]; then
  FLAGS=(-include "$HERE/tests/check_shell.h" "-DCHECK_SHELL=\"$TERMINAL_CHECK_SHELL\"")
fi
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Os -flto -Wall -Wextra ${FLAGS[@]+"${FLAGS[@]}"} -I"$HERE/src" -mmacosx-version-min=14.0 \
  -framework AppKit -framework Carbon -Wl,-dead_strip -Wl,-sectcreate,__TEXT,__info_plist,"$HERE/src/Info.plist" \
  "$HERE/src/main.m" "$HERE/src/names.m" "$HERE/src/rules.m" "$HERE/src/run.m" "$APPS" -o "$WORK_DIR/run"
strip -x "$WORK_DIR/run"
codesign --force --sign "$IDENTITY" --identifier claret-terminal --options runtime --entitlements "$HERE/../../downloads/controls_apps.entitlements" "$WORK_DIR/run"
mkdir -p "$OUT"
cp "$HERE/card" "$OUT/card"
mv -f "$WORK_DIR/run" "$OUT/run"
echo "Built $OUT ($(stat -f %z "$OUT/run") bytes)"
