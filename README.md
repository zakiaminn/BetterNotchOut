# BetterNotchOut

A free, open-source Dynamic Island for your Mac's notch.

The closed notch shows what's happening: music, timers, calls, downloads, AI agents waiting on you. Hover or click it to open a panel of tools like a music player, clipboard history, file shelf, calendar, system monitor and terminal. Macs and displays without a notch get the same island as a floating pill.

- **Native**: Swift and SwiftUI, no Electron
- **Light**: near-zero idle CPU, and switched-off features cost nothing
- **Private**: no telemetry, no accounts, nothing leaves your Mac unless a feature you turn on needs it
- **Free**: GPL-3.0, no license keys

> **Status:** early development. Nothing to install yet.

## Requirements

- macOS 14 Sonoma or later
- Apple silicon or Intel

## Building from source

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
open BetterNotchOut.xcodeproj
```

Pick the **BetterNotchOut** scheme and run. The Xcode project is generated from `project.yml` and isn't committed, so run `xcodegen generate` again after pulling changes that add files or features.

`Scripts/ci.sh` runs the same checks as CI: format lint, every package's tests and a universal Release build. `Scripts/measure-idle.sh` measures the running app's idle CPU, wakeups and memory against its budgets (with the island closed: at most 0.3 % CPU, 1 wakeup a second and 50 MB).

### Signing

Builds are signed **ad hoc** by default, so they run on your own Mac without a certificate or an Apple account. The catch: macOS ties permission grants (Accessibility and others) to the app's signature, and an ad hoc signature changes with every build, so you'd have to grant them again after each rebuild.

To keep grants across builds, sign with your free Personal Team instead:

1. In Xcode, open Settings → Accounts, add your Apple ID and note your team's ID.
2. Copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` and put your team ID in it.
3. Run `xcodegen generate` again.

`Config/Signing.local.xcconfig` is gitignored, so your team ID never ends up in a commit.

## License

[GPL-3.0](LICENSE)
