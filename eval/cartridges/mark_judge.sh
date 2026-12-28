#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
FLAGS=(-std=c23 -fobjc-arc -Wall -Wextra -Wno-deprecated-declarations -I"$ROOT_DIR/blood" -framework AppKit -framework AVFoundation -framework CoreMedia)
if [[ $# -gt 0 ]]; then
  clang "${FLAGS[@]}" "$ROOT_DIR/eval/cartridges/mark_judge.m" -o "$WORK_DIR/mark_judge"
  "$WORK_DIR/mark_judge" "$@"
else
  clang "${FLAGS[@]}" -Wno-unused-function -framework ApplicationServices -framework Carbon -framework QuartzCore -framework Vision \
    "$ROOT_DIR/eval/cartridges/mark_judge_check.m" -o "$WORK_DIR/mark_judge_check"
  "$WORK_DIR/mark_judge_check" "${MARK_PICTURES:-$WORK_DIR}"
fi
