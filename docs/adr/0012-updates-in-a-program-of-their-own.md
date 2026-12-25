# 0012. Updates in a program of their own

- Status: accepted
- Date: 2026-12-23
- Milestone: M13

## Context

The app should be able to update itself (APP-07): look once a day if the user wants that, offer betas, let people skip a version. Sparkle is what nearly every Mac app outside the App Store uses for this, and it's the only serious candidate.

Sparkle is a framework, and a framework has to be loaded. The hardened runtime only lets a program load libraries that Apple or its own team signed. There is no paid developer account, so the release certificate is self-signed and has no team. A program that wants to load Sparkle therefore needs the exception `com.apple.security.cs.disable-library-validation`.

In this app that exception would be expensive. The app holds Accessibility, so it can read and control every other program, and with Face Unlock on it can get the login password. With the exception, anybody who can place a library where the app looks for one, or change one it loads, runs code with all of that.

## Decision

**Sparkle runs in a program of its own**, `Contents/Helpers/BetterNotchOut Updater.app`. It does one check and ends. Only this program has the exception. The app itself never links or loads Sparkle and keeps library validation. `Scripts/check-updater.sh` checks both in CI and for every release.

- The app starts the updater through macOS (`NSWorkspace`), not as a child process, so none of the app's permissions reach it. Its own list of rights has the exception and nothing else.
- The updater only updates the app it's inside of: it looks for a bundle three folders up whose identifier is its own without `.updater`.
- Sparkle is told that the app is both what's replaced and what has to end first. It asks the app to quit, replaces it and opens it again. Its notes (last check, skipped version) are in the app's own settings, so uninstalling removes them.

**Off until the user wants it.** Nothing asks the network before the user turns on the daily check in the welcome window or in Settings, or clicks "Check Now". The daily check is one wake-up a day. It reads one file from GitHub Releases. No system profile is sent.

**Two signatures.** Every update has an Ed25519 signature made with a key only the maintainer has, and the public half is in the app. The list of versions (the "appcast") is signed with the same key, names the app it's for, and is refused without a valid signature however long that lasts. Whoever takes over the GitHub account can stop updates, but can't offer anything: no program, no text, no link.

**Betas** are entries with the channel `beta` in the same list. The list lies with the newest ordinary release, because that's what GitHub's "latest" link finds. `Scripts/release.sh` puts a new list there when it publishes a beta.

**Without a key the app still builds.** The public key is a build setting that is empty in the source. Settings then says that updates aren't set up and links to the releases.

**The version is pinned** in `project.yml`. Sparkle's code replaces the app, so a new version is read before it's used.

**What's taken out.** Sparkle's XPC services are for sandboxed apps and left out, as its own documentation says. So are its headers.

## Alternatives

| | Exception in the app | Holds the app's permissions | Work |
|---|---|---|---|
| Sparkle in the app, with the exception | Yes | Yes | Least |
| **Sparkle in a program of its own** | No | No | A small program and a script |
| Sparkle built from source into the app as a static library | No | Yes: its code reads files from the network inside the app | We'd keep our own build of it |
| An updater written here | No | Could be either | Most, and the part where mistakes hurt most |
| Only a link to the releases | No | No | None, but people stay on old versions, also when a security problem was fixed |

A paid developer account would solve this with a team identifier. If there is one some day, the separate program still does no harm.

## Consequences

- The updater's exception remains a weak spot, but a small one. Someone who can change files inside the app can replace the whole app anyway; macOS then sees a different signature and takes the permissions away.
- 0.1.2 has no updater. Its users install the next version by hand once more.
- Losing the private key means that no installed copy can be updated any more: without a paid account Sparkle can't change to another key. It has to be backed up like the signing certificate.
- The app's bundle has a second program with its own small copy of Sparkle, about 2.5 MB.
- The tables in 0007 and 0009 stay as they are: the app gets no new right and no new way in. The updater has no code that touches the agents' socket or the vault, and for the Keychain it's another program, which macOS doesn't give the vault's entry to without asking. It's signed with the same certificate as the app, but the keeper (0014) wants the app's identifier as well, so it doesn't answer the updater.
