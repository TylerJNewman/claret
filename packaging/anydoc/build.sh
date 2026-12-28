#!/bin/bash
set -euo pipefail

COMMIT="${1:-b3be62cda6c4d505a66d95c15f376407e2025d93}"
BLOOD_VER="${2:-0.0.22}"
HERE="$(cd "$(dirname "$0")" && pwd)"
TOOLS="${ANYDOC_BLOOD_DIR:-$HOME/.blood/toolchains/v$BLOOD_VER}"
WORK="$(mktemp -d /private/tmp/anydoc-package.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

export PATH="$TOOLS:$PATH"
blood --version | grep -q "^blood $BLOOD_VER " || { echo "Blood $BLOOD_VER is not in $TOOLS" >&2; exit 1; }

git clone -q https://github.com/bangedorrunt/bloody-anydoc.git "$WORK/src"
cd "$WORK/src"
git checkout -q "$COMMIT"
COMMIT="$(git rev-parse HEAD)"
VERSION="$(sed -n 's/^ *version: "\(.*\)"$/\1/p' package.blood).$(TZ=UTC git log -1 --date=format-local:%Y%m%d --format=%cd)"
blood pkg update
scripts/build-release.sh

if strings -a anydoc | grep -E "/Users/|/private/|/var/folders/"; then
    echo "The program contains a path from this Mac" >&2
    exit 1
fi

OUT="$WORK/anydoc-$VERSION"
mkdir -p "$OUT/blood"
cp anydoc LICENSE "$HERE/THIRD-PARTY.md" "$OUT/"
cp "$TOOLS/LICENSE" "$TOOLS/THIRD-PARTY-NOTICES.md" "$TOOLS/UNICODE-LICENSE.txt" "$OUT/blood/"
printf 'anydoc %s\nsource: https://github.com/bangedorrunt/bloody-anydoc\ncommit: %s\nbuilt with: Blood %s\n' "$VERSION" "$COMMIT" "$BLOOD_VER" > "$OUT/BUILD.txt"
awk '/^ *name:/ { name = $2 } /^ *commit:/ { print "package: " name " " $2 }' package.lock | tr -d '"' >> "$OUT/BUILD.txt"

mkdir -p "$HERE/dist"
ZIP="$HERE/dist/anydoc-$VERSION-macos-arm64.tar.gz"
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel -czf "$ZIP" -C "$WORK" "anydoc-$VERSION"
echo "$ZIP"
shasum -a 256 "$ZIP" | cut -d ' ' -f 1
