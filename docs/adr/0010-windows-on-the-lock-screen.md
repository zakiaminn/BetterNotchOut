# 0010. Windows on the lock screen

- Status: accepted
- Date: 2026-12-23
- Milestone: M12

## Context

The island, the widgets and the lyrics should be visible while the Mac is locked. An ordinary window isn't, whatever its level: the lock screen lives in a space of its own above all others, and macOS has no public way in. A screen saver plug-in can draw there but knows nothing about the app, and since macOS 14 it can't talk to it either.

SkyLight, the framework behind the window server's interface, can make another space, give it a level and put windows into it. That's undocumented.

## Decision

**One bridge.** `LockSpaceBridge` in `SystemBridge` makes one space above the lock screen, shows it and moves windows in and out by number. Nothing else in the app calls SkyLight for this. The functions are looked up at run time. If one is missing, or the kill switch is set, the bridge reports "unavailable on this macOS", Settings shows it, and everything else goes on working.

**Windows are raised only while they're needed.** The island moves into the space when the Mac locks or the screen saver starts, and only if a feature asks for it. It moves back on unlock. Widgets and lyrics have windows of their own, which exist only while the Mac is locked.

**Little can be touched.** The window server gives clicks to the topmost window, so everything on the lock screen lets clicks through, except the buttons for music. The lower part of the screen, where macOS shows the password field, stays free.

**Content is chosen for an audience.** Whoever walks past a locked Mac can read it. So every widget is off until the user picks it, events and reminders can be shown without their titles, and a popup or activity appears there only if it says it may (`showsWhenLocked`).

**Being locked isn't trusted to one message.** The lock and unlock announcements can be sent by any program. An unlock is believed only once the session's state agrees. A lock is believed at once, to be careful, and taken back within seconds if the state doesn't agree. The screen saver's announcements can't be checked; a false one can show or hide what's meant for the lock screen, and on a locked Mac it can start or end a scan of Face Unlock, which counts like any other. Whatever needs certainty asks for the session's state itself, as Face Unlock does before it looks and before it types.

## Consequences

- An update of macOS can break it. Then the lock screen looks as macOS made it, and unlocking works as always.
- Widgets have to be drawn by the app, so they're gone when it isn't running.
- The same space serves the pill, the widgets, the lyrics and Face Unlock's light, so there's one thing to fix.
