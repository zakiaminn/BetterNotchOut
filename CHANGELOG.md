# Changelog

What changed in each release. `Scripts/release.sh` copies a version's part onto its release page.

## 0.1.2

Fixes from the first round of trying everything by hand, and one new feature.

- The panel stays open while you type in it. Opened with the shortcut, it used to close after a few seconds, even in the middle of a sentence.
- ⌘A, ⌘C, ⌘V, ⌘X and ⌘Z work in every text field. Before, they did nothing.
- The timer fits the panel at its default size, so its Start button isn't cut off.
- The corner that resizes the panel no longer covers buttons such as Save to Notes and the shelf's Trash.
- Break Reminders shows whole names in Settings.
- Icons Behind the Notch asks for Accessibility when it needs it, instead of saying that every icon is visible.
- New: Keep Windows Below. On a display without a notch where the menu bar always hides, windows could slide under the island; this moves them down just below it. It's off until you turn it on in Settings → Features, and it needs Accessibility. So far it has mostly been checked by automated tests.
- To update, download the new version and replace the app. Your settings and permissions stay.

## 0.1.1

- A new logo for the app and the menu bar: a Mac's screen with the notch at the top, an island at the bottom and the Dock in front of it.
- Nothing else changed since 0.1.0. To update, download the new version and replace the app. Your settings and permissions stay.

## 0.1.0

The first beta. Expect rough edges, and please [open an issue](https://github.com/zakiaminn/BetterNotchOut/issues) when you find one.

- An island around the notch that opens into a panel of tools. Displays without a notch get a floating pill.
- On from the start: Home, Now Playing, Calendar, Timers, Clipboard, the file shelf, Drives, Keep Awake and Keyboard Cleaner. Everything else is off until you turn it on in Settings → Features: volume and brightness popups, window snapping, screenshots, a system monitor and more.
- It has only been run on one Mac so far, a 14-inch MacBook Pro with an M1 Pro on macOS 26. Many features that need a permission have only been checked by automated tests, and Intel Macs and external displays haven't been tried.
- The charge limit, fan speeds, Low Power Mode and staying awake with the lid closed need a helper that isn't part of this release.
- There's no automatic updating yet. To update, download the new version and replace the app. Your settings and permissions stay.
