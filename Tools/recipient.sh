#!/bin/sh
cd "$(dirname "$0")/.." || exit 1
set -eu
app=.build/DeckRecipient.app
mkdir -p "$app/Contents/MacOS"
sed -e 's/ClipDeck/DeckRecipient/g' -e 's/<key>LSUIElement<\/key><true\/>/<key>LSUIElement<\/key><false\/>/' Resources/Info.plist > "$app/Contents/Info.plist"
plutil -remove NSServices "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path .build/Modules Tools/Recipient.swift -o "$app/Contents/MacOS/DeckRecipient"
codesign -f -s - --timestamp=none --options runtime --entitlements Resources/ClipDeck.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
