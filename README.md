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

Releases are built from this repository by `Scripts/release.sh`, so they don't include [the helper](#the-helper).

## Building from source

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
open BetterNotchOut.xcodeproj
```

Pick the **BetterNotchOut** scheme and run. The Xcode project is generated from `project.yml` and isn't committed, so run `xcodegen generate` again after pulling changes that add files or features.

The first time, Xcode asks whether to trust the plugin `SwiftTermBuildInfoPlugin`. It belongs to [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), the terminal in the island, and only writes that package's version into a source file. Click **Trust & Enable**, or pass `-skipPackagePluginValidation` to `xcodebuild`.

SwiftTerm also brings a Metal shader, so Xcode asks for its Metal Toolchain if you don't have it. Download it in Xcode → Settings → Components, or do without: BetterNotchOut doesn't use the shader, and `xcodebuild` leaves it out with `EXCLUDED_SOURCE_FILE_NAMES=Shaders.metal`.

`Scripts/ci.sh` runs the same checks as CI: format lint, every package's tests and a universal Release build. `Scripts/measure-idle.sh` measures the running app's idle CPU, wakeups and memory against its budgets (with the island closed: at most 0.3 % CPU, 1 wakeup a second and 50 MB).

### Signing

Builds are signed **ad hoc** by default, so they run on your own Mac without a certificate or an Apple account. The catch: macOS ties permission grants (Accessibility and others) to the app's signature, and an ad hoc signature changes with every build, so you'd have to grant them again after each rebuild.

Builds from source also have a bundle identifier of their own, `io.github.zakiaminn.betternotchout.dev`, so their permissions, settings and files stay apart from a release's. Only one of the two runs at a time: quit one before you open the other.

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

### Updates

The source has an updater that isn't in a download yet. It's a small program of its own around [Sparkle](https://sparkle-project.org), so the app itself never loads a library from somebody else; [ADR 0012](docs/adr/0012-updates-in-a-program-of-their-own.md) says why. An app you build yourself says "Updates aren't set up", because it isn't signed with the key that updates are checked against. Pull the changes and build again instead.

## Translations

The app is written in English. German and Arabic are in the source, translated by a machine and not checked by anybody yet. Each language is one text file, so correcting one needs nothing but a browser: [App/Languages](App/Languages/README.md) says how, also for a new language.

## Messages from scripts

*In the source, but not in a download yet.*

Links, Shortcuts and programs can put a message on the island. This is off until you turn it on in Settings → Features (Links and Shortcuts, Local API), and a message can only show words: it can't run anything or open files. [ADR 0006](docs/adr/0006-messages-from-outside.md) has the details and the security rules.

**Links and Shortcuts:** open a link like this one, or add the action "Show Message on the Island" to a shortcut.

```bash
open 'betternotchout://show?title=Build%20finished&message=No%20warnings&symbol=hammer.fill&seconds=4'
```

**Local API:** create a token on its page in Settings, then send one line of JSON to 127.0.0.1. The answer says whether it worked.

```bash
printf '{"token":"%s","command":"show","title":"Build finished"}\n' "$TOKEN" | nc -w 1 127.0.0.1 27182
```

## Changes to other programs' settings

*In the source, but not in a download yet.*

Two features add something of theirs to files that belong to you. Both are off until you turn them on in Settings → Features:

- **Agent Approvals** adds a hook to `~/.claude/settings.json` and `~/.codex/hooks.json`, so Claude Code and Codex can ask on the island whether they may run something. Without an answer in two minutes, they ask in the terminal as always.
- **Long Commands** adds four lines to the end of `~/.zshrc`, so the island knows when a command begins and ends.

Everything else in these files stays as it was, a copy is kept from before the first change, and turning the feature off takes the additions out again. Uninstalling the app in Settings → Backup & Reset does the same. If the app is gone already, what's left does nothing: it looks for a script that isn't there any more. You can delete the entries that mention BetterNotchOut by hand. [ADR 0007](docs/adr/0007-agent-hooks-and-approvals.md) has the details and the security rules.

## License

[GPL-3.0](LICENSE). The libraries it uses are listed in [CREDITS.md](CREDITS.md).
