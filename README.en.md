<p align="center">
  <img src="docs/assets/icon.png" width="88" height="88" alt="">
</p>
<h1 align="center">ClipDeck</h1>
<p align="center">Search copied text, links, colors and images from the macOS menu bar. Keep frequently used clips on pinboards.</p>
<p align="center"><a href="README.md">简体中文</a> · <a href="#quick-start">Quick start</a> · <a href="docs/guide.en.md">User guide</a></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/history-en-dark.png">
    <img src="docs/assets/history-en.png" width="960" alt="ClipDeck history with a note, a pinned link, a color, an image and a snippet of code">
  </picture>
</p>

## Quick start

**ClipDeck 1.8.2** targets Apple silicon Macs running macOS 14 or later. Use Xcode with the macOS 27.3 SDK or later to build from source.

```sh
git clone https://github.com/FivespeedDoc/ClipDeck.git
cd ClipDeck
./build.sh
open dist/ClipDeck.app
```

Click **Enable History** and copy something new. If macOS asks, allow ClipDeck to paste from other apps. Press **⇧⌘V** to open history, type to search, then press **Return** to copy the selected item. Paste with **⌘V**.

| Shortcut in history | Action |
| --- | --- |
| Space | Preview the selected card |
| ⇧↩ | Copy as plain text |
| ⌘P | Pin or unpin |
| ⌘T | Pause or resume capture |

## Where history lives

History stays in memory by default. Locking your Mac, putting it to sleep or quitting ClipDeck clears all items, including pins. **Settings → Privacy & Storage** lets you keep an encrypted history with optional Keychain unlock, or save it as plain text. Anyone with access to the unencrypted file can read your clips.

The build script signs the app locally. Run `./test.sh --languages` to test English, Simplified Chinese and Traditional Chinese.
