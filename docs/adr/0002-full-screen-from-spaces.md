# 0002. Full screen is found from the display's Space, not from window frames

- Status: accepted
- Date: 2026-12-11
- Milestone: M1

## Context

BEH-03 hides the island in full screen (always, or only while video plays). The island has to know, per display, whether a full-screen app is in front.

The obvious public signal is window geometry: `CGWindowListCopyWindowInfo` and "is there a window as big as the display". On a Mac with a notch that fails. A full-screen app's window stops below the camera housing (on a 14" MacBook Pro it's 1800 × 1130 at y 39, not 1800 × 1169), which is the same frame a zoomed window gets when the Dock is hidden. Matching the full display frame finds nothing; matching the area below the menu bar also catches ordinary zoomed windows. `NSApplication.presentationOptions` only describes our own app. `NSWorkspace` has no full-screen notification.

## Decision

1. **Ask the window server which Space each display shows.** `SpacesBridge` (SystemBridge) calls SkyLight's `SLSCopyManagedDisplaySpaces`. Each display entry carries its "Current Space"; type 4 is a full-screen Space. The entry is keyed by the display's UUID (`CGDisplayCreateUUIDFromDisplayID`), or "Main" when "Displays have separate Spaces" is off.
2. **Same rules as every private bridge.** It's an actor, so the call never runs on the main thread. It checks a kill switch (`SystemBridge.Spaces.disabled`), the macOS version and the symbols, and returns `nil` when unavailable instead of crashing. The parsing is a pure static function with tests.
3. **Windows only name the app.** Once a display is known to be full screen, `WindowListBridge` picks the frontmost normal window covering at least half of it as the owner. That's needed for "Hide while video plays" (does that app hold a display-sleep assertion?) and for the hidden-apps list.
4. **Fallback.** If the Spaces bridge is unavailable, full screen falls back to an exact display-frame match. That's right on displays without a notch and misses notched full screen, which is the M0 behavior.
5. **Checked on events, not timers.** The check runs on app activation, Space changes and display rebuilds (screen changes), so a closed island still costs nothing when idle.

## Consequences

- Full-screen hiding works on the notched built-in display. Verified on a 14" MacBook Pro running macOS 26.3.1 with a full-screen browser video: "full screen on 1 displays, 1 apps playing video" and the island hid.
- One more SkyLight dependency. If a macOS update changes the dictionary keys, parsing finds no full-screen Space and the fallback applies; the kill switch turns it off without a release.
- Split View runs in a full-screen Space too, so it should count as full screen; not checked on device yet.

## Alternatives considered

- **Window frames with a notch allowance** (match `screen.frame` minus the safe-area inset): also matches zoomed windows when the Dock is hidden, so the island would vanish in normal use.
- **The menu bar's visibility** (is the menu bar window on screen?): needs another private call, is unreliable when "Automatically hide and show the menu bar" is on, and doesn't say which app.
- **Accessibility (`AXFullScreen` on the focused window):** accurate but needs the Accessibility permission, which the island must not require for basic behavior, and costs an AX call per check.
