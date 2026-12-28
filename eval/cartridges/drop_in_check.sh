#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -Wno-deprecated-declarations -I"$ROOT_DIR/blood" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
  "$ROOT_DIR/eval/cartridges/drop_in_check.m" -o "$WORK_DIR/drop_in_check"
mkdir "$WORK_DIR/home"
HOME="$WORK_DIR/home" SECRET_FOR_CHECK=1 "$WORK_DIR/drop_in_check" "$ROOT_DIR/docs/example-drop-in/count"
