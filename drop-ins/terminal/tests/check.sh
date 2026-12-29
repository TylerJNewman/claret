#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
clang -std=c23 -fobjc-arc -Wall -Wextra -framework AppKit -framework Carbon "$HERE/events.m" -o "$WORK_DIR/events"
"$WORK_DIR/events"
python3 "$HERE/after.py"
for shell in /bin/zsh /bin/bash; do
  echo "With $shell as the login shell:"
  clang -std=c23 -fobjc-arc -Wall -Wextra -Wno-unused-function -include "$HERE/check_shell.h" "-DCHECK_SHELL=\"$shell\"" \
    -framework AppKit -framework Carbon "$HERE/check.m" -o "$WORK_DIR/check"
  rm -rf "$WORK_DIR/home"
  mkdir "$WORK_DIR/home"
  env -u ZDOTDIR HOME="$WORK_DIR/home" CFFIXED_USER_HOME="$WORK_DIR/home" "$WORK_DIR/check"
  TERMINAL_CHECK_SHELL="$shell" python3 "$HERE/talk.py"
done
