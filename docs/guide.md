# Guide

What doesn't fit on the [front page](../README.md): updating, messages from your own scripts, and which files of other programs BetterNotchOut changes.

## Installing and updating

- **Open Anyway** is in System Settings → Privacy & Security, under Security. The button is there for about an hour after macOS blocked the app.
- On macOS 14, you can right-click the app and choose **Open** instead.
- 0.1.2 can't update itself. To update, replace the app with the new version. Every release is signed with the same certificate, so macOS keeps the permissions you gave it.
- Each release page has a SHA-256 checksum to compare your download with.
- Releases are built from this repository by `Scripts/release.sh`, so they don't include [the helper](../CONTRIBUTING.md#the-helper).

## Messages from scripts

*In the source, but not in a download yet.*

Links, Shortcuts and programs can put a message on the island. This is off until you turn it on in Settings → Features (Links and Shortcuts, Local API), and a message can only show words: it can't run anything or open files. [ADR 0006](adr/0006-messages-from-outside.md) has the details and the security rules.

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

Everything else in these files stays as it was, a copy is kept from before the first change, and turning the feature off takes the additions out again. Uninstalling the app in Settings → Backup & Reset does the same. If the app is gone already, what's left does nothing: it looks for a script that isn't there any more. You can delete the entries that mention BetterNotchOut by hand. [ADR 0007](adr/0007-agent-hooks-and-approvals.md) has the details and the security rules.
