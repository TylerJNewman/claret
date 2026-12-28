#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "Usage: packaging/notarize.sh Claret.app Claret.zip notarytool-profile" >&2
  exit 2
fi

APP="$1"
ZIP="$2"
PROFILE="$3"

signature="$(codesign -dvv "$APP" 2>&1)"
if [[ "$signature" != *"Authority=Developer ID Application:"* || "$signature" != *"(runtime)"* ]]; then
  echo "Sign $APP with a Developer ID first: packaging/sign-app.sh" >&2
  exit 1
fi

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose "$APP"
shasum -a 256 "$ZIP"
