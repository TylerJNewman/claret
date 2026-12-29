#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$(mktemp -d)"
PIDS=()
trap 'kill ${PIDS[@]+"${PIDS[@]}"} 2>/dev/null || true; rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -mmacosx-version-min=15.0 -I"$ROOT_DIR/blood" -framework AppKit \
  "$ROOT_DIR/eval/second_copy_check.m" "$ROOT_DIR/blood/mac/bc_guard.m" -o "$WORK_DIR/check"

make_app() {
  local app="$WORK_DIR/$1/Claret.app/Contents"
  mkdir -p "$app/MacOS"
  cp "$WORK_DIR/check" "$app/MacOS/claret"
  printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleExecutable</key><string>claret</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' "$2" > "$app/Info.plist"
}

start() {
  rm -f "$WORK_DIR/$1.running"
  "$WORK_DIR/$1/Claret.app/Contents/MacOS/claret" "$WORK_DIR/$1.running" "${2:-}" 2> "$WORK_DIR/$1.log" &
  PID=$!
  PIDS+=("$PID")
  for _ in $(seq 100); do
    [[ -e "$WORK_DIR/$1.running" ]] && return 0
    kill -0 "$PID" 2>/dev/null || return 1
    sleep 0.1
  done
  echo "FAILED: $1 neither started nor quit" >&2
  exit 1
}

fail() {
  echo "FAILED: $1" >&2
  exit 1
}

make_app applications test.claret.second-copy
make_app downloads test.claret.second-copy
make_app other test.claret.different-app

start applications || fail "the first copy did not start"
FIRST=$PID
sleep 1
if start downloads; then fail "a second copy ran beside the first"; fi
grep -q "already running from .*/applications/Claret.app" "$WORK_DIR/downloads.log" || fail "the second copy did not say where the first one is"
kill -0 "$FIRST" || fail "the first copy quit too"
echo "ok: a second copy quits, and the first keeps running"

if FOUND="$("$ROOT_DIR/packaging/still-running.sh" test.claret.second-copy 1)"; then fail "the installer would miss a copy that is still running"; fi
[[ "$FOUND" == */applications/Claret.app ]] || fail "the installer would name the wrong copy: $FOUND"
"$ROOT_DIR/packaging/still-running.sh" test.claret.not-running 1 || fail "the installer would stop when no copy is running"
kill -0 "$FIRST" || fail "looking for running copies quit one"
echo "ok: the installer finds a copy that is still running, and leaves it alone"

start other || fail "an app with another ID was stopped"
echo "ok: an app with another ID still runs"

kill "$FIRST"
wait "$FIRST" 2>/dev/null || true
sleep 1
start downloads || fail "a copy did not start after the first one quit"
SECOND=$PID
echo "ok: the other copy starts once the first has quit"

kill "$SECOND"
wait "$SECOND" 2>/dev/null || true
sleep 1
start applications slow || fail "the first copy did not start"
SLOW=$PID
sleep 1
kill "$SLOW"
sleep 0.2
kill -0 "$SLOW" || fail "the slow copy quit too soon for this check"
start downloads || fail "a copy quit because the old one took 2 seconds to exit, so none was left"
NEXT=$PID
kill -0 "$SLOW" 2>/dev/null && fail "the slow copy was still running"
echo "ok: a copy waits for an old one that takes 2 seconds to exit"

kill "$NEXT"
wait "$NEXT" 2>/dev/null || true
sleep 1
start applications unguarded || fail "the first copy did not start"
sleep 1
start downloads unguarded || fail "without the guard, the second copy should run"
echo "ok: without the guard, both copies run, so this check can tell"
