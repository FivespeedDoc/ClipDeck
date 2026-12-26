#!/bin/sh
set -eu
cd "$(dirname "$0")"
out=${1:-dist}
app="$out/ClipDeck.app"
mkdir -p .build "$app/Contents/MacOS" "$app/Contents/Resources"
compile() {
    xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path .build/Modules -I "$(xcrun --show-sdk-path)/usr/include/libxml2" -lxml2 "$@"
}
plutil -lint Resources/Info.plist Resources/ClipDeck.entitlements Resources/*.lproj/*.strings
compile Tools/Icon.swift Sources/Brand.swift -o .build/Icon
.build/Icon "$app/Contents/Resources/ClipDeck.icns"
cp Resources/Info.plist "$app/Contents/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
compile -O -whole-module-optimization Sources/*.swift -o "$app/Contents/MacOS/ClipDeck"
codesign -f -s - --timestamp=none --options runtime --entitlements Resources/ClipDeck.entitlements "$app"
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --keepParent --norsrc "$app" "$out/ClipDeck-Mac.zip"
