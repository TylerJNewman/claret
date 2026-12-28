#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -I"$ROOT_DIR/blood" -framework AppKit -framework Carbon \
  "$ROOT_DIR/eval/command_check.m" -o "$WORK_DIR/command_check"
"$WORK_DIR/command_check"
