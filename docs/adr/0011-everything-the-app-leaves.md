# 0011. Everything the app leaves on a Mac

- Status: accepted
- Date: 2026-12-23
- Milestone: M13

## Context

An app that is moved to the Trash leaves its settings, files and Keychain entries behind. This one can also leave a helper that runs as root, a login item, and lines in `~/.zshrc`, `~/.claude/settings.json` and `~/.codex/hooks.json`. Whoever tries the app should be able to get rid of all of it with one button (APP-06), also when the feature that wrote something has been off for months.

The same knowledge is needed for backups (what may be copied?), for sharing settings between Macs (what is only true on this one?), for resetting and for clearing the cache (APP-05).

There is a trap in testing it. Builds from source used the released app's folder and Keychain entries, so trying the uninstaller in one would have deleted the developer's own clipboard history.

## Decision

**One list in the code.** `AppTraces` names every file, setting and Keychain entry. Backup, sync, reset, cache and uninstall read it. `AppTracesTests` reads the source code and fails when something writes a file, a setting or a secret that isn't in the list, so nobody has to remember.

**Every copy of the app has names of its own.** The released app keeps `BetterNotchOut` and its bundle identifier. Any other copy adds what its identifier adds, for example `BetterNotchOut dev`. This covers the folder in Application Support, the one in iCloud Drive and the Keychain services. A build from source can now be reset or uninstalled without touching the released app.

**Nothing in the housekeeping code knows a real place.** Folders, settings domain, Keychain, helper, login item, Trash and permissions are all handed in. The tests use a made-up home folder and stand-ins.

**Features take back their own changes.** `Feature.undoOutsideChanges` works without a running feature and uses the code that also runs when the switch is turned off: the hook installers for Agent Approvals and Long Commands, the limiter for Charge Limit, the microphone for calls.

### What there is

| Where | What | On uninstall |
|---|---|---|
| `~/Library/Application Support/BetterNotchOut` | One folder per feature: histories, clipboard, shelf, pets, widgets, the hooks' scripts, their backups and sockets | Deleted |
| `~/Library/Preferences/<bundle identifier>.plist` | All settings, shortcuts, window and menu bar positions | Deleted, once more after the app has ended |
| `~/Library/Caches`, `HTTPStorages`, `WebKit`, `Saved Application State` | What macOS keeps for the app and its updater | Deleted |
| Keychain, `<bundle identifier>` | Tokens, API keys, calendar passwords and links | Deleted, whoever stored them: the keeper (0014) or an earlier version |
| Keychain, `<bundle identifier>.faceunlock` | The sealed face and login password | The same |
| `~/.zshrc`, `~/.claude/settings.json`, `~/.codex/hooks.json` | Our lines, only if the user turned the features on | Taken out; the original bytes come back if nobody changed the file since |
| `/Library/PrivilegedHelperTools`, `/Library/LaunchDaemons` | The helper, only if the user installed it | It puts charging, fans and sleep back and removes itself; macOS asks for the password |
| Login items | "Open at login" | Taken out |
| System Settings, Privacy & Security | Permissions | `tccutil reset All <bundle identifier>` |
| iCloud Drive, `BetterNotchOut` | Synced settings, saved clips | Only if the user ticks it, because other Macs use the folder |
| Folders the user chose | Screenshots, recordings, converted files, notes | Stay; they belong to the user |

### In which order

What can still be cancelled comes first. The helper asks for a password; if the user cancels, nothing has happened. Then the features stop and take back their changes. If another program's file can't be changed, uninstalling stops there and says which one. The backups of these files are in the app's folder, so that folder isn't deleted before the user has decided. Only then come the login item, the Keychain, files, permissions and the app itself.

macOS writes the settings file once more when an app ends. A small shell script therefore waits for the app and deletes the rest. It gets the paths as arguments and never as part of its text, and only paths inside the user's Library that carry the app's name.

### Backups and sharing

A backup file is readable JSON with the settings that differ from the standard and the few files a user arranges by hand (pets, widgets, the teleprompter's script). It has no passwords and no histories. A file can be edited or come from someone else, so reading takes only names from the list. It never turns on Face Unlock, Agent Approvals, Long Commands or the Local API: those need a password, change other programs' files or open a port, and a person has to turn them on.

Sharing between Macs is a folder in iCloud Drive. Each Mac writes one file of its own and reads all of them, so two Macs never write the same file and iCloud makes no conflicted copies. Every setting has the time of its last change, and the latest one wins. Displays, folders, calendars and hardware limits stay on their Mac. A new Mac takes over the shared settings first and adds what only it has.

## Alternatives

- **An uninstaller of its own**, or a script to download. It wouldn't know the version it removes, and the hook installers live in the app.
- **Only deleting the folder and settings.** Simple, but it would leave a root helper and lines in other programs' files behind.
- **CloudKit or the iCloud key-value store.** Both need an entitlement from a paid developer account.
- **One shared file for all Macs.** Two Macs that write at the same time get a conflicted copy, and one of them loses its change.

## Consequences

- Someone who adds a feature that writes a new kind of file has to list it, or the tests fail.
- Data of builds from source from before this change stays in the released app's folder.
- `tccutil` resets the permissions of this app only. If it fails, the entries stay in System Settings without any effect.
