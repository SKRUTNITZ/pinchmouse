#!/bin/zsh
# PinchMouse – create a stable, self-signed code signing identity "PinchMouse Local Sign".
# Run ONCE. Puts the certificate in a SEPARATE keychain (not login, not in the search list),
# so TCC permissions (Camera, Accessibility) survive rebuilds.
set -euo pipefail

NAME="PinchMouse Local Sign"
KC="$HOME/Library/Keychains/pinchmouse-sign.keychain-db"
KCPASS="pinchmouse-local-sign"     # only for this local keychain
WORK="$(mktemp -d /tmp/pinchmouse-cert.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

if [[ -f "$KC" ]] && security find-certificate -c "$NAME" "$KC" >/dev/null 2>&1; then
    echo "Already exists: $NAME in $KC"
    exit 0
fi

# Remember the user's search list and default keychain, so we can restore them exactly.
typeset -a OLD_LIST
OLD_LIST=("${(@f)$(security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')}")
OLD_DEFAULT="$(security default-keychain -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')"
restore_list() {
    security list-keychains -d user -s "${OLD_LIST[@]}"
    security default-keychain -d user -s "$OLD_DEFAULT"
}

cat > "$WORK/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF

OPENSSL=/opt/homebrew/bin/openssl
[[ -x "$OPENSSL" ]] || OPENSSL=openssl
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" >/dev/null 2>&1

# macOS 'security import' only understands old PKCS#12 algorithms.
P12PASS="pinchmouse"
if "$OPENSSL" pkcs12 -help 2>&1 | grep -q -- '-legacy'; then LEGACY=(-legacy); else LEGACY=(); fi
"$OPENSSL" pkcs12 -export "${LEGACY[@]}" -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/id.p12" -passout "pass:$P12PASS" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1

[[ -f "$KC" ]] || security create-keychain -p "$KCPASS" "$KC"
restore_list          # create-keychain adds it to the search list – remove it again
security set-keychain-settings "$KC"            # no auto-lock
security unlock-keychain -p "$KCPASS" "$KC"
security import "$WORK/id.p12" -k "$KC" -P "$P12PASS" -f pkcs12 -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KCPASS" "$KC" >/dev/null
restore_list

echo "Created: $NAME in $KC"
security find-certificate -c "$NAME" -Z "$KC" | grep SHA-1 || true
