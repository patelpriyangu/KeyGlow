#!/bin/bash
# Builds KeyGlow.app next to this script.
set -euo pipefail
cd "$(dirname "$0")"
APP=KeyGlow.app
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.keyglow</string>
<key>CFBundleName</key><string>KeyGlow</string>
<key>CFBundleExecutable</key><string>KeyGlow</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
swiftc -O -target arm64-apple-macosx14.0 -parse-as-library -swift-version 5 KeyGlow.swift -o "$APP/Contents/MacOS/KeyGlow"
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"
