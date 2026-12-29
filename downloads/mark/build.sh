#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 4 ]]; then
  echo "Usage: downloads/mark/build.sh FOLDER [version] [identity] [notarytool-profile]" >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="$1"
VERSION="${2:-1}"
IDENTITY="${3:--}"
PROFILE="${4:-}"
APP="$OUT/Mark.app"

[[ ! -e "$OUT" ]] || { echo "$OUT is already there" >&2; exit 1; }
mkdir -p "$APP/Contents/MacOS"
clang -Oz -flto -std=c23 -fobjc-arc -Wall -Wextra -mmacosx-version-min=15.0 -I"$ROOT_DIR/blood" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore -Wl,-dead_strip \
  "$ROOT_DIR/downloads/mark/app.m" -o "$APP/Contents/MacOS/mark"
strip -x "$APP/Contents/MacOS/mark"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Mark</string>
    <key>CFBundleExecutable</key><string>mark</string>
    <key>CFBundleIdentifier</key><string>com.tylerjnewman.claret.mark</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
args=(--force --sign "$IDENTITY" --identifier com.tylerjnewman.claret.mark --options runtime)
known="$(security find-identity -v -p codesigning | grep -iF -- "$IDENTITY" || true)"
if [[ "$IDENTITY" != "-" && "$known" == *"Developer ID Application:"* ]]; then
  args+=(--timestamp)
fi
codesign "${args[@]}" "$APP"
codesign --verify --strict "$APP"
if [[ -n "$PROFILE" ]]; then
  SENT="$(mktemp -d)"
  trap 'rm -rf "$SENT"' EXIT
  bash "$ROOT_DIR/packaging/notarize.sh" "$APP" "$SENT/Mark.zip" "$PROFILE"
fi
printf 'Mark Up the Screen\nType mark, or press ⌃⌥M\n' > "$OUT/card"
printf '#!/bin/sh\nexec "$PWD/Mark.app/Contents/MacOS/mark"\n' > "$OUT/run"
chmod +x "$OUT/run"
