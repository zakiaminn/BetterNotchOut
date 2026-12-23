# 0009. Face Unlock: a convenience with a short leash

- Status: accepted
- Date: 2026-12-23
- Milestone: M12

## Context

Some people want their Mac to unlock when it sees them. macOS has no interface for that. An app can only do what a person would: look at the camera, then type the password into the lock screen. So it needs a copy of the password, and that makes this the most delicate feature in the app.

Three things can't be changed:

- **A Mac's camera sees no depth.** Apple's Face ID projects dots onto a face; a webcam gets a flat picture. A good photo or a video of the user can look the same as the user.
- **macOS gives no measure of who somebody is.** Vision finds faces and their landmarks, but doesn't compare people. The numbers that describe a face (a "face print") come from a request that Vision has and doesn't document.
- **The password has to be readable.** It can't be stored as a hash, because it has to be typed.

What the user could lose: the password of their Mac, which often opens everything else on it; a locked Mac that somebody else opens; and pictures of their face.

## Decision

**Off by default, and it says what it is.** The setup starts with the sentence "A convenience, not security" and the reasons, and doesn't go on before the user ticks that they understand. The same sentence stays in Settings.

**The password.** It's typed into an ordinary password field, checked once by macOS (OpenDirectory) and kept in the login keychain. It's read again at one moment only: when a scan has passed, the re-authorization window is open and the lock screen has the keyboard. Between the Keychain and the keyboard it lives in memory that's locked against swapping and overwritten right after the last key.

**The face.** Fifteen prints of 128 numbers each, from five poses. No picture is written anywhere; frames are looked at in memory and dropped. The prints are in the Keychain next to the password.

**The re-authorization window.** Touch ID opens it for 1, 3, 7 or 14 days, 3 by default; on a Mac without Touch ID macOS asks for the password instead. The window exists only in the app's memory. After a restart, a crash or an update it's closed. While it's closed the camera stays off and the Keychain isn't read.

**When it looks.** When the display of a locked Mac wakes up, and after a single key press on the lock screen. Not in the first three seconds after locking. It stops after seven seconds, after three scans that saw somebody else or a picture, and as soon as the user starts typing. For key presses the app reads how many keys were pressed, never which.

**What counts as the user.** Three quarters of all frames with open eyes have to match, five at least, so nobody passes by waiting for a lucky one. In the same unbroken track of the same face there has to be a sign of life:

- a blink: open, closed and open again within 0.8 seconds, with the head still; or
- a turning head whose nose moves against its eyes the way a real nose does. A flat picture that's turned keeps its nose in place.

If the face sits inside a clear rectangle, like the edge of a phone, the scan ends.

**Typing.** Before every single event the app asks the window server whether the session is locked, on the console, and whether secure input belongs to `/System/Library/CoreServices/loginwindow.app`. If not, it stops there, without Return. The password is typed once per lock. If the Mac doesn't unlock, the feature pauses until the user has checked a new password, also after a restart, so it can't lock an account by trying.

**No way in from outside.** Links, Shortcuts, the local API and the palette can't start a scan, open the window or type. The palette has one command, which shows macOS's Touch ID dialog.

**When macOS changes.** Prints are compared only if Vision computed them the same way. If an update changes that, or takes the request away, Settings says so and nothing is typed. There's no weaker way to fall back to.

## Security pass

Checked against the code, by a second reader who hadn't written it, and by tests (`FaceUnlockTests`, `FaceScanTests`, `LockScreenBridgeTests`). The tests use a made-up password, a Keychain in memory, generated frames and a keyboard that only takes notes.

| Rule | How it's kept | Checked by |
|---|---|---|
| Off by default, with a warning | The feature is off. The setup can't be passed without the tick. | `everyFeatureCleansUpAfterStop`, `setup` |
| Nothing is stored by halves | The password and the face are written together, after Touch ID. Closing the window earlier wipes both from memory. If one can't be written, both are removed. | `setup`, `setupCanBeLeft` |
| The password is only in the Keychain | Settings hold switches and the camera's name. The item doesn't sync with iCloud. | `settingsHoldNoSecrets`; reading the code |
| It's read only inside the window | The state is worked out again right before the read, and the read is right before typing. | `needsTouchID`, `typesOnlyIntoTheLockScreen` |
| It's typed only into the lock screen | Three conditions from the window server before every event, the owner of secure input among them. | `typesOnlyIntoTheLockScreen`, `stopsWhenUnlockedMeanwhile`, `LockScreenBridgeTests` |
| Once | One try per lock. A password that didn't work isn't typed again until it was checked. | `neverTriesAgain` |
| It doesn't stay in memory | Locked, overwritten memory; the copies we can reach are overwritten too. | `secretBytes` |
| Strangers don't get many tries | Three scans per lock that saw somebody else, twelve in all. | `strangersGetThreeScans`, `strangersFail` |
| A flat, still picture doesn't pass | Blink or turn, in the same track as the match. | `blinkPasses`, `closedEyesAreNoBlink`, `turnNeedsDepth`, `lifeDoesNotCarryOver`, `picturesFail` |
| Changing the face needs the owner | Touch ID comes before the camera, for a new scan as well. | `newFaceNeedsTheOwner` |
| Nobody else can start it | No link, Shortcut or API call leads to it. | `noCommandUnlocks`; reading the code |
| The camera goes off | At the end of a scan, on unlock, sleep, screen saver, stop and quit. The island shows every scan. | `cameraGoesOff` |
| Removing removes | Both Keychain items go. If the app's settings were deleted, Settings still finds the items and offers to remove them. | `setup`, `unusableFaceAndLeftovers` |
| Nothing secret in the log | It names the result of a scan and of typing, not how similar a face was or how long the password is. | Reading the code |

What it doesn't protect against:

- **A video of the user who blinks.** Shown large and close enough that no edge is in the picture, it passes. So may a mask, or a photo with holes for the eyes.
- **People who look very much alike.** Twins will pass. In trials with stock pictures, brothers and sisters reached 0.85 and the slider goes from 0.88 to 0.95. A close relative can be above that.
- **Somebody who holds the Mac up to the user's face.** Eyes have to be open, and nothing more is asked.
- **A program running as the same user.** It can't read the Keychain items without macOS asking, but it could record the screen or change the app's settings. It can't make the match looser than the slider's lowest step or the window longer than two weeks.
- **Copies that macOS makes.** The password field, OpenDirectory and keyboard events hold the password for a moment in memory that only macOS can clear.
- **The login keychain's own limits.** Its file is in Time Machine backups, encrypted with the user's password. A keychain that only opens with a finger on the sensor would be better, but needs an entitlement that comes with a developer certificate. So the window is kept by the app and not by the Secure Enclave.
- **The moment between the check and the key.** Another window would have to take over the keyboard of a locked screen within microseconds.

After a restart macOS wants the password itself, because the disk is still encrypted and no app is running. That isn't changed.

## Consequences

- Whoever needs real protection should leave this off and use Touch ID. The app says so.
- Face prints rest on an undocumented request. It sits behind `FacePrintBridge`, with an "unavailable on this macOS" state.
- An update of macOS can ask for a new scan of the face.
- A certificate with the right entitlement could one day move the window into the Secure Enclave without changing anything else.
