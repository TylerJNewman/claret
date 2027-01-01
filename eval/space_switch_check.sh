#!/usr/bin/env bash
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != "true" || "${RUNNER_ENVIRONMENT:-}" != "github-hosted" ]]; then
  echo "This presses keys, switches Spaces and replaces Claret's config, so it only runs on GitHub's throwaway Macs." >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
NEW_APP="$1"
OLD_VERSION="$2"
OUT_DIR="$3"
APP="$HOME/Applications/Claret.app"
CONFIG="$HOME/.config/claret/config.tsv"
WORK_DIR="$(mktemp -d)"
trap 'pkill -x claret || true; rm -rf "$WORK_DIR" "$CONFIG"' EXIT
mkdir -p "$OUT_DIR" "$HOME/Applications" "$(dirname "$CONFIG")"
printf 'hotkey\tctrl+opt+k\n' > "$CONFIG"

clang -std=c23 -fobjc-arc -Wall -Wextra -Wno-unused-function -Wno-deprecated-declarations \
  -framework AppKit -framework ApplicationServices -framework Carbon \
  "$ROOT_DIR/eval/space_switch_check.m" -o "$WORK_DIR/check"

try() {
  pkill -x claret || true
  while pgrep -x claret >/dev/null; do sleep 0.2; done
  rm -rf "$APP"
  ditto "$1" "$APP"
  open -g "$APP" --args --ui --background
  sleep 4
  mkdir -p "$OUT_DIR/$2"
  open "$HOME"
  sleep 1
  "$WORK_DIR/check" "$APP" "$OUT_DIR/$2"
}

curl -fsSL --retry 3 "https://github.com/TylerJNewman/claret/releases/download/v$OLD_VERSION/Claret-v$OLD_VERSION-macos-arm64.zip" -o "$WORK_DIR/old.zip"
ditto -x -k "$WORK_DIR/old.zip" "$WORK_DIR/old"

echo "== $OLD_VERSION, as published, for comparison"
try "$WORK_DIR/old/Claret.app" old || true

echo "== this build"
try "$NEW_APP" new
