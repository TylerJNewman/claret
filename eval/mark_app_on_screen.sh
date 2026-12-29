#!/usr/bin/env bash
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != "true" || "${RUNNER_ENVIRONMENT:-}" != "github-hosted" ]]; then
  echo "This edits macOS's permission list and replaces Claret, so it only runs on GitHub's throwaway Macs." >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
NEW_APP="$1"
OUT_DIR="$2"
APP="$HOME/Applications/Claret.app"
MARK="$HOME/.config/claret/cartridges/mark"
RUNNING="$HOME/.local/state/claret/running/mark/Mark.app"
ID="com.tylerjnewman.claret.mark"
TCC="/Library/Application Support/com.apple.TCC/TCC.db"
WORK_DIR="$(mktemp -d)"
trap 'pkill -x claret || true; pkill -x mark || true; [[ -z "${KEYCHAIN:-}" ]] || security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true; rm -rf "$WORK_DIR" "$MARK"' EXIT
source "$ROOT_DIR/eval/throwaway_certificate.sh"
mkdir -p "$OUT_DIR" "$HOME/Applications" "$(dirname "$MARK")"
sw_vers
printf 'cartridges\t\n' > "$HOME/.config/claret/config.tsv"

forget_screen_access() {
  sudo sqlite3 "$TCC" "DELETE FROM access WHERE service = 'kTCCServiceScreenCapture' AND client LIKE '%claret%';"
  sudo killall tccd 2>/dev/null || true
}

give_mark_screen_access() {
  forget_screen_access
  requirement "$MARK/Mark.app" > "$WORK_DIR/rule.txt"
  echo "Screen access goes to Mark only: $(cat "$WORK_DIR/rule.txt")"
  csreq -r "$WORK_DIR/rule.txt" -b "$WORK_DIR/rule.bin"
  sudo sqlite3 "$TCC" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier, flags) VALUES ('kTCCServiceScreenCapture', '$ID', 0, 2, 4, 1, X'$(xxd -p "$WORK_DIR/rule.bin" | tr -d '\n')', 'UNUSED', 0);"
  sudo killall tccd 2>/dev/null || true
}

quit_claret() {
  pkill -x claret || true
  while pgrep -x claret >/dev/null; do sleep 0.2; done
  pkill -x mark || true
}

add_mark() {
  quit_claret
  rm -rf "$MARK" "$WORK_DIR/mark" "$WORK_DIR/allow_drop_in"
  bash "$ROOT_DIR/downloads/mark/build.sh" "$WORK_DIR/mark" "$1" "$2"
  {
    sed '/static const/,$d' "$ROOT_DIR/downloads/gets.h"
    echo 'static const bc_get_t BC_GETS[] = {'
    bash "$ROOT_DIR/downloads/pack.sh" mark "$WORK_DIR/mark" "$WORK_DIR/mark.zip" "file://$WORK_DIR/mark.zip"
    printf '};\n#endif\n'
  } > "$WORK_DIR/gets.h"
  clang -DBC_GETS_FILE="\"$WORK_DIR/gets.h\"" -std=c23 -fobjc-arc -Wno-unused-function -I"$ROOT_DIR/blood" -framework AppKit -framework ApplicationServices -framework Carbon -framework QuartzCore \
    "$ROOT_DIR/eval/cartridges/allow_drop_in.m" -o "$WORK_DIR/allow_drop_in"
  "$WORK_DIR/allow_drop_in" mark
  codesign --verify --strict "$MARK/Mark.app"
  codesign -dvv "$MARK/Mark.app" 2>&1 | grep "(.*runtime)"
}

start_claret() {
  quit_claret
  rm -rf "$APP"
  ditto "$NEW_APP" "$APP"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $1" "$APP/Contents/Info.plist"
  bash "$ROOT_DIR/packaging/sign-app.sh" "$APP" -
  codesign -dvvv "$APP" 2>&1 | grep '^CDHash='
  open -g "$APP" --stdout "$OUT_DIR/claret.log" --stderr "$OUT_DIR/claret.log" --args --ui --background
  for _ in $(seq 1 40); do pgrep -x mark >/dev/null && break; sleep 0.5; done
  sleep 2
  pgrep -x claret >/dev/null
  pgrep -x mark >/dev/null || { echo "FAILED: Claret did not start Mark" >&2; ps -axo pid,command | grep -i "claret\|mark" >&2; exit 1; }
  echo "Mark runs as: $(ps -o command= -p "$(pgrep -x mark)")"
}

draws() {
  MARK_PID="$(pgrep -x mark)" bash "$ROOT_DIR/eval/cartridges/mark_installed.sh" "$APP" "$OUT_DIR/$1"
}

refuses() {
  if draws "$1" > "$OUT_DIR/$1.txt"; then
    echo "FAILED: $2" >&2
    exit 1
  fi
  cat "$OUT_DIR/$1.txt"
  grep -q "can't see your screen" "$OUT_DIR/$1.txt"
}

source "$ROOT_DIR/eval/skip_capture_question.sh"

echo "== Mark without screen access draws nothing"
forget_screen_access
add_mark 1 -
start_claret 1
refuses none "Mark drew without screen access"

echo "== Mark draws once it has access, though Claret has none"
give_mark_screen_access
start_claret 1
draws allowed

echo "== a Claret update that would lose its own access leaves Mark's alone"
start_claret 2
draws claret_updated

echo "== an ad hoc Mark update loses Mark's access"
add_mark 2 -
start_claret 2
refuses mark_updated "an ad hoc Mark update kept its access, so this test can't tell when access is lost"

echo "== a Mark update signed with the same certificate keeps it"
throwaway_certificate first
add_mark 3 "Claret check first"
give_mark_screen_access
add_mark 4 "Claret check first"
start_claret 2
draws mark_signed_update
