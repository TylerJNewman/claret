#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
BLOOD_BIN="${BLOOD_BIN:-$HOME/.blood/bin/blood}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

check_without() {
  local name="$1" copy="$WORK_DIR/$1"
  mkdir -p "$copy"
  rsync -a --exclude '*.dylib' --exclude claret "$ROOT_DIR/blood/" "$copy/"
  rm -rf "$copy/cartridges/$name"
  grep -c "^    ${name}_cartridge(mut deck)$" "$copy/cartridges.blood" | grep -qx 1
  sed -i '' "/^    ${name}_cartridge(mut deck)$/d" "$copy/cartridges.blood"
  (cd "$copy" && "$BLOOD_BIN" check && "$BLOOD_BIN" test) >"$copy.log" 2>&1
}

names=()
pids=()
for dir in "$ROOT_DIR"/blood/cartridges/*/; do
  name="$(basename "$dir")"
  check_without "$name" &
  names+=("$name")
  pids+=("$!")
done
failed=0
for i in "${!names[@]}"; do
  if wait "${pids[$i]}"; then
    echo "ok: Claret builds and passes without ${names[$i]}"
  else
    echo "Removing ${names[$i]} breaks Claret:" >&2
    tail -20 "$WORK_DIR/${names[$i]}.log" >&2
    failed=1
  fi
done
exit "$failed"
