#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p .build
cp -R Resources/*.lproj .build/
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path .build/Modules -I "$(xcrun --show-sdk-path)/usr/include/libxml2" -lxml2 -warnings-as-errors \
    Sources/Boards.swift Sources/Brand.swift Sources/Capture.swift Sources/ImageCodec.swift Sources/ClipboardImage.swift Sources/LocalImageFile.swift Sources/ClipPanel.swift Sources/Deck.swift Sources/PasteService.swift Sources/EnhancedPaste.swift Sources/Localization.swift Sources/History.swift Sources/LocalHTML.swift Sources/RichText.swift \
    Sources/LibraryView.swift Sources/RootView.swift Sources/Settings.swift Sources/Shortcuts.swift \
    Sources/Keychain.swift Sources/StorageViews.swift Sources/Vault.swift Sources/Visuals.swift Tests/*.swift -o .build/DeckTests
if [ "${1:-}" = "--languages" ]; then
    shift
    for lang in en zh-Hans zh-Hant; do
        .build/DeckTests -AppleLanguages "($lang)" "$@"
    done
else
    .build/DeckTests "$@"
fi
