#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BLOOD_BIN="${BLOOD_BIN:-$HOME/.blood/bin/blood}"
cd "$ROOT_DIR/packages"
"$BLOOD_BIN" pkg fetch --offline >/dev/null 2>&1 || "$BLOOD_BIN" pkg fetch
HASH="$(sed -n 's/^ *hash: "blake3:\([0-9a-f]\{64\}\)"$/\1/p' package.lock)"
[[ "$HASH" =~ ^[0-9a-f]{64}$ ]] || { echo "packages/package.lock must hold exactly one package" >&2; exit 1; }
rm -rf "$ROOT_DIR/blood/pkg/fuzzy"
mkdir -p "$ROOT_DIR/blood/pkg"
cp -R ".blood/pkgs/$HASH" "$ROOT_DIR/blood/pkg/fuzzy"
