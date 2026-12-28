#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: packaging/sign-app.sh Claret.app [identity]" >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$1"
IDENTITY="${2:--}"
ID="com.tylerjnewman.claret"

args=(--force --sign "$IDENTITY")
app_args=(--identifier "$ID")
known="$(security find-identity -v -p codesigning | grep -iF -- "$IDENTITY" || true)"
if [[ "$IDENTITY" != "-" && "$known" == *"Developer ID Application:"* ]]; then
  args+=(--options runtime --timestamp)
  app_args+=(--entitlements "$ROOT_DIR/packaging/claret.entitlements")
fi

codesign "${args[@]}" "$APP/Contents/MacOS/libclaret_ui.dylib"
codesign "${args[@]}" "${app_args[@]}" "$APP"
codesign --verify --deep --strict "$APP"
