#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${1:-$HOME/Applications/Claret.app}"
OUT_DIR="${2:-$(mktemp -d)}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$OUT_DIR"
codesign -dvvv "$APP" 2>&1 | grep '^CDHash='
clang -std=c23 -fobjc-arc -Wall -Wextra -framework AppKit -framework ApplicationServices -framework Carbon \
  "$ROOT_DIR/eval/cartridges/mark_installed.m" -o "$WORK_DIR/mark_installed"
echo "Evidence goes to $OUT_DIR"
"$WORK_DIR/mark_installed" "$APP" "$OUT_DIR"
