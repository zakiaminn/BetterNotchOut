# Contributing

Found a problem or have an idea? [Open an issue](https://github.com/zakiaminn/BetterNotchOut/issues). This page is for building BetterNotchOut yourself and for correcting its translations.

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

## Signing

Builds are signed **ad hoc** by default, so they run on your own Mac without a certificate or an Apple account. The catch: macOS ties permission grants (Accessibility and others) to the app's signature, and an ad hoc signature changes with every build, so you'd have to grant them again after each rebuild.

Builds from source also have a bundle identifier of their own, `io.github.zakiaminn.betternotchout.dev`, so their permissions, settings and files stay apart from a release's. Only one of the two runs at a time: quit one before you open the other.

To keep grants across builds, sign with your free Personal Team instead:

1. In Xcode, open Settings → Accounts, add your Apple ID and note your team's ID.
2. Copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` and put your team ID in it.
3. Run `xcodegen generate` again.

`Config/Signing.local.xcconfig` is gitignored, so your team ID never ends up in a commit.

## The helper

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

## Updates

The source has an updater that isn't in a download yet. It's a small program of its own around [Sparkle](https://sparkle-project.org), so the app itself never loads a library from somebody else; [ADR 0012](docs/adr/0012-updates-in-a-program-of-their-own.md) says why. An app you build yourself says "Updates aren't set up", because it isn't signed with the key that updates are checked against. Pull the changes and build again instead.

## Translations

The app is in English only. German and Arabic are in the source, translated by a machine, but they aren't in the app, because nobody has read them yet. A language gets in once somebody who speaks it has read it. Each one is a text file, so correcting it needs nothing but a browser: [App/Languages](App/Languages/README.md) says how, also for a new language.
