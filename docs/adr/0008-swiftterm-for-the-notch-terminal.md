# 0008. SwiftTerm for the terminal in the island

- Status: accepted
- Date: 2026-12-23
- Milestone: M11

## Context

The island gets a terminal: the user's own shell with colors, prompt icons, history, search, editors such as vim and full-screen programs such as htop. Every new dependency gets an ADR explaining why the platform's own APIs aren't enough; this is SwiftTerm's.

macOS has the lower half. `forkpty` gives a shell a terminal device, and that's a few lines. The upper half is missing: nothing in AppKit reads what programs write to a terminal. That's a language of its own, with cursor movement, scroll regions, two screens, sixteen million colors, wide characters, mouse reports and several keyboard protocols, grown over forty years and full of special cases. Writing it well takes years, and a half-finished one shows up as a broken screen in vim.

Other ways:

- **libghostty:** fast and complete, but it's written in Zig, its interface for other apps wasn't stable when this was decided, and it brings a build toolchain nobody else here needs.
- **A web view with xterm.js:** a browser process with its memory for as long as a shell runs, and every key goes through JavaScript.
- **Only opening the user's terminal app:** the island has that, too, as a button. It isn't a terminal in the island.

## Decision

Use SwiftTerm (MIT), pinned to an exact version (1.21.0), in the Features package as a dependency of the terminal alone (`featureExtras` in `Packages/Features/Package.swift`). It's pure Swift, has an AppKit view and is used by several shipping terminals.

**One shell, started late.** The shell starts when the tab is first shown, as a login shell in the home folder, like in Terminal. It keeps running while the island is closed. It ends when the feature is switched off or the app quits: its terminal device closes, and macOS tells everything in it to hang up.

**The size reaches the shell once.** A new size makes a shell draw its prompt again, and prompts with several lines leave copies behind. So the terminal waits until the island has stopped growing, and only then tells the shell.

**Keys.** The island normally takes Esc, ⌘K and the arrow keys for itself while it's open. While someone types in the terminal, a tab can now ask for all of them (`IslandTab.takesAllKeys`), and the island doesn't close by itself. A click elsewhere, ⌘W or the island's shortcut still close it.

**Icons.** The font is the user's choice. Without one, an installed Nerd Font is used, since prompts such as Powerlevel10k need its icons. We don't ship one: it would add several megabytes for something people with such a prompt already have.

## What programs in the terminal may do

What a terminal shows can come from anywhere: a web page, a log, another computer. SwiftTerm has a ready-made view with a shell behind it, but that one opens any link with whatever macOS likes and hands the clipboard to any program that asks. So the island uses the parts below it and answers these questions itself:

| Request | Answer | Checked by |
|---|---|---|
| Read the clipboard (OSC 52) | Never. It may come from another computer. | `protectsTheClipboard` |
| Change the clipboard (OSC 52) | Never. The next paste would be someone else's text. | `protectsTheClipboard` |
| Open a link | Only with ⌘ and a click. `http`, `https` and `mailto` open; a file is shown in the Finder, not opened; everything else does nothing. | `links` |
| Show a picture from a file (Kitty graphics) | Never from a file, only sent as data. | Set in `ShellView` |
| Report the window's title, move or resize the window | No answer. | SwiftTerm's own default |

Pasting is the other way around: the text comes from outside, and a hidden code in it could end the paste early, so that a shell runs the rest at once. SwiftTerm sends the clipboard as it is; the island takes control characters out first (`pastesSafely`).

Nothing that's typed or shown goes into the app's log.

## Consequences

- SwiftTerm brings a build plugin, `SwiftTermBuildInfoPlugin`. It runs a small program from the same package that writes the package's git branch, tag and commit into a source file; we read both for 1.21.0. Xcode asks once whether to trust it. Our scripts pass `-skipPackagePluginValidation`, since nobody is there to click. **When the version changes, read the plugin again first.**
- It also brings a Metal shader for a second way of drawing, which we don't turn on. Xcode 26 can't compile shaders without an extra download, the Metal Toolchain, so our scripts leave the file out (`EXCLUDED_SOURCE_FILE_NAMES=Shaders.metal`). Someone who builds in Xcode itself needs the download, because a project can't change the settings of its packages. The last version without the shader is 1.11.2, ten months older, which is too old for something that reads what other computers send.
- It also resolves two packages of Apple's that it uses for its own tools (swift-argument-parser and swift-docc-plugin). They aren't linked into the app.
- A release grows by 1.6 MB for Apple silicon and 1.8 MB for Intel, 3.4 MB together. That's the same archive built with and without the terminal, our own code for it included.
- SwiftTerm's MIT license is GPL-3.0-compatible; it's listed in `CREDITS.md`.
