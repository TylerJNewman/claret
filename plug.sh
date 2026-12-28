#!/usr/bin/env bash
set -euo pipefail

BLOOD_DIR="${1:-$(cd "$(dirname "$0")" && pwd)/blood}"
cd "$BLOOD_DIR/cartridges"
shopt -s nullglob

fail() {
  echo "cartridges/$1" >&2
  exit 1
}

native_calls() {
  tr -d '[:space:]' <"$1" | { grep -oE 'bc_cartridge_(add|news|answer)([^A-Za-z0-9_;][^;]*)?;' || true; }
}

ids=()
for dir in */; do
  id="${dir%/}"
  [[ "$id" =~ ^[a-z][a-z0-9_]*$ ]] || fail "$id: name the folder with small letters, digits and _, starting with a letter"
  [[ "$id" != "none" ]] || fail "none: this name means that every cartridge is off"
  [[ -f "$id/$id.blood" ]] || fail "$id: $id.blood is missing"
  for file in "$id"/*.blood; do
    if grep -E '^[[:space:]]*namespace[[:space:]]' "$file" | grep -qvE "^namespace cartridge\.$id\$" || ! grep -q "^namespace cartridge\.$id\$" "$file"; then
      fail "$file: the only namespace must be cartridge.$id"
    fi
    if grep -nE '(^|[^A-Za-z0-9_."/])claret\.[A-Za-z_]' "$file" >&2; then
      fail "$file: use what blood/cartridge.blood offers, not Claret's own code"
    fi
  done
  for file in "$id"/*.blood "$id"/*.m "$id"/*.h; do
    for other in */; do
      other="${other%/}"
      if [[ "$other" != "$id" ]] && grep -nE "cartridge\.$other\.|cartridges/$other/" "$file" >&2; then
        fail "$file: a cartridge can't use another one ($other)"
      fi
    done
  done
  for file in "$id"/*.m "$id"/*.h; do
    if grep -nE '^[[:space:]]*#[[:space:]]*(import|include).*(mac/|bc_|claret_)' "$file" | grep -vE '["<]mac/bc_cartridge\.h[">]' >&2; then
      fail "$file: the only file to import from mac/ is mac/bc_cartridge.h"
    fi
    if native_calls "$file" | grep -vE "^(bc_cartridge_add\(\(bc_cartridge_t\)\{.*\.name=\"$id\"[,}]|bc_cartridge_(news|answer)\(\"$id\",)" >&2; then
      fail "$file: the name given to bc_cartridge_add, bc_cartridge_news and bc_cartridge_answer must be \"$id\", written out in the call"
    fi
  done
  ids+=("$id")
done

made="$(mktemp "$BLOOD_DIR/plugged.XXXXXX")"
trap 'rm -f "$made"' EXIT
{
  echo "namespace claret"
  echo
  echo "priv fn plugged_ids() -> Vec<str> {"
  echo "    let ids = Vec.new<str>()"
  for id in ${ids[@]+"${ids[@]}"}; do echo "    ids.push(\"$id\")"; done
  echo "    ids"
  echo "}"
  echo
  echo "priv fn plugged_card(id: str) -> cartridge.Card {"
  for id in ${ids[@]+"${ids[@]}"}; do echo "    if id == \"$id\" { return cartridge.$id.card() }"; done
  echo "    cartridge.Card { name: id.clone(), about: \"\" }"
  echo "}"
  echo
  echo "priv fn plugged_answer(id: str, question: cartridge.Question) -> cartridge.Answer {"
  for id in ${ids[@]+"${ids[@]}"}; do echo "    if id == \"$id\" { return cartridge.$id.answer(question) }"; done
  echo "    cartridge.nothing()"
  echo "}"
} >"$made"
cmp -s "$made" "$BLOOD_DIR/plugged.blood" || mv "$made" "$BLOOD_DIR/plugged.blood"
echo "Plugged in: ${ids[*]:-none}"
