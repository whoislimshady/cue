#!/bin/bash
# Makes the certificate “Screen Agent” in your login keychain, so that macOS knows
# a new build of ScreenAgent as the same app. It's only valid for signing code,
# and other Macs don't trust it. install.sh offers to run this.
#   bash make-certificate.sh [another keychain, for tests]
set -euo pipefail
keychain="${1:-$(security login-keychain | tr -d ' "')}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
chmod 700 "$work"
cat >"$work/settings" <<'S'
[req]
distinguished_name = name
x509_extensions = usage
prompt = no
[name]
CN = Screen Agent
[usage]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
S
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/settings" \
  -keyout "$work/key" -out "$work/certificate" 2>/dev/null
# The password only protects the file for the moment until it's imported.
secret="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$work/key" -in "$work/certificate" \
  -name "Screen Agent" -out "$work/both.p12" -passout "pass:$secret"
security import "$work/both.p12" -k "$keychain" -P "$secret" -T /usr/bin/codesign >/dev/null
