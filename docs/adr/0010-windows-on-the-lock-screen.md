# 0010. Windows on the lock screen

- Status: accepted
- Date: 2026-12-23
- Milestone: M12

## Context

The island, the widgets and the lyrics should be visible while the Mac is locked. An ordinary window isn't, whatever its level: the lock screen lives in a space of its own above all others, and macOS has no public way in. A screen saver plug-in can draw there but knows nothing about the app, and since macOS 14 it can't talk to it either.

SkyLight, the framework behind the window server's interface, can make another space, give it a level and put windows into it. That's undocumented.

## Decision

**One bridge.** `LockSpaceBridge` in `SystemBridge` makes one space above the lock screen, shows it and moves windows in and out by number. Nothing else in the app calls SkyLight for this. The functions are looked up at run time. If one is missing, or the kill switch is set, the bridge reports "unavailable on this macOS", Settings shows it, and everything else goes on working.

**Windows are raised only while they're needed.** The island moves into the space a moment after the Mac locks or the screen saver starts, and only if a feature asks for it. It moves back on unlock. Widgets and lyrics have windows of their own, which exist only while the Mac is locked.

**No window goes up while the desktop moves.** When the Mac locks, macOS shrinks the desktop to 90 % and lets go after about 0.6 seconds. A window that's taken out of the desktop's space in that time keeps the size and the place it had right then. Measured on a real lock on 2026-12-28 (macOS 26.3.1): right at 0.01 seconds, stuck at 96 % at 0.12, at 90 to 92 % from 0.23 to 0.51, right again from 0.64 on. Neither setting its frame again nor taking it down and up repairs it; only another window does. So `LockLift` takes every window up, one lift for each:

1. It waits until a second after the lock (`ScreenLock.settle`). A lock or a screen saver in the meantime starts the second again. Time in which the Mac sleeps doesn't count. If the Mac is unlocked before that, the window stays where it is.
2. If the desktop is still drawn too small then, as it can be on a busy Mac, it waits up to 1.5 seconds more.
3. It moves the window up and asks the window server where it's drawn. If that's more than two points off in two looks, it makes a new window with the same content, up to three times.
4. It looks once more a second later, and whenever the displays wake up, a display comes or goes, or the island gets another size.

Moving at once, before the desktop begins to shrink, was right in the measurements too. But the private things have to be put away first, and on a busy Mac that alone takes longer than the 0.1 seconds there are. The lock can also be announced late.

**What comes late comes in softly.** What's private is put away in the moment of the lock, as before, not when the window goes up. A window that had to wait is clear until it's up and in its place, and then fades in. A widget's window isn't on screen at all before that. When the Mac has been locked for longer than a second, windows go up at once, without a fade: Face Unlock scans after three seconds at the earliest, so its messages and its light don't wait.

**Little can be touched.** The window server gives clicks to the topmost window, so everything on the lock screen lets clicks through, except the buttons for music. The lower part of the screen, where macOS shows the password field, stays free.

**Content is chosen for an audience.** Whoever walks past a locked Mac can read it. So every widget is off until the user picks it, events and reminders can be shown without their titles, and a popup or activity appears there only if it says it may (`showsWhenLocked`).

**The password field ends the screen saver.** On macOS 26 a screen saver that locked the Mac counts as running until the Mac is unlocked: `com.apple.screensaver.didstop` comes only then, also when somebody pressed a key long before and the password field is there. An app that waits for it takes the lock screen for a screen saver. What macOS does announce is its password field, with `com.apple.screenLockUIIsShown` and `com.apple.screenLockUIIsHidden`. Seen in macOS's log on 26.3.1, over six days:

- With a screen saver, the field comes 0.1 to 0.3 seconds after a key press or a movement of the pointer, and also when a dark display wakes up. After ⌃⌘Q it's there about 0.2 seconds after the lock.
- If nobody types for 30 seconds, the field goes and the screen saver covers the screen again. The log shows no other announcement then.
- At an unlock the field goes first. In 72 unlocks the Mac was unlocked 0.03 to 0.38 seconds later.

So `ScreenLock` takes the screen saver for gone once the field is there, and for back when the field went and the Mac is still locked half a second later. Without that wait the cards would blink at every unlock. The field counts only while a screen saver runs on a locked Mac, so after ⌃⌘Q it changes nothing, and neither does it on a macOS that ends the screen saver earlier or says nothing about the field. No lock follows when the screen saver comes back, so no window waits for one. Whether the desktop moves then hasn't been measured; `LockLift` looks where each window is drawn in any case.

**Being locked isn't trusted to one message.** The lock and unlock announcements can be sent by any program. An unlock is believed only once the session's state agrees. A lock is believed at once, to be careful, and taken back within seconds if the state doesn't agree. The screen saver's announcements can't be checked, and those about the password field only as far as the session has to be locked; a false one can show or hide what's meant for the lock screen, and on a locked Mac it can start or end a scan of Face Unlock, which counts like any other. Whatever needs certainty asks for the session's state itself, as Face Unlock does before it looks and before it types.

## Consequences

- An update of macOS can break it. Then the lock screen looks as macOS made it, and unlocking works as always.
- Widgets have to be drawn by the app, so they're gone when it isn't running.
- The same space serves the pill, the widgets, the lyrics and Face Unlock's light, so there's one thing to fix.
- Whatever shows on the lock screen comes a second after the lock. The padlock shuts then, too; its sound comes at once.
- A window above the lock screen can be replaced by another one. Whoever keeps a window has to ask its owner for it each time.
