# 0013. Languages in a compact form

- Status: accepted for the machinery; how many languages ship is open
- Date: 2026-12-23
- Milestone: M13

## Context

The app has 3,421 English texts in 104 String Catalogs, 2,897 of them different. Version 1 ships English; the goal is 134 languages, translated by a machine first and corrected by people afterwards.

Done the usual way, every catalog becomes one table per language, and every table repeats the English texts as its keys. For German that's 303 kB, or 549 kB on disk, because each of the 104 files takes whole blocks. 134 languages would take about 40 MB, or 73 MB on disk. The whole app may have 50 MB, and more than 40 are used.

String Catalogs also keep all languages in one file. With 134 of them each file would be a hundred times its size, and two people who correct two languages would change the same file.

macOS can only look texts up in folders on disk. SwiftUI's `Text` and `String(localized:)` don't ask a subclass of `Bundle`, so the texts can't come from memory.

## Decision

**One file per language in the repository**: `App/Languages/de.json` has the English text on the left and the German one on the right. That's easy to correct in the browser and easy to review. The English texts stay in the String Catalogs, which Xcode fills from the code.

**One small file per language in the app.** `Scripts/languages.py` runs during the build. It writes the English texts once, and for each language only its translations, in the same order, packed with LZMA. The English texts take 29 kB, German 33 kB and Arabic 34 kB. `languages.py size` measures it.

**Unpacked when it's needed.** The first time the app starts in German, it writes the texts to `~/Library/Application Support/BetterNotchOut/languages` as a bundle that macOS can read. The folder's name has a checksum of the packed files, so an update makes a new one and deletes the old one. If anything goes wrong, the app is in English. In English none of this runs.

**One table for all modules.** Most English texts mean the same everywhere. Where one doesn't, a module can have its own translation; it then gets a bundle of its own.

**macOS chooses the language.** Each language also has an ordinary, tiny `de.lproj` in the app with the reasons for permissions. With it, macOS picks the language by the user's list, formats dates and numbers to match, turns the layout around for Arabic, and offers the app in System Settings → Language & Region. The app's own picker writes the same setting (`AppleLanguages`, for this app only) and needs a restart, like the one in System Settings.

**12 or 24 hours** works the same way, with the setting macOS itself uses (`AppleICUForce24HourTime`).

**Honest about quality.** Each file says whether a machine or people translated it, and the settings show it. Texts without a translation stay English.

**Checked.** `languages.py check` runs in CI. A translation with a missing or wrong placeholder could crash the app, so it fails there. So does a translation whose English text is gone.

### From right to left

SwiftUI mirrors everything it draws, but it tells the pointer's place from the left. Dragging cards on Home, the panel's grip and swiping between tabs take that into account. Playback controls and pictures of the screen are never mirrored, as Apple recommends (`keepsLeftOnLeft()`). Key combinations inside a sentence would come out backwards, so the packer marks them; translators don't have to.

`PagePictures` draws every settings page and the tour in any language without showing a window: that's how the Arabic pages were checked.

## How many languages?

This is the owner's decision. The numbers, with 48 kB on disk per language (36 for the pack, 12 for the `.lproj` folder):

| | In the app | Work |
|---|---|---|
| English, German and Arabic (now) | 0.14 MB | Done; German and Arabic by a machine |
| About 20 large languages | about 1 MB | About 1.7 million characters to translate |
| All 134 | about 6.4 MB | About 11.6 million characters to translate, and about 34 MB in the repository |

The app may have 50 MB and has 48.2 MB now, so **there's room for about 35 more languages**. All 134 fit only if the app is built for size instead of speed (`SWIFT_OPTIMIZATION_LEVEL=-Osize`): a trial build that way had 42.5 MB. That switch is off, because nobody has compared how smooth the animations are with it. Either way nothing has to be downloaded.

The larger cost is in the quality: nobody here can check most of them. The advice is to ship a few languages whose speakers can be asked, and to add more when somebody offers to read them.

## Alternatives

- **Ordinary tables.** Nothing to build, but the size above.
- **`.loctable`, Apple's own format for many languages in one file.** It repeats the English texts for each language too, and Xcode has no way to make one.
- **Downloading languages.** Smallest app. But it needs a server or a release file per language, a signature check, and a first start without a network would be in English. It stays possible: a downloaded file would have the same form.
- **Translating with macOS on the user's Mac.** Only from macOS 15 on, with about 20 languages, and nobody could correct a mistake.

## Consequences

- Code writes `bundle: .texts` instead of `bundle: .module`. A new module needs the small file `Texts.swift`.
- After changing a text in the code, export the catalogs once (`xcodebuild -exportLocalizations`) and run `languages.py check`; it names the translations that lost their English text.
- The unpacked language is about 300 kB on disk. "Clear Cache" and the uninstaller delete it.
- A program with access to the user's files could change the unpacked texts. It could change much more than that, so they aren't checked again.
