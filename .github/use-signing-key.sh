#!/bin/bash
# For GitHub's Macs, which are thrown away after each run: makes the key from the secret
# INTERTWIN_SIGNING_KEY available to codesign. mac/make-identity.sh --for-github creates it.
set -euo pipefail
if [ -z "${INTERTWIN_SIGNING_KEY:-}" ]; then
    echo "::error::The repository secret INTERTWIN_SIGNING_KEY is missing. Create it with mac/make-identity.sh --for-github."
    exit 1
fi
keychain=signing.keychain
identity=$(mktemp)
trap 'rm -f "$identity"' EXIT
base64 --decode <<< "${INTERTWIN_SIGNING_KEY#*:}" > "$identity"

security create-keychain -p ci "$keychain"
security unlock-keychain -p ci "$keychain"
security import "$identity" -f pkcs12 -P "${INTERTWIN_SIGNING_KEY%%:*}" -x -T /usr/bin/codesign -k "$keychain" >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k ci "$keychain" >/dev/null
security default-keychain -s "$keychain"
security list-keychains -s "$keychain"
