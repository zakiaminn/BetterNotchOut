# 0003. Now Playing is read through the system perl, with our own small adapter

- Status: accepted
- Date: 2026-12-11
- Milestone: M2

## Context

MUS-01…03 need what macOS calls Now Playing: title, artist, artwork, position and whether it's playing, for any app that reports it (Music, Spotify, browsers, podcast apps), plus play/pause/next/seek.

All of that lives in the private MediaRemote framework. Since macOS 15.4 MediaRemote answers only processes Apple entitled. Checked on macOS 26.3.1: an unentitled command-line tool calling `MRMediaRemoteGetNowPlayingInfo` gets `nil` while a browser video plays. A dynamic library loaded into `/usr/bin/perl` gets the full dictionary (title, artist, duration, elapsed time, playback rate, artwork data) and the playing app's process ID, because perl is a system binary MediaRemote still trusts.

The original plan was to vendor `mediaremote-adapter` (BSD-3-Clause), which works this way.

## Decision

1. **Same technique, our own code.** `MediaAdapter/MediaAdapter.m` (about 400 lines, each commented) builds `libBNOMediaAdapter.dylib`. The app copies it into `Contents/Frameworks` but never links or loads it. `NowPlayingBridge` (SystemBridge) starts `/usr/bin/perl -e '<three lines>' <path to the library>`. The script loads the library with DynaLoader and calls `bno_media_adapter_run`, which never returns.
2. **One small protocol.** The adapter writes one JSON object per line on stdout: `ready` once, then `state` after every change, or `error` before exiting. It reads commands on stdin, one per line (`toggle`, `next`, `seek 42.5`…). Closing stdin ends it, so it never outlives the app.
3. **Events, not polling.** The adapter sleeps in a run loop until MediaRemote posts a change, coalesces bursts into one message (50 ms), skips messages identical to the last, and sends artwork bytes only when the artwork changes. Position isn't streamed: the app works it out from `elapsed`, `timestamp` and `rate` while a view that shows it is on screen.
4. **Private-bridge rules.** The bridge has a kill switch (`SystemBridge.NowPlaying.disabled`), checks that perl and the library exist, and reports why it's unavailable instead of failing silently. Parsing and command encoding are pure functions with tests.

## Consequences

- Now Playing works on macOS 14 through 26 with one code path, and no third-party code is added. The idea is credited to `mediaremote-adapter` in CREDITS.md.
- The adapter is a second process: a few MB of memory and zero wakeups while nothing changes. It runs only while the Now Playing feature is on.
- If Apple removes perl from macOS or closes the gap, Now Playing goes dark. The bridge reports it, and the planned AppleScript fallback for Music and Spotify (MUS-01) covers the two most common players.
- Library validation: the app never loads the library, so the app's hardened runtime is unaffected. perl isn't hardened, so it loads our ad hoc–signed library. A notarized release would sign it with the same identity.

## Alternatives considered

- **Vendor `mediaremote-adapter`.** Works, but it's a larger general-purpose project (its own build, a Perl wrapper, test tooling) to follow for updates. The part we need is small enough to own and comment line by line like the rest of the code.
- **AppleScript only.** Covers Music and Spotify, but not browsers or podcast apps, needs an Automation prompt per app, and launches apps it talks to.
- **Accessibility scraping of Control Center's Now Playing.** Slow, needs Accessibility, and breaks with every redesign.
