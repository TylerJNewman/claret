#!/usr/bin/env bash
set -euo pipefail

if [[ "${CI:-}" != "true" ]]; then
  echo "This changes the keychain search list, so it only runs on GitHub's Macs." >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="$(mktemp -d)"
KEYCHAIN="$WORK_DIR/check.keychain-db"
trap 'security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true; rm -rf "$WORK_DIR"' EXIT

security create-keychain -p check "$KEYCHAIN"
security unlock-keychain -p check "$KEYCHAIN"
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')

for name in first second; do
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Claret check $name" \
    -keyout "$WORK_DIR/$name.key" -out "$WORK_DIR/$name.crt" -config <(printf '%s\n' \
      '[req]' 'distinguished_name=dn' 'x509_extensions=ext' '[dn]' '[ext]' \
      'basicConstraints=critical,CA:false' 'keyUsage=critical,digitalSignature' 'extendedKeyUsage=critical,codeSigning') 2>/dev/null
  /usr/bin/openssl pkcs12 -export -passout pass:check -inkey "$WORK_DIR/$name.key" -in "$WORK_DIR/$name.crt" -out "$WORK_DIR/$name.p12"
  security import "$WORK_DIR/$name.p12" -k "$KEYCHAIN" -P check -T /usr/bin/codesign >/dev/null
done
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k check "$KEYCHAIN" >/dev/null 2>&1

make_app() {
  local app="$WORK_DIR/$1/Claret.app"
  mkdir -p "$app/Contents/MacOS"
  cp "$ROOT_DIR/blood/claret" "$ROOT_DIR/blood/libclaret_ui.dylib" "$app/Contents/MacOS/"
  printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.tylerjnewman.claret</string><key>CFBundleExecutable</key><string>claret</string><key>CFBundleVersion</key><string>%s</string></dict></plist>' "$2" > "$app/Contents/Info.plist"
  bash "$ROOT_DIR/packaging/sign-app.sh" "$app" "$3"
}

requirement() {
  codesign -d -r- "$WORK_DIR/$1/Claret.app" 2>/dev/null | sed -n 's/^\(# \)\{0,1\}designated => //p'
}

failed=0
expect() {
  local rule got=refused
  rule="$(requirement "$1")"
  [[ -n "$rule" ]] || { echo "FAILED: no requirement for $1"; failed=1; return; }
  codesign --verify -R="$rule" "$WORK_DIR/$2/Claret.app" 2>/dev/null && got=accepted
  if [[ "$got" == "$3" ]]; then echo "ok: $4"; else echo "FAILED: $4 (it was $got)"; failed=1; fi
}

make_app old 1 "Claret check first"
make_app new 2 "Claret check first"
make_app other 3 "Claret check second"
make_app adhoc_old 1 -
make_app adhoc_new 2 -

expect old old accepted "a signed build matches its own access"
expect old new accepted "an update signed with the same certificate keeps matching"
expect old other refused "another certificate can't take over the access"
expect adhoc_old adhoc_old accepted "an ad hoc build matches its own access"
expect adhoc_old adhoc_new refused "an ad hoc update loses the access"
plutil -lint "$ROOT_DIR/packaging/claret.entitlements"
exit "$failed"
