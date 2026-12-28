#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=gnu2x -O2 -Wall -Wextra -Wno-unused-function "$ROOT_DIR/eval/cartridges/mark_shape_check.c" -lm -o "$WORK_DIR/mark_shape_check"
"$WORK_DIR/mark_shape_check"
clang -std=c23 -fobjc-arc -Wall -Wextra -I"$ROOT_DIR/blood" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
  "$ROOT_DIR/eval/cartridges/mark_check.m" -o "$WORK_DIR/mark_check"
"$WORK_DIR/mark_check" "$@"
