#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "Usage: downloads/pack.sh NAME FOLDER ZIP URL" >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -Wno-unused-function -I"$ROOT_DIR/blood" -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
  "$ROOT_DIR/downloads/pack.m" -o "$WORK_DIR/pack"
rm -f "$3"
ditto -c -k --norsrc --noextattr "$2" "$3"
"$WORK_DIR/pack" "$1" "$2" "$3" "$4"
