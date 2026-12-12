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

### The helper

Most features need no special rights. Four do, because macOS lets only an administrator change these things: the charge limit, fan speeds, Low Power Mode and staying awake with the lid closed. They share one small helper, which runs as root and understands only those few commands, only from the copy of BetterNotchOut that installed it. [ADR 0005](docs/adr/0005-privileged-helper.md) explains how it works and how it fails safely.

The helper's source isn't part of this repository, so an app you build from it says "Helper not included" and leaves those four features out. The charge limit still works on Macs where macOS has one of its own. Everything else works the same.

In a copy that has the helper, nothing is installed until you ask for it:

- **Install:** turn one of the four features on, open its page in Settings and press **Install…** next to Helper. macOS asks for an administrator's password; BetterNotchOut never sees it.
- **Update:** when Settings says the helper needs an update, press **Update…**. With an ad hoc signature that's after every new build, because the helper only listens to the exact build that installed it.
- **Remove:** press **Remove…** in the same place. The helper first puts charging, fans and sleep back to how macOS handles them, then it's deleted.

If the app is gone already, these commands remove it by hand:

```bash
sudo launchctl bootout system/io.github.zakiaminn.betternotchout.helper
```

```bash
sudo rm -rf /Library/PrivilegedHelperTools/io.github.zakiaminn.betternotchout.helper /Library/LaunchDaemons/io.github.zakiaminn.betternotchout.helper.plist "/Library/Application Support/io.github.zakiaminn.betternotchout.helper"
```

Tests never touch the hardware: the controller, the power settings and the battery all have in-memory versions.

## License

[GPL-3.0](LICENSE)
