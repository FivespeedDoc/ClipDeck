#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=.build/KeychainProbe.app
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>org.example.ClipDeckKeychainProbe</string>
    <key>CFBundleName</key><string>KeychainProbe</string>
    <key>CFBundleExecutable</key><string>KeychainProbe</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path .build/Modules \
    -warnings-as-errors Tools/KeychainProbe.swift Sources/Keychain.swift -o "$app/Contents/MacOS/KeychainProbe"
codesign -f -s - --timestamp=none --options runtime --entitlements Resources/ClipDeck.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
