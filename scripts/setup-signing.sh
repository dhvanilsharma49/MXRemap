#!/bin/zsh
# One-time: creates a local self-signed code-signing identity in your login keychain.
# Signing every build with the same identity makes macOS keep the Accessibility and
# Input Monitoring permissions across rebuilds (ad-hoc signatures change every build).
# The private key never leaves your keychain. Nothing here is committed or uploaded.
set -euo pipefail
NAME="${SIGN_IDENTITY:-MXRemap Local Signing}"

if security find-identity -p codesigning | grep -q "\"$NAME\""; then
  echo "Identity '$NAME' already exists."; exit 0
fi

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
PASS="$(uuidgen)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -subj "/CN=$NAME" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout "pass:$PASS"
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "Created identity '$NAME'."
