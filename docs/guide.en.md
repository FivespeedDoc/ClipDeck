# ClipDeck user guide

[Home](../README.en.md) · [简体中文](guide.md)

Follow the [build instructions](../README.en.md#quick-start), move `dist/ClipDeck.app` to Applications and open it. ClipDeck runs in the menu bar. Click **Enable History** and allow clipboard access if prompted. Only new copies are captured.

## Find a clip

Press **⇧⌘V** on the display where you want the panel. Type part of the text or the source app’s name. Use the arrow keys to browse and Space to preview a card. When the search field has focus, use ⌘Y to preview. Clicking another app dismisses the panel without clearing your clips.

- **Return** copies the selected clip. Press ⌘V in the destination app to paste it. Use ⇧↩ to copy without formatting or ⌘1 through ⌘9 to choose a numbered card.
- **⌘P** pins an item. Press ⇧⌘N to create a pinboard, then drag cards onto it.
- **⌘-click** selects multiple text cards. Return joins them with line breaks in panel order.
- **⌘T** pauses or resumes capture. Add apps under **Settings → Ignored Apps** to exclude them.

If a shortcut is already taken, change it in **Settings → General**. The same page lets you choose English, Simplified Chinese, Traditional Chinese or the system language.

## Insert directly

In supported editors, choose **Services → Insert from ClipDeck** or press **⌃⇧⌘V**. The editor receives the selected item through macOS Services. This requires no permission to control other apps. Press Esc if a request appears unexpectedly.

**Enhanced Paste** is a separate option under **Settings → General**. After you grant permission, ClipDeck can send a paste command to the app that opened the panel. Switching apps cancels delivery. For a terminal or a sensitive field, copy first and check the destination before pasting.

For screenshots, use **⌃⇧⌘4** to copy a selection to the clipboard. Saving a file to disk alone does not add it to history. You can also drag an image card into an app that accepts images.

## Privacy and retention

| Storage mode | What happens on lock, sleep or quit |
| --- | --- |
| Memory only (default) | All history is cleared, including pins. Hiding the panel keeps your clips. |
| Encrypted history | History stays on disk and locks. Unlock with your password or the optional local Keychain entry to resume capture. |
| Unencrypted local history | Clips reload automatically. Anyone who can read the file can see the contents. |

By default, ClipDeck keeps up to 100 items and expires unpinned clips after 24 hours. You can change these limits in **Settings → Privacy & Storage**. Keep your password safe. Losing both the password and its Keychain entry makes encrypted history unrecoverable.

ClipDeck searches locally. macOS Universal Clipboard can still share an individual copied item with nearby devices. Clearing history leaves copies in other apps and the system clipboard intact. Sensitive-content filters can miss secrets, especially in images. Pause capture before copying private information.

## Build and test

The build uses Apple frameworks, system libxml2 and an ad hoc signature. It is not notarized. Before distributing a build, replace the `org.example` prefix consistently in the sources, resources and scripts. A different bundle ID uses a separate sandbox and Keychain service.

Run `./test.sh --languages` for regression tests, or add `--render` to generate previews using sample data. The scripts `./probe.sh` and `./keychain-probe.sh` build separate test apps in `.build/`. Open them on a Mac to check clipboard and Keychain behavior. See [design references](guide.md#设计参考) for background.
