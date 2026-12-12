# 0005. A small privileged helper, installed only when asked

- Status: accepted
- Date: 2026-12-12
- Milestone: M9

## Context

Four features need root: stopping the battery at a limit and holding fans (both write to the System Management Controller, which takes writes only from root), switching Low Power Mode, and staying awake with the lid closed (both are `pmset` settings). Everything else in the app runs without it.

Running the app itself as root is out of the question. Asking for the password each time would make the charge limit useless, because it has to react at any hour. So a small program has to run as root in the background, and it has to be small enough to check in one sitting.

Ways to install one:

- **`SMAppService.daemon`** (macOS 13+): the recommended way. It's made for apps signed with a developer certificate; builds here are signed ad hoc unless the developer sets up their own, so it can't be relied on.
- **`SMJobBless`**: deprecated, and it needs a team's signature on both sides too.
- **A launchd job put in place by a script** that macOS runs after asking for an administrator's password: works with any signature, and leaves two files that are easy to find and delete.

## Decision

The helper is a Swift package of its own: a launchd daemon that links nothing of the app except `HelperInterface` (in `Packages/SystemBridge`), the list of commands both sides share. Its source isn't published with the rest, so it's an optional part of the build (`BNO_HELPER` in `project.yml`): without it the app builds and runs, and says the helper isn't included where it would be needed. With it, the helper sits in the app bundle and does nothing there. It gets installed only when the user presses Install in the settings of a feature that needs it.

**What it can do.** Seven commands, each with checked numbers: set a charge limit, charge fully once, charge normally, hold a fan at a speed, release a fan, Low Power Mode on or off, stay awake with the lid closed on or off. Plus one question: what it's doing. It never takes a path, a key name or a command line from a caller, never starts a shell, and runs one other program, `/usr/bin/pmset`, with arguments written in its source.

**Who can talk to it.** Only the app that installed it. The app's code signature requirement is written into the launchd job at install time, and macOS checks it for every message (`setConnectionCodeSigningRequirement`). The app checks the helper's signature the same way. With an ad hoc signature the requirement names one exact build, so a rebuilt app has to install the helper again; with a certificate it survives updates.

**Installing and removing.** The script copies the helper to `/Library/PrivilegedHelperTools`, checks the copy's signature there, where the user's other programs can't swap it any more, and only then starts it. Remove stops the helper, which undoes its changes first, and deletes the helper, its launchd job and its folder in `/Library/Application Support`. The password goes to macOS's own prompt; the app never sees it.

**What happens when something goes wrong.** Each change is written to a file before it's made, so a helper that crashed puts things back when launchd starts it again.

- Fans go back to the firmware at 95 °C, when no temperature can be read, when the app quits, crashes or loses its connection, when the Mac sleeps, and when the helper stops. From 75 °C up they turn faster than asked, reaching full speed at 95 °C. A speed the user picks is a floor, never a ceiling.
- Staying awake with the lid closed ends with the app, and goes back to whatever the setting was before.
- The charge limit outlives the app, because that's its point. While the Mac sleeps, the charger is connected and charging is paused, so the battery can neither run down nor pass the limit unwatched.
- The helper ends by itself when nobody's connected and there's nothing to keep up.

**Where macOS has its own.** Macs whose macOS has a charge limit of its own use that one, without the helper.

**Testing.** The controller, `pmset`, the battery and the file are behind protocols with in-memory versions. The tests never touch the hardware.

## Consequences

- The charge limit and the fans use undocumented controller keys, which differ between Macs and change with firmware. The helper looks for the ones it knows and says "unsupported" when there are none.
- The helper can't be updated silently. When the app's copy no longer matches the installed one, Settings offers Update, which asks for the password again.
- If the project gets a certificate one day, `SMAppService` can replace the script without changing the helper's code.
