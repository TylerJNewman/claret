#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
ditto "$ROOT_DIR/docs/example-drop-in/count" "$WORK_DIR/got"
printf 'Got\nCounts words\n' > "$WORK_DIR/got/card"
printf '\nimport time\ntime.sleep(0.4)\n' >> "$WORK_DIR/got/run"
pack() { bash "$ROOT_DIR/downloads/pack.sh" "$1" "$WORK_DIR/got" "$WORK_DIR/$1.zip" "file://$WORK_DIR/$1.zip"; }
{
  sed '/static const/,$d' "$ROOT_DIR/downloads/gets.h"
  echo 'static const bc_get_t BC_GETS[] = {'
  pack got
  pack fake
  pack gone
  printf '};\n#endif\n'
} > "$WORK_DIR/gets.h"
printf 'x' | dd of="$WORK_DIR/fake.zip" bs=1 seek=40 conv=notrunc 2>/dev/null
rm "$WORK_DIR/gone.zip"
clang -DBC_GETS_FILE="\"$WORK_DIR/gets.h\"" -std=c23 -fobjc-arc -Wall -Wextra -Wno-deprecated-declarations -I"$ROOT_DIR/blood" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
  "$ROOT_DIR/eval/cartridges/drop_in_check.m" -o "$WORK_DIR/drop_in_check"
mkdir "$WORK_DIR/home"
HOME="$WORK_DIR/home" SECRET_FOR_CHECK=1 "$WORK_DIR/drop_in_check" "$ROOT_DIR/docs/example-drop-in/count"
