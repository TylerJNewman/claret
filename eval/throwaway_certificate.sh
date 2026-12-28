[[ "${CI:-}" == "true" ]] || { echo "This changes the keychain search list, so it only runs on GitHub's Macs." >&2; exit 2; }

KEYCHAIN="$WORK_DIR/check.keychain-db"
security create-keychain -p check "$KEYCHAIN"
security unlock-keychain -p check "$KEYCHAIN"
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')

throwaway_certificate() {
  local name="$1"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Claret check $name" \
    -keyout "$WORK_DIR/$name.key" -out "$WORK_DIR/$name.crt" -config <(printf '%s\n' \
      '[req]' 'distinguished_name=dn' 'x509_extensions=ext' '[dn]' '[ext]' \
      'basicConstraints=critical,CA:false' 'keyUsage=critical,digitalSignature' 'extendedKeyUsage=critical,codeSigning') 2>/dev/null
  /usr/bin/openssl pkcs12 -export -passout pass:check -inkey "$WORK_DIR/$name.key" -in "$WORK_DIR/$name.crt" -out "$WORK_DIR/$name.p12"
  security import "$WORK_DIR/$name.p12" -k "$KEYCHAIN" -P check -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k check "$KEYCHAIN" >/dev/null 2>&1
}

requirement() {
  codesign -d -r- "$1" 2>/dev/null | sed -n 's/^\(# \)\{0,1\}designated => //p'
}
