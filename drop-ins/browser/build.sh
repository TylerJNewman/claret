#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE/out/browser}"
IDENTITY="${2:--}"
TABS="${BROWSER_TABS_SOURCE:-$HERE/src/tabs.m}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Os -flto -Wall -Wextra -I"$HERE/src" -mmacosx-version-min=14.0 \
  -framework AppKit -framework Carbon -lsqlite3 -Wl,-dead_strip -Wl,-sectcreate,__TEXT,__info_plist,"$HERE/src/Info.plist" \
  "$HERE/src/main.m" "$HERE/src/find.m" "$HERE/src/saved.m" "$TABS" -o "$WORK_DIR/run"
strip -x "$WORK_DIR/run"
codesign --force --sign "$IDENTITY" --identifier claret-browser --options runtime --entitlements "$HERE/../../downloads/controls_apps.entitlements" "$WORK_DIR/run"
mkdir -p "$OUT"
cp "$HERE/card" "$OUT/card"
mv -f "$WORK_DIR/run" "$OUT/run"
echo "Built $OUT ($(stat -f %z "$OUT/run") bytes)"
