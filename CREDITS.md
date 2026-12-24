# Credits

BetterNotchOut is built on these open-source projects. Thank you to their authors.

| Project | License | Used for |
|---|---|---|
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus | MIT | Global shortcuts and the shortcut recorder |
| [GRDB.swift](https://github.com/groue/GRDB.swift) by Gwendal Roué | MIT | SQLite stores: clipboard history, saved lists and snippets |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) by Miguel de Icaza | MIT | The terminal in the island |
| [Sparkle](https://github.com/sparkle-project/Sparkle) by Andy Matuschak, the Sparkle Project and others | MIT | Updates, in a small program of its own (see docs/adr/0012) |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | MIT | Generating the Xcode project (build tool only) |

## Ideas

| Project | License | Idea |
|---|---|---|
| [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) | BSD-3-Clause | Reading Now Playing by loading a library into the system perl (our adapter is our own code; see docs/adr/0003) |

## Made for this app

Nothing here was taken from another app or a library, so there's nobody to credit and nothing to license. It's under the same license as the rest of the code.

| What | How it was made |
|---|---|
| The desktop pets, their hats, their furniture and the small pictures around them | Drawn pixel by pixel as text in `Packages/Features/Sources/DesktopPet/PetArt.swift` |
| The lock and unlock sounds | Computed when they're played; there are no sound files |
| The padlock of the lock island and the face of Face Unlock | Drawn in code |
