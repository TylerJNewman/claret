#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -I"$ROOT_DIR/blood" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
  "$ROOT_DIR/eval/cartridges/ask_check.m" -o "$WORK_DIR/ask_check"
mkdir -p "$WORK_DIR/home/.local/bin"
CFFIXED_USER_HOME="$WORK_DIR/home" "$WORK_DIR/ask_check"
