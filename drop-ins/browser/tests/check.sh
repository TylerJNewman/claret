#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -framework Foundation -lsqlite3 "$HERE/check.m" -o "$WORK_DIR/check"
"$WORK_DIR/check"
python3 "$HERE/talk.py"
