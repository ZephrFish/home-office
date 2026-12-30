#!/bin/bash
# Creates a self-signed certificate in the login keychain, so that macOS recognizes rebuilt
# versions as the same app and keeps its permissions. Run once.
set -euo pipefail
name="Home Office Local Signing"

if security find-certificate -c "$name" >/dev/null 2>&1; then
    echo "\"$name\" already exists."
    exit
fi

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cat > "$dir/config" <<EOF
[req]
prompt = no
distinguished_name = subject
x509_extensions = extensions
[subject]
CN = $name
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
# The system's openssl writes the file format that "security import" reads.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$dir/config" -keyout "$dir/key.pem" -out "$dir/cert.pem" 2>/dev/null
password=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$dir/key.pem" -in "$dir/cert.pem" \
    -out "$dir/identity.p12" -passout "pass:$password"
security import "$dir/identity.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P "$password" -x -T /usr/bin/codesign
echo "Created \"$name\"."
