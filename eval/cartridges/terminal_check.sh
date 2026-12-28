#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -I"$ROOT_DIR/blood" -I"$ROOT_DIR/blood/mac" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
  "$ROOT_DIR/eval/cartridges/terminal_check.m" -o "$WORK_DIR/terminal_check"
mkdir -p "$WORK_DIR/home"
env -u ZDOTDIR HOME="$WORK_DIR/home" CFFIXED_USER_HOME="$WORK_DIR/home" "$WORK_DIR/terminal_check"
