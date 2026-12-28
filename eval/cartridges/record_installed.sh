#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${1:-$HOME/Applications/Claret.app}"
OUT_DIR="${2:-$(mktemp -d)}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$OUT_DIR"
codesign -dvvv "$APP" 2>&1 | grep '^CDHash='
clang -std=c23 -fobjc-arc -Wall -Wextra -Wno-unused-function -Wno-deprecated-declarations \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework AVFoundation -framework CoreMedia \
  "$ROOT_DIR/eval/cartridges/record_installed.m" -o "$WORK_DIR/record_installed"
echo "Evidence goes to $OUT_DIR"
"$WORK_DIR/record_installed" "$APP" "$OUT_DIR"
bash "$ROOT_DIR/eval/cartridges/mark_judge.sh" video "$OUT_DIR/recording.mp4"
