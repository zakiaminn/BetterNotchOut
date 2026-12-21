# 0006. Messages from links, Shortcuts and programs

- Status: accepted
- Date: 2026-12-21
- Milestone: M10

## Context

Scripts, Shortcuts and other programs should be able to put a message on the island: a build has finished, a backup is running. Anything that takes input from outside can be misused, so it has to be clear what can come in and what it can do.

There are three ways in:

- **Links**, `betternotchout://show?title=…`. Any app and any web page can open one, usually after macOS or the browser asks.
- **Shortcuts**, through the action "Show Message on the Island".
- **Programs**, over a local connection. Unlike a link, it can say whether it worked, change a message it showed before and draw a progress bar.

## Decision

**All three end in the same place**, `IslandMessage` in NotchKit, which checks everything once: a title of at most 120 characters, a text of at most 500, 1 to 10 seconds, the name of an SF Symbol, a progress from 0 to 1. Control characters and the ones that turn the direction of text around are taken out. What comes out is words to draw. There is no field for a path, a link, a command or a button, so there is nothing to open or run.

**Two switches, both off by default:** Links and Shortcuts, and Local API. While they're off, a link does nothing, the Shortcuts action says that it's switched off, and no port is open.

**A message says where it came from** ("From a link", "From Shortcuts", "From a program on this Mac"), so it can't pass for one of the app's own. It counts as news that can wait, so it's held while a Focus is on if the user wants that.

**The local API** is one JSON object per line over TCP, answered with one line. It knows three commands: `status` (the app's name, version and commands), `show` and `hide`.

```
{"token":"…","command":"show","title":"Build finished","message":"No warnings","symbol":"hammer.fill","seconds":4,"progress":1,"id":"build"}
{"ok":true}
```

Plain lines rather than HTTP, on purpose. HTTP is what browsers speak, and a web page can make a browser send requests to a port on the same Mac.

## Security pass over the local API

Checked against the code and by tests that open real sockets (`LocalAPITests`):

| Rule | How it's kept | Checked by |
|---|---|---|
| Off by default | The feature is off. Even switched on, nothing listens until the user makes a token. | `needsAToken`; no open port in a running build |
| Only this Mac can connect | The listener is bound to 127.0.0.1 and to the loopback interface. A connection from any other address is dropped as well. | `staysOnThisMac` tries every other IPv4 address of the Mac |
| A random 256-bit token | 32 bytes from `SecRandomCopyBytes`. Without random numbers there is no token. | `needsAToken` |
| The token on every request | Each line is checked, not just the first one of a connection. Without the right token the connection ends, and nothing says what else was wrong with the line. | `refusesStrangers` |
| Compared in constant time | Both sides are hashed with SHA-256 and all 32 bytes are compared, so neither the length nor the first wrong character shows in the time. | `comparesTokens` for the result; the timing by reading the code |
| Limits | 20 requests at once and 5 a second after that. Wrong tokens have a limit of their own: 5, then one every 10 seconds, and the rest are cut off without an answer. 16 KB a line, 8 connections, 30 seconds of silence. | `limitsUse` |
| No command runs code or opens files | The commands are a closed list, and a message is only words. | `refusesRequests`, `refusesLinks` |
| Web pages can't use it | The first line of an HTTP request isn't a request here, so the connection ends before the body is read. | `refusesStrangers` |
| The token is only in the Keychain | The settings hold the date it was made, nothing else. It's never on screen. Copying it marks the clipboard as holding a secret, so clipboard managers leave it out. | `needsAToken` |
| Nothing of a message or token in the log | The log says that a message was shown or refused. | Reading the code |
| A lost token can be replaced | New Token ends the old one and every open connection at once. The port is closed before the new one opens. | `replacesTheToken` |

What it doesn't protect against:

- **A program running as the same user that gets hold of the token**, for example from a script it was saved in. It can show messages, and that's all.
- **A program that takes the port first.** The app then says that it can't listen, but a script that doesn't check the answer has sent its token to that program. Make a new one if that happens.
- **Misleading words.** A message can say anything. It has no buttons and no text fields, and always names its source.

## Consequences

- A new command has to be added to the closed list, and has to keep the table above true.
- Programs that only know HTTP need a line of shell, or a link.
- macOS ties the token in the Keychain to the app's signature, so a build signed another way may have to ask for the login password before it can read it.
