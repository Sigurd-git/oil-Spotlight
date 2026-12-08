# Oil Spotlight

[Download Oil Spotlight](https://github.com/Sigurd-git/oil-Spotlight/releases/latest) · [Release history](https://github.com/Sigurd-git/oil-Spotlight/releases) · [简体中文](./README.zh-CN.md)

Oil Spotlight is a free, open-source macOS launcher based on [Oil Find](https://github.com/oil-oil/oil-find). It brings files, apps, system settings, clipboard history, and supported local AI conversations into one search panel. This fork incorporates upstream changes and maintains its own versions and releases.

![Oil Spotlight search panel showing apps, settings, and files from sample data](./assets/readme/launcher-en.png)

## Install and update

Oil Spotlight runs on an **Apple silicon Mac with macOS 14 or later**.

1. Open a package from the fork's GitHub Releases and move the app to Applications. The published 1.8.3 ZIP contains `oil-spotlight.app`. [Latest download](https://github.com/Sigurd-git/oil-Spotlight/releases/latest)
2. Open the app. Releases use the fork's self-signed certificate. If macOS blocks the first launch, go to **System Settings → Privacy & Security → Open Anyway**.
3. Press **⌘Space** to search. When macOS Spotlight already holds the shortcut, Oil Spotlight tries **⇧⌘F**. Open Settings to change the shortcut or follow the link to macOS Spotlight shortcuts.

Automatic update checks are on by default. You can also choose **Check for Updates** from the menu bar or Settings. The app uses this fork's GitHub Releases and verifies the package before installing it. [Release process](./docs/RELEASING.md)

## Search and capture

- **Files and apps.** Search file names and paths with pinyin, wildcards, regular expressions, and filters. Select multiple files to copy or move them to the Trash. Quick Look, Finder reveal, and drag and drop are available from the results. External drives are searchable while connected.
- **Local AI conversations.** Search saved Claude Code sessions, including desktop Code sessions, Codex, and WorkBuddy. Open a match in its original app. In the Files scope, choose **AI Topics** to show conversations only. [Indexing and supported sources](./docs/AI_TOPICS.md)
- **Clipboard history.** Turn it on in Settings to search and restore text, links, images, and file groups. File entries store paths. Direct paste into the previous app uses macOS Accessibility permission. History can be paused, cleared, or limited by source app.
- **Calculations and web search.** Calculate `sqrt(81)+2^3` or convert units offline. Currency conversion is separately configurable and uses public ECB reference rates. Open a URL or submit a search with `web:`.
- **Screenshots.** Ordinary captures freeze the screen before you select a region or window, preserving visible context menus and floating windows. Annotate, redact, copy, or save the result. The editor also supports manual scrolling capture, local OCR on request, and pinning. [Capture controls and history](./docs/CAPTURE.md)

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| <kbd>⌘Space</kbd> | Open search (default) |
| <kbd>⇧⌘F</kbd> | Temporary fallback if ⌘Space cannot register |
| <kbd>⌘0…4</kbd> | Switch All, Apps, Files, System Settings, and Clipboard scopes |
| <kbd>Tab / ⇧Tab</kbd> | Cycle within the current level |
| <kbd>⌥↓ / ⌥↑</kbd> | Enter file types in Files / return to search scopes. Esc also returns. |
| <kbd>⌥⌘1…9</kbd> | Select a file type |
| <kbd>Return</kbd> | Run the selected result, such as opening a file, copying a calculation, or pasting a clipboard entry |
| <kbd>⌘Return</kbd> | Reveal the selected file in Finder |
| <kbd>⌘Y</kbd> | Quick Look a file or preview a clipboard entry |
| <kbd>⌘C</kbd> | Copy selected query text or the current result |
| <kbd>⌥⌘C</kbd> | Copy a file path |
| <kbd>⇧⌘C</kbd> | Copy a file name |
| <kbd>⌘⌫</kbd> | Clear the search field. Use the context menu to delete a file or clipboard entry. |
| <kbd>⌘K</kbd> | Clear the search field and keep typing |
| <kbd>⌘/</kbd> | Open the search syntax reference |
| <kbd>⌘⇧4 / ⌃⇧⌘4</kbd> | Capture and edit / capture and copy |

Try `wd` for 文档, `ext:pdf` for PDFs, `~/Desktop/ png` to search inside Desktop, or `dm:today ext:md` for Markdown files changed today.

## Oil Spotlight and upstream Oil Find

| | Oil Spotlight | Oil Find |
| --- | --- | --- |
| Project | Independent launcher fork with its own version history | Original project and source of upstream file-search improvements |
| Search workflow | ⌘Space by default, with search scopes, clipboard history, and native capture tools | ⇧⌘F by default in the upstream GitHub edition |
| Downloads and updates | This fork's GitHub Releases | The upstream repository and Oil Find's official website |
| Editions | One free, open-source edition | A free edition and the paid Oil Find Pro add-on |

**Oil Find Pro** is an upstream product. It adds on-device search inside images and documents, including PDFs and Office files, and keeps external-drive indexes searchable after unplugging. The upstream project publishes pricing, licensing, and downloads on its website. [Oil Find official website](https://find.oiloil.org/en) · [Upstream repository](https://github.com/oil-oil/oil-find) · [Oil Find Pro](https://find.oiloil.org/en/pro)

## Privacy

- File search indexes file names and metadata on your Mac. The AI conversation index reads locally saved titles and messages from enabled sources and stays on your Mac.
- Clipboard history is off by default. When enabled, it is encrypted locally with a Keychain-protected key. Editable screenshot history is encrypted separately and retains originals before redaction. Exported images contain the finished pixels.
- Web searches open in your browser after you submit a result. Currency lookups request public reference rates from Frankfurter and keep your amounts and full query on your Mac.
- Recent searches are optional and stored in local preferences.

## Build from source

Use Xcode with the macOS 15.4 SDK or newer. The app is built in Swift 5 language mode and targets macOS 14.

```sh
git clone https://github.com/Sigurd-git/oil-Spotlight.git
cd oil-Spotlight
swift test
scripts/build-app.sh
```

The build produces `build/Oil Spotlight.app`. Run `scripts/install.sh` to build and install into Applications. The installer recognizes prior builds of this fork and preserves their preferences and encrypted histories. macOS may ask for permissions again when the signing identity changes.

For package and signing details, see the [release guide](./docs/RELEASING.md). For implementation details and development conventions, see the [architecture notes](./docs/ARCHITECTURE.md) and [AGENTS.md](./AGENTS.md).

## Contributing and license

Report Oil Spotlight issues and propose changes in the [fork's repository](https://github.com/Sigurd-git/oil-Spotlight/issues). The public code is licensed under [MIT](./LICENSE).
