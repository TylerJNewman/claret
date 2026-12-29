#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -z "${BLOOD_BIN:-}" ]]; then
  if [[ -x "$HOME/.blood/bin/blood" ]]; then
    BLOOD_BIN="$HOME/.blood/bin/blood"
  else
    BLOOD_BIN="$(command -v blood || true)"
  fi
fi

if [[ ! -x "$BLOOD_BIN" ]]; then
  echo "Blood compiler not found. Install from https://github.com/anomalyco/blood or set BLOOD_BIN." >&2
  exit 1
fi

"$ROOT_DIR/plug.sh"
BLOOD_BIN="$BLOOD_BIN" "$ROOT_DIR/fetch.sh"
cd "$ROOT_DIR/blood"
"$BLOOD_BIN" check
"$BLOOD_BIN" test
[[ "$(uname -s)" == "Darwin" ]] && export BLOOD_CC="${BLOOD_CC:-$ROOT_DIR/blood/mac/link/clang}"
"$BLOOD_BIN" build --release --opt=z --lto=full -o "$ROOT_DIR/blood/claret"
if [[ "$(uname -s)" == "Darwin" ]]; then
  shopt -s nullglob
  CARTRIDGES=("$ROOT_DIR"/blood/cartridges/*/*.m)
  shopt -u nullglob
  clang -shared -Oz -std=c23 -fobjc-arc -Wall -Wextra -mmacosx-version-min=15.0 \
    -I"$ROOT_DIR/blood" \
    -framework AppKit -framework ApplicationServices -framework Carbon -framework Foundation -framework Quartz -framework QuartzCore -framework Security \
    -install_name "@executable_path/libclaret_ui.dylib" \
    -flto -Wl,-dead_strip -Wl,-exported_symbol,_bc_ui_api -Wl,-objc_stubs_small -Wl,-mllvm,-machine-outliner-reruns=3 \
    -Wl,-rename_section,__TEXT,__cstring,__DATA_CONST,__cstring -Wl,-rename_section,__TEXT,__ustring,__DATA_CONST,__ustring -Wl,-rename_section,__TEXT,__objc_classname,__DATA,__objc_classname \
    "$ROOT_DIR/blood/mac/bc_panel.m" \
    "$ROOT_DIR/blood/mac/bc_actions.m" \
    "$ROOT_DIR/blood/mac/bc_command.m" \
    "$ROOT_DIR/blood/mac/bc_paste.m" \
    "$ROOT_DIR/blood/mac/bc_walker.m" \
    "$ROOT_DIR/blood/mac/bc_apps.m" \
    "$ROOT_DIR/blood/mac/bc_frecency.m" \
    "$ROOT_DIR/blood/mac/bc_guard.m" \
    "$ROOT_DIR/blood/mac/bc_cartridges.m" \
    "$ROOT_DIR/blood/mac/bc_dropins.m" \
    ${CARTRIDGES[@]+"${CARTRIDGES[@]}"} \
    -o "$ROOT_DIR/blood/libclaret_ui.dylib"
  strip "$ROOT_DIR/blood/claret"
  strip -x "$ROOT_DIR/blood/libclaret_ui.dylib"
  codesign --force --sign - "$ROOT_DIR/blood/claret" 2>/dev/null
  codesign --force --sign - "$ROOT_DIR/blood/libclaret_ui.dylib" 2>/dev/null
  echo "Size: $(cat "$ROOT_DIR/blood/claret" "$ROOT_DIR/blood/libclaret_ui.dylib" | wc -c | tr -d ' ') of 1000000 bytes"
fi
echo "Built $ROOT_DIR/blood/claret ($(ls -lh "$ROOT_DIR/blood/claret" | awk '{print $5}'))"
