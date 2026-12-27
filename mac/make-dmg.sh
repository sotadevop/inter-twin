#!/bin/bash
# Packs mac/build/InterTwin.app into mac/build/InterTwin.dmg. Run mac/make-app.sh first.
set -euo pipefail
cd "$(dirname "$0")"
app=build/InterTwin.app
dmg=build/InterTwin.dmg

codesign --verify --strict "$app"
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
ditto "$app" "$folder/InterTwin.app" # the image must hold exactly one app
rm -f "$dmg"
hdiutil create -quiet -volname InterTwin -srcfolder "$folder" -format UDZO "$dmg"
echo "Built mac/$dmg"
