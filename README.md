<img src="App/Assets.xcassets/AppIcon.appiconset/icon-256.png" alt="" width="128" height="128">

# BetterNotchOut

A free, open-source Dynamic Island for your Mac's notch.

The closed notch shows what's happening: music, timers, your next meeting, downloads. Hover or click it to open a panel of tools like a music player, clipboard history, file shelf, calendar and system monitor. Macs and displays without a notch get the same island as a floating pill.

- **Native**: Swift and SwiftUI, no Electron
- **Light**: near-zero idle CPU, and switched-off features cost nothing
- **Private**: no telemetry, no accounts, nothing leaves your Mac unless a feature you turn on needs it
- **Free**: GPL-3.0, no license keys

> **Status:** first beta. Many features have only been checked by automated tests or on one Mac.

[Website](https://zakiaminn.github.io/BetterNotchOut/) · [Download](https://github.com/zakiaminn/BetterNotchOut/releases/latest) · [Changelog](CHANGELOG.md)

<a href="https://www.buymeacoffee.com/zakiaminn"><img src="site/coffee.svg" alt="Buy me a coffee" width="196" height="50"></a>

## Requirements

- macOS 14 Sonoma or later
- Apple silicon or Intel

## Install

Download `BetterNotchOut.dmg` from the [latest release](https://github.com/zakiaminn/BetterNotchOut/releases/latest). BetterNotchOut isn't notarized by Apple, because that needs a paid developer account, so macOS blocks it the first time and you allow it once:

1. Drag BetterNotchOut into Applications and open it from there.
2. macOS says it can't check the app. Press **Done**, not Move to Trash.
3. Open System Settings → Privacy & Security and scroll down to Security.
4. Press **Open Anyway** next to BetterNotchOut and enter your password. The button is there for about an hour after step 2.

On macOS 14, you can right-click the app and choose **Open** instead.

0.1.2 can't update itself. To update, replace the app with the new version. Every release is signed with the same certificate, so macOS keeps the permissions you gave it. Each release page has a SHA-256 checksum to compare your download with.

Releases are built from this repository by `Scripts/release.sh`, so they don't include [the helper](CONTRIBUTING.md#the-helper).

## Guide

The [guide](docs/guide.md) has updating, messages from scripts and the changes to other programs' files.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) says how to build the app yourself and how to correct a translation.

## License

[GPL-3.0](LICENSE). The libraries it uses are listed in [CREDITS.md](CREDITS.md).
