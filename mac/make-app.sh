#!/bin/bash
# Builds InterTwin.app in mac/build and signs it with the certificate from make-identity.sh.
# With --install, it also puts the app into the Applications folder of your account.
set -euo pipefail
cd "$(dirname "$0")"
name="InterTwin Local Signing"
app=build/InterTwin.app

if ! security find-certificate -c "$name" >/dev/null 2>&1; then
    echo "Run mac/make-identity.sh first. It explains what it does." >&2
    exit 1
fi

swift build -c release
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
# The Windows app takes its number from the same file, so the two can't differ.
plutil -insert CFBundleShortVersionString -string "$(cat ../VERSION)" "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/InterTwin" "$app/Contents/MacOS/"
# The hardened runtime stops other programs from loading code into InterTwin and using its permissions.
codesign --force --sign "$name" --options runtime --timestamp=none "$app"
codesign --verify --strict "$app"

if [ "${1:-}" = "--install" ]; then
    target="$HOME/Applications/InterTwin.app"
    if pgrep -xq InterTwin; then
        echo "InterTwin is still running. Quit it and try again." >&2
        exit 1
    fi
    mkdir -p "$HOME/Applications"
    rm -rf "$target"
    ditto "$app" "$target"
    echo "Installed InterTwin in the Applications folder of your account."
else
    echo "Built mac/$app"
fi
