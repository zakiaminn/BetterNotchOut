# Changelog

What changed in each release. `Scripts/release.sh` copies a version's part onto its release page.

## Unreleased

This is in the source, but not in a download yet. Everything new is off until you turn it on, in the welcome window or in Settings → Features.

- **Updates**: BetterNotchOut can look for new versions once a day and install them, if you want that. You can skip a version or get betas. Every update is signed. 0.1.2 can't do this yet, so download this version by hand once more; your settings and permissions stay.
- **Your keys survive updates**: until now macOS asked for your Mac's password after every update before the app could use a key you had saved, such as Spotify's, and that includes 0.1.2. After this update it asks one last time for each saved key; click "Allow". From then on it doesn't ask again.
- **Notifications**: other apps' banners show on the island, with a tab and a badge for what you missed. What you remove from the tab, or clear, stays away, also after a restart of the app; macOS's Notification Center keeps it. Banners can also move to any corner, wait while a Focus is on, and have a sound for each kind. Notifications and messages that come while the island is open show once you close it. An older one doesn't come out again after a newer one, also when a song's title showed in between. While the island is hidden, for example over a full-screen video, macOS shows its own banner, also for messages and calls, so you don't miss anything.
- **Calls and messages**: answer or decline a call beside the notch, see how long a meeting in Zoom, Teams, Slack or the browser has been going, and reply to a new iMessage. What you're typing stays when the next message of the same conversation comes in. A message that isn't for the island, because you're in Messages or a Focus is on, has macOS's banner, so none gets lost. The same goes for a reaction to one of your messages, and when one wasn't delivered. If you allow Contacts, calls and messages show names and pictures instead of numbers; the button for it is on the settings pages of Calls and Message Replies. Camera Guard says when an app turns the camera on.
- **Messages from your scripts**: a link, a shortcut or a program on your Mac can show words on the island. It can't run anything.
- **For developers**: what Claude Code, Codex, Cursor and others used today and what it would cost, a warning before a limit, a real terminal in the island, a clock for commands that take longer than ten seconds, and the results of Xcode's builds.
- **Agent Approvals**: Claude Code and Codex ask on the island whether they may run something.
- **Two features change files of other programs**: Agent Approvals adds a hook to `~/.claude/settings.json` and `~/.codex/hooks.json`, and Long Commands adds four lines to `~/.zshrc`. Turning them off, or uninstalling the app from Settings, takes everything out again.
- **Ask AI**: chat with Claude in the island, with your own API key.
- **Lock screen**: a padlock that shuts and opens beside the notch with a sound, cards such as the battery or your next event, and the lyrics of the song that's playing. They fade in about a second after you lock your Mac, when macOS's own animation is over. If the screen saver locked it, the cards come when you press a key or move the pointer. The cards sit just above the password field until you move them.
- **Face Unlock** (still being tried out, and not certain for the next release): your Mac's camera can unlock it when it sees you. It looks when you press a key or wake the display, also when the screen saver locked your Mac. In the first three seconds after locking it never looks; a key you press in that time counts once they're over. This is a convenience, not security: a good photo or a video of you might pass, and the app has to keep your Mac's password in the Keychain for it. Only turn it on where that's fine. Each time the app starts, also after an update, it needs Touch ID once before it works. The island says so right then, with a "Confirm…" button. When it needs your password again, a new scan or a new setup, the island says that after you unlock your Mac, with a button for it.
- **Desktop**: nine kinds of widgets behind your windows, and a small pet that walks along the bottom of the screen.
- **A welcome window** shows how the island works and lets you choose your tools. Settings have a guide from "I want to…" to the right place, search that jumps to a single setting, and Restore Defaults on every page.
- **Settings are short now**: in 0.1.2 the sidebar was one list of more than a hundred pages. Now it has 16 rows and needs no scrolling: a few general pages, everything you've turned on, and eleven groups such as Music & Sound or Windows & Desktop. A group lists its features with one sentence and a switch each, and what's on is in color. Click one for its settings; the button at the top, or ⌘[, takes you back. A long page shows the few settings most people need, and the rest under "More options". All your settings stay as they are.
- **Searching the settings is fast**: in 0.1.2 typing there could make the app hang. Results are now plain lines that say what a setting is called and where it is, with the best match first. A click, or the arrow keys and Return, takes you to it.
- **Hints take you to the setting**: when a card or a tab needs something first, such as a city, a key or a permission, click its text and Settings open at the right place.
- **A feature you turn on shows how to start it**: in 0.1.2, Cursor Effects, the Lock Button, Mic Mute and six others did nothing you could see until you ticked their button in Settings → Tabs. Now the button comes to the top of the open island when you turn the feature on, and the feature's page in Settings can start it too. If you hide a button, it stays hidden. Buttons that don't fit beside the notch are in a "…" menu. What's on already stays as it is.
- **Settings open with the first click**: in 0.1.2 the window sometimes opened behind the others, and it took a second click to see it. Now it's always in front, on the display you're looking at, and closing it lets you go on typing where you were.
- **The sliders in the Displays tab have names**: in 0.1.2 they only had a symbol, so nothing said that the moon is Extra dim.
- **The brightness slider moves along**: in 0.1.2 it stayed where it was when the brightness keys, Control Center, System Settings or the light sensor changed the brightness. Now it follows while the Displays tab is open, for your Mac's screen and for Apple's displays. Other monitors are too slow to be asked all the time, so what you change on the monitor itself still shows the next time you open the tab.
- **A long event doesn't hide your meetings**: in 0.1.2 an event that lasts for days, without being marked as all-day, stayed on the island with a countdown to its end, and the meetings in between didn't show. Now a meeting that's about to start always goes first, and an event longer than 12 hours only counts down to its start. The menu bar and the shortcuts for the next meeting do the same. What you dismiss stays away, also after a restart of the app; if the event is moved, it shows again.
- **Caps Lock doesn't crash the app any more**: in 0.1.2, pressing it could close BetterNotchOut while one of its windows, such as Settings, was in front. It took HUDs to be on, or Keyboard Cleaner to have the keyboard locked, or the brightness keys to change other makers' monitors too.
- **Volume and brightness show over a full-screen video**: in 0.1.2, with HUDs on, the volume, brightness and keyboard backlight keys worked but showed nothing while a full-screen video hid the island. Now the level comes out for a moment and goes again, and everything else stays hidden. When the island is hidden for another reason, for example because you hid it or while the display is mirrored, macOS shows the level itself.
- **A snapped window goes to its place at once**: in 0.1.2, with Keep Windows Below on and the menu bar hidden on an external display, a window first went under the island and moved down up to a second later. Now it moves once, and the outline you see while dragging shows the same place.
- **What's beside the notch isn't cut off**: in 0.1.2, with "Show a city's time beside the notch" on in World Clock, a time with four digits, such as 10:45, showed as "…". Now the island gets as wide as the text needs. With a closed island smaller than the notch, the symbols beside it no longer end up behind the camera.
- **Extra Brightness says when it can't do anything**: in 0.1.2 its button could be on without making the screen any brighter. That happened at full brightness when the display was set to a preset that ends there, such as "Apple Display (P3-500 nits)" on a MacBook Pro. Now it goes off again, names the preset to choose and opens the right page in System Settings. If macOS allows no extra brightness for another reason, it says so too.
- **Backup & Reset**: save your settings to a file, keep them the same on several Macs through iCloud Drive, clear the caches, start over, or uninstall the app with everything it ever wrote.
- **Languages**: German and Arabic, translated by a machine and not checked by anybody yet. Corrections are welcome: each language is one text file. Times can be shown with 12 or 24 hours.
- **Year in Review**: your time, keys, clicks and focus of a month or a year, as a picture to share if you like. The app counts on your Mac and sends nothing.
- **Send feedback** opens a GitHub issue that's filled in with your versions. You read and change it before you post it. Crash reports stay on your Mac.

## 0.1.2

Fixes from the first round of trying everything by hand, and one new feature.

- The panel stays open while you type in it. Opened with the shortcut, it used to close after a few seconds, even in the middle of a sentence.
- ⌘A, ⌘C, ⌘V, ⌘X and ⌘Z work in every text field. Before, they did nothing.
- The timer fits the panel at its default size, so its Start button isn't cut off.
- The corner that resizes the panel no longer covers buttons such as Save to Notes and the shelf's Trash.
- Break Reminders shows whole names in Settings.
- Icons Behind the Notch asks for Accessibility when it needs it, instead of saying that every icon is visible.
- New: Keep Windows Below. On a display without a notch where the menu bar always hides, windows could slide under the island; this moves them down just below it. It's off until you turn it on in Settings → Features, and it needs Accessibility. So far it has mostly been checked by automated tests.
- To update, download the new version and replace the app. Your settings and permissions stay.

## 0.1.1

- A new logo for the app and the menu bar: a Mac's screen with the notch at the top, an island at the bottom and the Dock in front of it.
- Nothing else changed since 0.1.0. To update, download the new version and replace the app. Your settings and permissions stay.

## 0.1.0

The first beta. Expect rough edges, and please [open an issue](https://github.com/zakiaminn/BetterNotchOut/issues) when you find one.

- An island around the notch that opens into a panel of tools. Displays without a notch get a floating pill.
- On from the start: Home, Now Playing, Calendar, Timers, Clipboard, the file shelf, Drives, Keep Awake and Keyboard Cleaner. Everything else is off until you turn it on in Settings → Features: volume and brightness popups, window snapping, screenshots, a system monitor and more.
- It has only been run on one Mac so far, a 14-inch MacBook Pro with an M1 Pro on macOS 26. Many features that need a permission have only been checked by automated tests, and Intel Macs and external displays haven't been tried.
- The charge limit, fan speeds, Low Power Mode and staying awake with the lid closed need a helper that isn't part of this release.
- There's no automatic updating yet. To update, download the new version and replace the app. Your settings and permissions stay.
