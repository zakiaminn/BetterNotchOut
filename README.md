<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon-256.png" alt="" width="112" height="112">
</p>

<h1 align="center">BetterNotchOut</h1>

<p align="center">A free, open-source Dynamic Island for your Mac's notch.</p>

<p align="center">
  <a href="https://github.com/zakiaminn/BetterNotchOut/releases/latest"><b>Download</b></a> ·
  <a href="https://zakiaminn.github.io/BetterNotchOut/">Website</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img src="site/share.png" alt="The island open under a Mac's notch, playing a song" width="900">
</p>

Point at the notch and it opens: your music, calendar, clipboard history, files and timers. On a display without a notch, it's a floating pill.

<table>
  <tr>
    <td width="50%"><img src="site/pictures/calendar.webp" alt="The Calendar tab with a day of meetings and Join buttons"><p align="center"><sub>Your day, with a Join button on video calls</sub></p></td>
    <td width="50%"><img src="site/pictures/clipboard.webp" alt="The Clipboard tab listing copied text, a link and a color"><p align="center"><sub>What you copied, with a search</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="site/pictures/shelf.webp" alt="The Shelf tab holding two pictures, two documents and a zip file"><p align="center"><sub>Drop files here, drag them out later</sub></p></td>
    <td width="50%"><img src="site/pictures/timer.webp" alt="The Timer tab counting down from 25 minutes"><p align="center"><sub>Timer, stopwatch and Pomodoro</sub></p></td>
  </tr>
</table>

Window snapping, an app mixer, screenshots, a system monitor and [more tools](https://zakiaminn.github.io/BetterNotchOut/#tools) are in Settings. There's no account and no tracking, and nothing leaves your Mac unless you turn on something that needs it.

## Install

You need macOS 14 or later, on Apple silicon or Intel.

1. Download `BetterNotchOut.dmg` from the [latest release](https://github.com/zakiaminn/BetterNotchOut/releases/latest), drag the app into Applications and open it.
2. macOS says it can't check the app, because it isn't notarized by Apple. Press **Done**, not Move to Trash.
3. Open System Settings → Privacy & Security, scroll down, press **Open Anyway** and enter your password.

This is a beta. Many features have only been checked by automated tests or on one Mac, so if something breaks, please [report it](https://github.com/zakiaminn/BetterNotchOut/issues).

The [guide](docs/guide.md) has more: updating, messages from your own scripts, and which files of other programs the app changes.

## Build it yourself

With Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate && open BetterNotchOut.xcodeproj
```

[CONTRIBUTING.md](CONTRIBUTING.md) has signing, tests, the helper and translations.

## License

[GPL-3.0](LICENSE). Thanks to the projects in [CREDITS.md](CREDITS.md).

<a href="https://www.buymeacoffee.com/zakiaminn"><img src="site/coffee.svg" alt="Buy me a coffee" width="157" height="40"></a>
