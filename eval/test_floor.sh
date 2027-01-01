#!/usr/bin/env bash
set -euo pipefail

MIN_TESTS=148

ROOT_DIR="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
COUNT="$(find "$ROOT_DIR/blood" -name '*_tests.blood' -not -path '*/.blood/*' -exec grep -hE '^test "' {} + | wc -l | tr -d '[:space:]')"
echo "$COUNT unit tests, at least $MIN_TESTS needed"
if [[ "$COUNT" -lt "$MIN_TESTS" ]]; then
  echo "Unit tests went missing. Put them back, or lower MIN_TESTS in eval/test_floor.sh and say why in the pull request." >&2
  exit 1
fi
