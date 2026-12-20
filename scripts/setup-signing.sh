#!/usr/bin/env bash
# Creates a local self-signed code-signing identity so macOS keeps the
# Accessibility permission across rebuilds. The key never leaves your login keychain.
set -euo pipefail

NAME="${SIGN_IDENTITY:-Claude Popup Local Signing}"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"${NAME}\""; then
    echo "Signing identity \"${NAME}\" already exists."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

cat > "${TMP}/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = ${NAME}
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "${TMP}/key.pem" -out "${TMP}/cert.pem" -config "${TMP}/cert.cnf" >/dev/null 2>&1

PASS="$(openssl rand -hex 12)"
LEGACY=""
if openssl pkcs12 -help 2>&1 | grep -q -- "-legacy"; then LEGACY="-legacy"; fi
openssl pkcs12 -export ${LEGACY} -inkey "${TMP}/key.pem" -in "${TMP}/cert.pem" \
    -name "${NAME}" -out "${TMP}/id.p12" -passout "pass:${PASS}"

security import "${TMP}/id.p12" -k "${HOME}/Library/Keychains/login.keychain-db" \
    -P "${PASS}" -T /usr/bin/codesign >/dev/null

echo "Created signing identity \"${NAME}\" in your login keychain (only codesign may use it)."
