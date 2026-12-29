#!/bin/bash
# Builds KeyGlow.app and packs it into KeyGlow.dmg with an Applications shortcut.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R KeyGlow.app LICENSE "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname KeyGlow -srcfolder "$STAGE" -format UDZO -ov KeyGlow.dmg
echo "Built $PWD/KeyGlow.dmg"
