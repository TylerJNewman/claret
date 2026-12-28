#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
CHECK=()
if [[ "${1:-}" == "--full" ]]; then
  CHECK=(-DCHECK_FULL)
fi
clang -std=c23 -fobjc-arc -Wall -Wextra -Wno-deprecated-declarations ${CHECK[@]+"${CHECK[@]}"} -I"$ROOT_DIR/blood" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore -framework CoreMedia -framework CoreVideo \
  "$ROOT_DIR/eval/cartridges/record_check.m" -o "$WORK_DIR/record_check"
TMPDIR="$WORK_DIR/" "$WORK_DIR/record_check" "$@"
