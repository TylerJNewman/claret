#!/usr/bin/env bash
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != "true" || "${RUNNER_ENVIRONMENT:-}" != "github-hosted" ]]; then
  echo "This gives Claret screen access by editing macOS's permission list. It only runs on GitHub's throwaway Macs." >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$1"
OUT_DIR="$2"
APP="$HOME/Applications/Claret.app"
ID="com.tylerjnewman.claret"
LOG="$OUT_DIR/claret.log"
mkdir -p "$OUT_DIR" "$HOME/Applications" "$HOME/.config/claret"

sw_vers
sysctl -n kern.hv_vmm_present hw.model
csrutil status || true

ZIP="$(mktemp -d)/claret.zip"
curl -fsSL --retry 3 "https://github.com/TylerJNewman/claret/releases/download/v$VERSION/Claret-v$VERSION-macos-arm64.zip" -o "$ZIP"
shasum -a 256 "$ZIP"
ditto -x -k "$ZIP" "$HOME/Applications"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

printf 'cartridges\tmark\n' > "$HOME/.config/claret/config.tsv"

if [[ "${CLARET_NO_SCREEN_ACCESS:-}" != "1" ]]; then
  sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags) VALUES ('kTCCServiceScreenCapture', '$ID', 0, 2, 4, 1, 'UNUSED', 0);"
  APPROVALS="$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
  defaults write "$APPROVALS" "$APP/Contents/MacOS/claret" -date "3024-01-01 00:00:00 +0000"
  defaults write "$APPROVALS" "$ID" -date "3024-01-01 00:00:00 +0000"
  killall cfprefsd replayd 2>/dev/null || true
  sudo killall tccd 2>/dev/null || true
  sleep 2
fi

open -g "$APP" --stdout "$LOG" --stderr "$LOG" --args --ui --background
sleep 5
pgrep -lf "$APP/Contents/MacOS/claret"
screencapture -x "$OUT_DIR/screen-before.png" || true
STATUS=0
bash "$ROOT_DIR/eval/cartridges/mark_installed.sh" "$APP" "$OUT_DIR" || STATUS=$?
screencapture -x "$OUT_DIR/screen-after.png" || true
if [[ "${CLARET_NO_SCREEN_ACCESS:-}" == "1" ]]; then
  [[ "$STATUS" == 1 ]] && grep -q "can't see your screen" "$OUT_DIR/report.json"
  echo "ok: without screen access, Claret says so and draws nothing"
  exit 0
fi
exit "$STATUS"
