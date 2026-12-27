#!/bin/bash
# Creates a signing certificate for InterTwin in your login keychain. Needed once per Mac.
#
# macOS remembers permissions by an app's signature. Without a certificate, every new build
# would look like a different app and lose its permissions.
#
# The certificate only proves "built on this Mac". It isn't trusted anywhere, macOS included,
# and the private key can't be exported. To undo it, delete it in Keychain Access.
set -euo pipefail
name="InterTwin Local Signing"
openssl=/usr/bin/openssl # other versions write a format that the keychain can't read

if security find-certificate -c "$name" >/dev/null 2>&1; then
    echo "\"$name\" already exists."
    exit 0
fi

folder=$(mktemp -d) # only readable by you, and deleted at the end
trap 'rm -rf "$folder"' EXIT
password=$("$openssl" rand -hex 16)

cat > "$folder/config" <<CONFIG
[req]
distinguished_name = subject
x509_extensions = signing
prompt = no
[subject]
CN = $name
[signing]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONFIG

"$openssl" req -x509 -newkey rsa:3072 -nodes -days 3650 -config "$folder/config" \
    -keyout "$folder/key" -out "$folder/certificate" 2>/dev/null
"$openssl" pkcs12 -export -inkey "$folder/key" -in "$folder/certificate" -name "$name" \
    -out "$folder/identity" -passout "pass:$password"
security import "$folder/identity" -f pkcs12 -P "$password" -x -T /usr/bin/codesign >/dev/null
echo "Created \"$name\" in your keychain."
