#!/usr/bin/env bash
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != "true" || "${RUNNER_ENVIRONMENT:-}" != "github-hosted" ]]; then
  echo "This edits macOS's permission list and replaces Claret, so it only runs on GitHub's throwaway Macs." >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
NEW_APP="$1"
OLD_VERSION="$2"
OUT_DIR="$3"
APP="$HOME/Applications/Claret.app"
ID="com.tylerjnewman.claret"
WORK_DIR="$(mktemp -d)"
trap 'pkill -x claret || true; [[ -z "${KEYCHAIN:-}" ]] || security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true; rm -rf "$WORK_DIR"' EXIT
source "$ROOT_DIR/eval/throwaway_certificate.sh"
mkdir -p "$OUT_DIR" "$HOME/Applications" "$HOME/.config/claret"
sw_vers
printf 'cartridges\tmark,record\n' > "$HOME/.config/claret/config.tsv"

curl -fsSL --retry 3 "https://github.com/TylerJNewman/claret/releases/download/v$OLD_VERSION/Claret-v$OLD_VERSION-macos-arm64.zip" -o "$WORK_DIR/old.zip"
mkdir "$WORK_DIR/old" "$WORK_DIR/new"
ditto -x -k "$WORK_DIR/old.zip" "$WORK_DIR/old"
ditto "$NEW_APP" "$WORK_DIR/new/Claret.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion 99999" "$WORK_DIR/new/Claret.app/Contents/Info.plist"

sign() {
  bash "$ROOT_DIR/packaging/sign-app.sh" "$WORK_DIR/$1/Claret.app" "$2"
}

give_screen_access() {
  requirement "$WORK_DIR/$1/Claret.app" > "$WORK_DIR/rule.txt"
  echo "Screen access goes to: $(cat "$WORK_DIR/rule.txt")"
  csreq -r "$WORK_DIR/rule.txt" -b "$WORK_DIR/rule.bin"
  sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier, flags) VALUES ('kTCCServiceScreenCapture', '$ID', 0, 2, 4, 1, X'$(xxd -p "$WORK_DIR/rule.bin" | tr -d '\n')', 'UNUSED', 0);"
  sudo killall tccd 2>/dev/null || true
}

start_claret() {
  pkill -x claret || true
  while pgrep -x claret >/dev/null; do sleep 0.2; done
  rm -rf "$APP"
  ditto "$WORK_DIR/$1/Claret.app" "$APP"
  open -g "$APP" --stdout "$OUT_DIR/claret.log" --stderr "$OUT_DIR/claret.log" --args --ui --background
  sleep 4
  pgrep -x claret >/dev/null
}

draws() {
  bash "$ROOT_DIR/eval/cartridges/mark_installed.sh" "$APP" "$OUT_DIR/$1"
}

approvals="$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
for client in "$APP/Contents/MacOS/claret" "$ID"; do
  defaults write "$approvals" "$client" -date "3024-01-01 00:00:00 +0000"
done
killall cfprefsd replayd 2>/dev/null || true

echo "== $OLD_VERSION, as published, draws once it has screen access"
give_screen_access old
start_claret old
draws old

echo "== an ad hoc update loses the access, and Claret says so"
sign new -
start_claret new
if draws refused > "$OUT_DIR/refused.txt"; then
  echo "FAILED: an ad hoc update kept its screen access, so this test can't tell when access is lost" >&2
  exit 1
fi
grep -q "can't see your screen" "$OUT_DIR/refused/report.json" || { cat "$OUT_DIR/refused.txt"; exit 1; }
echo "ok: it was refused and drew nothing"

echo "== an update signed with the same certificate keeps the access"
throwaway_certificate first
sign old "Claret check first"
sign new "Claret check first"
give_screen_access old
start_claret new
draws new

echo "== the same build records the screen"
since="$(date '+%Y-%m-%d %H:%M:%S')"
bash "$ROOT_DIR/eval/cartridges/record_installed.sh" "$APP" "$OUT_DIR/record" || {
  screencapture -x "$OUT_DIR/record/screen.png" || true
  log show --start "$since" --info --predicate 'process == "claret" OR process == "replayd"' > "$OUT_DIR/record/macos.log" 2>&1 || true
  uptime
  exit 1
}
