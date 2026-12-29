#!/usr/bin/env bash
set -euo pipefail

ID="$1"
SECONDS_TO_WAIT="$2"

copies() {
  local app path
  lsappinfo find "bundleid=$ID" | { grep -oE 'ASN:0x[0-9a-f]+-0x[0-9a-f]+' || true; } | while read -r app; do
    path="$(lsappinfo info -only bundlepath "$app" | sed -n 's/.*="\(\/.*\)"$/\1/p' || true)"
    echo "${path:-$ID, in a folder macOS did not name}"
  done
}

END=$((SECONDS + SECONDS_TO_WAIT))
while FOUND="$(copies)"; [[ -n "$FOUND" ]]; do
  if ((SECONDS >= END)); then
    echo "$FOUND"
    exit 1
  fi
  sleep 0.2
done
