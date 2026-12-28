#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -Wno-unused-function -framework AppKit -framework Carbon "$HERE/check.m" -o "$WORK_DIR/check"
mkdir "$WORK_DIR/home"
env -u ZDOTDIR HOME="$WORK_DIR/home" CFFIXED_USER_HOME="$WORK_DIR/home" "$WORK_DIR/check"
python3 "$HERE/talk.py"
