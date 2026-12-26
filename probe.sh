#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=.build/ClipDeckVerify.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -R Resources/*.lproj "$app/Contents/Resources/"
sed -e 's/ClipDeck/ClipDeckVerify/g' Resources/Info.plist > "$app/Contents/Info.plist"
plutil -remove NSServices "$app/Contents/Info.plist"
xcrun swiftc -D CLIPDECK_PROBE -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path .build/Modules -I "$(xcrun --show-sdk-path)/usr/include/libxml2" -lxml2 \
    Tools/Probe.swift Sources/Boards.swift Sources/Brand.swift Sources/Capture.swift Sources/ImageCodec.swift Sources/ClipboardImage.swift Sources/LocalImageFile.swift Sources/ClipPanel.swift Sources/Deck.swift Sources/PasteService.swift Sources/EnhancedPaste.swift \
    Sources/Localization.swift Sources/History.swift Sources/LocalHTML.swift Sources/RichText.swift Sources/LibraryView.swift Sources/RootView.swift Sources/Settings.swift \
    Sources/Shortcuts.swift Sources/Keychain.swift Sources/StorageViews.swift Sources/Vault.swift Sources/Visuals.swift -o "$app/Contents/MacOS/ClipDeckVerify"
codesign -f -s - --timestamp=none --options runtime --entitlements Resources/ClipDeck.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
