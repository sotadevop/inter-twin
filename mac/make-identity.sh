#!/bin/bash
# Creates a signing certificate for InterTwin in your login keychain. Needed once per Mac, and only
# if you build InterTwin yourself.
#
# With --for-github it makes the key that GitHub signs the releases with. That one goes to the
# clipboard instead, and nothing on this Mac changes. Making a new one later works too, but then
# macOS asks for InterTwin's permissions once more.
#
# macOS remembers permissions by an app's signature. Without a certificate, every new build
# would look like a different app and lose its permissions.
#
# The certificate only proves "built on this Mac". It isn't trusted anywhere, macOS included,
# and the private key can't be exported. To undo it, delete it in Keychain Access.
set -euo pipefail
name="InterTwin Local Signing"
openssl=/usr/bin/openssl # other versions write a format that the keychain can't read

if [ "${1:-}" != "--for-github" ] && security find-certificate -c "$name" >/dev/null 2>&1; then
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

if [ "${1:-}" = "--for-github" ]; then
    # The password travels with the key. GitHub's secret storage is what protects both.
    key="$password:$(base64 < "$folder/identity" | tr -d '\n')"
    if [ ! -t 1 ]; then
        echo "$key"
        exit 0
    fi
    printf %s "$key" | pbcopy
    echo "The key is in the clipboard. Treat it like a password."
    echo "On GitHub, paste it as the repository secret INTERTWIN_SIGNING_KEY."
    read -r -p "Then press Return here to empty the clipboard. "
    pbcopy < /dev/null
    echo "Done. The key now exists only on GitHub."
    exit 0
fi

security import "$folder/identity" -f pkcs12 -P "$password" -x -T /usr/bin/codesign >/dev/null
echo "Created \"$name\" in your keychain."
