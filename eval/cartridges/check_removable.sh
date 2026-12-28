#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
BLOOD_BIN="${BLOOD_BIN:-$HOME/.blood/bin/blood}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

copy_claret() {
  mkdir -p "$1"
  rsync -a --exclude '*.dylib' --exclude claret --exclude plugged.blood "$ROOT_DIR/blood/" "$1/"
}

builds() {
  bash "$ROOT_DIR/plug.sh" "$1" && (cd "$1" && "$BLOOD_BIN" check && "$BLOOD_BIN" test)
}

check_without() {
  local copy="$WORK_DIR/without $1"
  copy_claret "$copy"
  rm -rf "${copy:?}/cartridges/$1"
  builds "$copy"
}

check_example() {
  local copy="$WORK_DIR/example"
  copy_claret "$copy"
  cp -R "$ROOT_DIR/docs/example-cartridge/count" "$copy/cartridges/count"
  builds "$copy"
  grep -q '"count"' "$copy/plugged.blood"
}

refuses() {
  local copy="$WORK_DIR/refuses $1" file="$2" line="$3"
  mkdir -p "$copy/cartridges"
  cp -R "$ROOT_DIR/docs/example-cartridge/count" "$copy/cartridges/count"
  mkdir "$copy/cartridges/other"
  sed 's/cartridge\.count/cartridge.other/' "$copy/cartridges/count/count.blood" >"$copy/cartridges/other/other.blood"
  bash "$ROOT_DIR/plug.sh" "$copy" || return 1
  printf '%s\n' "$line" >>"$copy/cartridges/count/$file"
  ! bash "$ROOT_DIR/plug.sh" "$copy"
}

names=()
pids=()
start() {
  while (( $(jobs -rp | wc -l) >= ${CHECK_JOBS:-4} )); do sleep 0.2; done
  local name="$1"
  shift
  "$@" >"$WORK_DIR/${#names[@]}.log" 2>&1 &
  names+=("$name")
  pids+=("$!")
}

for dir in "$ROOT_DIR"/blood/cartridges/*/; do
  name="$(basename "$dir")"
  start "Claret builds and passes without $name" check_without "$name"
done
start "the example cartridge plugs in" check_example
start "a cartridge can't use Claret's own code" refuses core count.blood 'priv fn x() -> u64 { claret.max_result_rows() }'
start "a cartridge can't use another cartridge" refuses other count.blood 'priv fn x() -> cartridge.Card { cartridge.other.card() }'
start "a cartridge can't leave its namespace" refuses namespace count.blood 'namespace claret'
start "native code can't import Claret's internals" refuses import count.m '#import "mac/bc_internal.h"'
start "native code can't import them another way" refuses angle count.m '#  import <mac/../mac/bc_internal.h>'
start "native code can't register under another name" refuses register count.m 'bc_cartridge_add((bc_cartridge_t){.name="other",.start=x});'
start "native code can't pick a news call by name" refuses pick count.m '(x ? bc_cartridge_answer : bc_cartridge_news)("other", @"");'
start "native code can't hide the name it registers" refuses hidden count.m 'bc_cartridge_t x = { .name = "other" }; bc_cartridge_add(x);'
start "native code can't hide the name it answers as" refuses unnamed count.m 'bc_cartridge_news(name, @"");'
start "native code can't answer as another cartridge" refuses name count.m 'bc_cartridge_news("other", @"");'
failed=0
for i in "${!names[@]}"; do
  if wait "${pids[$i]}"; then
    echo "ok: ${names[$i]}"
  else
    echo "Failed: ${names[$i]}" >&2
    tail -20 "$WORK_DIR/$i.log" >&2
    failed=1
  fi
done
exit "$failed"
