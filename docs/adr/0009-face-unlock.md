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

**The password.** It's typed into an ordinary password field, checked once by macOS (OpenDirectory) and stored encrypted, in one item of the login keychain. The key is made by the Mac's Secure Enclave and can't leave it, so a copy of the keychain in a backup or on another Mac opens nothing, not even with the keychain's password. The item belongs to the keeper, a small program inside the app that is the same in every version, so an update can still read it (0014). The keeper gives it only to the released app, as it is: sealed. A Mac without a Secure Enclave can't use Face Unlock. The password is decrypted at two moments: when a scan has passed, the re-authorization window is open and the lock screen has the keyboard; and when a new face is stored, right after Touch ID. It lives in memory that's locked against swapping and overwritten after the last letter.

**The face.** Fifteen prints of 128 numbers each, from five poses, and which camera they were made with. No picture is written anywhere; frames are looked at in memory and dropped.

**Both belong together.** The face and the password are encrypted in one item, and the password only opens with exactly the face it was sealed with. Any program of the user can replace a keychain item, even one it can't read. If it does that here, the user's password is gone with the old item, and all that could be typed is whatever that program put there. For the same reason a new password is never stored with the face that's already there: it always comes with a new scan. What's stored is compared once more right before typing; if it changed in the middle of a scan, nothing is typed, also after a restart, until the password was checked and the face scanned again.

**The re-authorization window.** Touch ID opens it for 1, 3, 7 or 14 days, 3 by default; on a Mac without Touch ID macOS asks for the password instead. The window exists only in the app's memory. After a restart, a crash or an update it's closed. A shorter choice counts at once, a longer one after the next Touch ID. While it's closed the camera stays off and the Keychain isn't read.

**Saying that Touch ID is needed.** A closed window looks like a broken Face Unlock, so the island says it when the app starts and after the next unlock, with a "Confirm…" button that does what the one in Settings does. It counts as said once the card was on screen: a hidden island or a lock doesn't use it up. With "Face Unlock only" there's no island to say it, so only Settings does ([#105](https://github.com/zakiaminn/BetterNotchOut-dev/issues/105)). macOS's dialog opens only after a click on one of these buttons, never by itself: that would teach people to put a finger on the sensor without asking why. Nothing is said on a locked Mac, and a card that's up goes when the Mac is locked. Anybody in front of the lock screen would learn from it that Face Unlock is in use.

**Saying that something else is missing.** When the password has to be checked again, the face scanned again or everything set up again, the island says that after the unlock, on the same kind of card with the button from Settings ("New Password…", "Scan Again…", "Set Up…"). The same rules count: once for each reason and only when it was on screen, nothing on a locked Mac, and the card goes as soon as the reason does. The button opens the setup and nothing else, so the password, Touch ID and the camera still wait for the next click there.

**After the update that brought the keeper**, what an earlier version stored still belongs to that version, and macOS asks for the keychain's password before the app can read it. That happens right after Touch ID, also when only the face is scanned again, and never on the lock screen, where reading is always quiet. If the user says no, the window stays closed and nothing is lost. After a yes the item is the keeper's, and later updates don't ask.

**When it looks.** When the display of a locked Mac wakes up, when the password field comes up over the screen saver, and after a single key press on the lock screen. Not in the first three seconds after locking, and not while the screen saver covers the screen: then the camera is off until somebody presses a key or moves the pointer. If nobody types for half a minute, macOS goes back to the screen saver, and the camera waits again (0010 says how the app knows). A scan that still runs then ends half a second later. A scan takes seven seconds at most and ends as soon as the user starts typing. After three scans that saw somebody else, a picture or no sign of life it's over for this lock, and scans that were broken off count too if a face was compared in them. For key presses the app reads how many keys were pressed, never which.

**A key in the first three seconds** isn't lost. macOS shows the password field for it, and it looks as if a scan should follow, so the app remembers that one key was pressed and looks once when the three seconds are over. That gives nobody more than a key pressed at that moment: everything has to be in order then, with the same limits. The key is forgotten when somebody goes on typing, when the Mac is unlocked, when the display goes dark, when the screen saver comes back or still covers the screen at the end, and as soon as any scan starts. The lock alone, without a key, doesn't turn the camera on. Letting go of ⌃⌘Q counts in macOS's numbers like a press of Shift, and a Q that's held down repeats. So in those seconds Shift, Control, Option and Command alone ask for nothing, a key before or together with one of them doesn't count either, and the counting starts a fifth of a second after the lock. Whoever holds Control and Command until the three seconds are over starts a scan by letting go, as with a press of Shift.

**With which camera.** The one from the setup, or the Mac's own. Any other that's plugged in is ignored, and so are phones and cameras that say they're made of software, at the setup as well. If the setup used the Mac's own camera, only that one counts, and not another that claims its number.

**What counts as the user.** Three quarters of all frames with open eyes have to match, five at least, both since the scan began and in the last four seconds without losing the face. Faces too far away to be compared aren't counted. In the same unbroken track of the same face there has to be a sign of life:

- a blink: open, closed for at least two frames and open again within 0.8 seconds, with the head in the same place in all of them; or
- a turning head that's seen all the way, in small steps, and whose nose moves against its eyes the way a real nose does, in small steps too. A flat picture that's turned keeps its nose in place, and a few pictures shown one after another jump.

If a clear rectangle is seen around the face, like the edge of a phone, the scan ends. That catches carelessness and nothing more: a picture that fills the camera's view has no edge.

**Typing.** Before every single event the app asks whether the session is locked, on the console, whether `/System/Library/CoreServices/loginwindow.app` is in front, and whether secure input belongs to it. If not, it stops there, without Return. Which app is in front comes from the system each time (`GetFrontProcess`), because `NSWorkspace` only hears about a change when the main thread gets to it. Before Return it waits 40 milliseconds and asks again. The password is typed once per lock. Before the first key it's marked as unproven, and the mark only goes away if the Mac unlocks within a few seconds without another key press. While it's there nothing is typed, also after a restart, until the user has checked the password again.

**When the password field is gone.** On macOS 26.3 loginwindow gives secure input up again 50 to 120 milliseconds after about half of the locks, with or without this app running, and then nobody has it. Pressing Space doesn't change that; a click on the lock screen does. The rule above stays as it is, so the app brings the field back instead:

1. **One click by the app**, only after a scan has passed, and only if at that moment the Mac is locked, loginwindow is in front, nobody has secure input and nobody types. The place is an empty part of the lock screen on the main display, which is where loginwindow puts the password field: left of the middle, away from the clock, the password field, the menus and the notifications (right of it for languages read from the right). The window server is asked first which window a click there would reach, by the rules that count for a real one. If it isn't loginwindow's own, two more places are tried, and then there's no click. So banners, players, other apps' windows and this app's own cards never get it. While a mouse button is held down there's none either. The pointer goes back to where it was.
2. **A wait of up to a second.** The field has to be there for half a second without a break before the first key: loginwindow's log shows that it empties the field 15 milliseconds after it comes back and refreshes it after 440, and a password with a piece missing would count as wrong.
3. **Then the user.** The island asks for a click on the lock screen, and one within the time that's left is enough. A scan that passed counts for six seconds, plus the half second if the field is just back. After that nothing is typed without a new scan.

If the field was there all along, none of this happens and nothing takes longer. If another app has secure input or is in front, the app doesn't click and asks the user right away. A password that was cut short isn't tried a second time in the same lock, and the island asks for it by hand.

Other ways were looked at. Waiting alone doesn't help, since the field stays gone for as long as the lock lasts. Typing without secure input would let other apps read the password. Asking loginwindow to come to the front has no effect that's known, because it's there already; its own log shows that a click does more than that.

**What the island says.** "Unlocking…" while the Mac is still locked. The green face appears only once it's unlocked and the password was what did it. Otherwise it says "Still locked" and asks for the password.

**No way in from outside.** Links, Shortcuts, the local API and the palette can't start a scan, open the window or type. The palette has one command, which shows macOS's Touch ID dialog. Another program can wake the display, or send a false message about the screen saver or the password field, and a scan follows as it would for a person, with the same limits; but only if the window server says that the Mac is locked.

**When macOS changes.** Prints are compared only if Vision computed them the same way. If an update changes that, Settings asks for a new scan; if it takes the request away, Settings says that it isn't possible. Nothing is typed then. There's no weaker way to fall back to.

## Security pass

Checked against the code, by a second reader who hadn't written it, and by tests (`FaceUnlockTests`, `FaceScanTests`, `LockScreenBridgeTests`, `LockTests`). The tests use a made-up password, a vault in memory, generated frames and a keyboard that only takes notes. The Keychain code was tried by hand with a made-up password in a keychain file made for that.

| Rule | How it's kept | Checked by |
|---|---|---|
| Off by default, with a warning | The feature is off. The setup can't be passed without the tick. | `everyFeatureCleansUpAfterStop`, `setup` |
| Nothing is stored by halves | The password and the face are one item, written after Touch ID. Closing the window earlier wipes both from memory. If it can't be written, nothing is left. | `setup`, `setupCanBeLeft` |
| The password is only in the Keychain | Settings hold switches and the camera's name. The item doesn't sync with iCloud, and it's encrypted for this Mac's Secure Enclave. | `settingsHoldNoSecrets`, `sealedTogether`; trying it |
| Only this app gets it from the Keychain | macOS gives it to the keeper alone, and the keeper answers the released app and nobody else. A version older than the newest one that has used it gets nothing. What comes out is still sealed. | `olderVersionsAreLockedOut`, `readsThroughTheKeeper`, `nothingToRead`; `Scripts/test-keeper.sh`, with the table in 0014 |
| macOS asks only when the user is there | Reading never asks. Taking over an old item may, and only right after Touch ID on an unlocked Mac. | `takesOverOnce`, `takingOver` |
| Nobody can put their own face next to it | One item, and the password opens only with its own face. A new password is stored only with a face scanned in the same setup. A face with fewer prints than a setup makes is refused. | `sealedTogether`, `swappedFaceTypesNothing`, `newPasswordNeedsANewScan`; trying it |
| Touch ID, the camera and the password are asked for only when the user wants it | The buttons on the island, in Settings and in the setup ask for Touch ID, and the palette's command. The card's other buttons only open the setup. Starting the app and unlocking the Mac only show the card. | `asksForTouchIDAtTheStart`, `asksOnceForEachStart`, `saysWhatsMissingAfterTheUnlock`, `buttonsOpenTheSetup`, `cardButtonsWork` |
| The lock screen doesn't tell what's missing | The card isn't made for the lock screen. It comes only on an unlocked Mac, at the start of the app only with the display on, and goes when the Mac is locked. While the padlock keeps the island up there after an unlock, the card waits. | `asksNobodyOnALockedMac`, `messageGoesWhenItsDone`, `saysWhatsMissingAfterTheUnlock`, `missingThingsCountOnceSeen`, `startsInTheDark` |
| It's read only inside the window | The state is worked out again right before the read, and once more between reading and typing. | `needsTouchID`, `typesOnlyIntoTheLockScreen`, `looksAgainAfterReading` |
| It's typed only into the lock screen | Four conditions before every event, the app in front and the owner of secure input among them. Turning the feature off, or the display, ends typing too. | `typesOnlyIntoTheLockScreen`, `stopsWhenUnlockedMeanwhile`, `fieldGoesWhileTyping`, `permitEndsTyping`, `reasons`, `LockScreenBridgeTests` |
| It clicks only the empty lock screen | Once for a scan that passed, and only if nobody has secure input. The window server says whose window would be hit, right before the click. | `clicksWhenTheFieldIsGone`, `neverClicksIntoOtherApps`, `asksWhenItCantClick`, `choosesPlacesForTheClick`, `sendsNoUnwantedClick`; the click itself only by reading the code |
| A scan that passed doesn't count for long | Six seconds while the field is missing. Unlocking, typing, a dark display or turning the feature off ends it at once. | `gaveUpWithoutTheField`, `handClickIsEnough`, `waitingEndsEarly`, `endsInTheMiddle` |
| The island doesn't claim what isn't true | Success is shown after the unlock, and gone when the Mac is locked again. | `unlocksForTheUser`, `neverTriesAgain`, `clicksWhenTheFieldIsGone`, `messagesGoAway` |
| Once | One try per lock, and none while the password is unproven. | `neverTriesAgain`, `quickHandsProveNothing` |
| It doesn't stay in memory | Locked, overwritten memory. The setup forgets it after five minutes. | `secretBytes`, `setupRunsOutOfTime` |
| Strangers don't get many tries | Three scans per lock in which a face was compared, twelve in all. The screen saver coming and going gives no more, and neither does an early key. | `strangersGetThreeScans`, `brokenOffScansCount`, `forgedFieldsGetNothingMore`, `earlyKeyIsNoExtraTry`, `strangersFail`, `wholeScanCounts` |
| Locking means locked | No scan in the first three seconds, whatever wakes the lock screen. Without a key press none follows from the lock alone, also when ⌃⌘Q is let go only seconds later, as long as that's before the three are over. | `quietAfterLocking`, `lockAloneLooksNever` |
| An early key gets one scan and nothing more | It's checked when the three seconds are over, by the same rules as any other key, and forgotten when something comes in between. | `earlyKeyLooksOnce`, `earlyKeysLookOnce`, `keyAfterTheShortcutCounts`, `earlyKeyEndsTheSaver`, `earlyKeyWaitsForNoSaver`, `earlyKeyEndsWithTheUnlock`, `earlyKeyEndsWithTheDisplay`, `earlyKeyPassesNoGuard`, `earlyKeyUnlocksForTheUser`, `keyPressIsKept`, `keptKeyIsForgotten` |
| Whoever types by hand is left alone | More than one key ends a scan, and typing before it keeps it from starting, also after an early key. | `typingWins`, `keyPresses`, `earlyKeyThenTyping`, `typingEndsTheLookAfterAnEarlyKey` |
| A flat, still picture doesn't pass, nor do two or three that take turns | Blink or turn, in the same track as the match, in small steps. | `blinkPasses`, `blinkNeedsMoreThanOneFrame`, `closedEyesAreNoBlink`, `turnNeedsDepth`, `twoPhotosAreNoTurn`, `severalPhotosAreNoTurn`, `lifeDoesNotCarryOver`, `picturesFail` |
| Not every camera is believed | The one from the setup or the Mac's own, wired, by its number and kind. | `cameras`, `unlocksForTheUser` |
| Changing the face needs the owner | Touch ID comes before the camera when only the face is new, and counts for 90 seconds. With a password, the password comes first and Touch ID last, before anything is stored. | `newFaceNeedsTheOwner`, `setupRunsOutOfTime` |
| No link or message unlocks | No link, Shortcut or API call leads to it. A false message about the lock or the password field starts nothing on a Mac that isn't locked. | `noCommandUnlocks`, `forgedLockStartsNothing`, `forgedFieldsGetNothingMore`, `falseFieldsDontCount`; reading the code |
| The camera goes off | At the end of a scan, on unlock, sleep, screen saver, stop and quit. Behind the screen saver it stays off until somebody wakes the lock screen. The island shows a scan, where it can be shown on the lock screen; the camera's own light is on in any case. | `cameraGoesOff`, `looksAfterTheScreenSaver`, `screenSaverComesBack` |
| Removing removes | The item goes, also while Face Unlock is off or a permission is missing. If the app's settings were deleted, Settings still finds the item. | `setup`, `removesWhileOff`, `unusableFaceAndLeftovers` |
| Nothing secret in the log | It names the result of a scan, the click, the result of typing and why it stopped, and how much time passed; not how similar a face was, how long the password is, or which other app was in the way. | Reading the code |

What it doesn't protect against:

- **A video of the user.** Shown large and close enough that no edge is in the picture, it passes, and so do still pictures that somebody edits into a blink, or enough of them to show a turn in small steps. So may a mask, or a photo with holes for the eyes.
- **People who look very much alike.** Twins will pass. In trials with stock pictures, brothers and sisters reached 0.85 and the slider goes from 0.88 to 0.95. A close relative can be above that. How often strangers match hasn't been measured with many people.
- **Somebody who holds the Mac up to the user's face.** Eyes have to be open, and nothing more is asked.
- **A camera that lies.** Cameras say themselves how they're attached and which number they have. If the setup was made with a USB camera, another device, or a camera made of software, can claim to be that one. macOS asks the user before a program may add a camera. The Mac's own is told apart by the kind that macOS gives it; whether a program could take that on too wasn't tried. The setup shows the camera's name and its picture.
- **A program running as the same user.** macOS doesn't let it read the item, but it could replace or delete it, change the app's settings, record the screen, or replace the app itself. It can't make the match looser than the slider's lowest step or the window longer than two weeks. It can take back the mark that the password is unproven, and then a wrong password is typed once per lock. It can also put its own face and its own password there. That face then passes, but the password it opens isn't the user's.
- **A finger on the sensor right after a wrong password.** It looks as if the password had worked, so the same password is typed at the next lock too, and again whenever that happens. An Apple Watch that unlocks the Mac in those few seconds probably looks the same.
- **Copies that macOS makes.** The password field, OpenDirectory and keyboard events hold the password for a moment in memory that only macOS can clear.
- **The login keychain's own limits.** Whether a program may read the item is decided by its signature: macOS knows the keeper by the hash of its file, and the keeper knows the app by its certificate. Whoever has the release certificate could make an app that gets the item. The newer keychain that only opens with a finger on the sensor needs an entitlement that comes with a developer certificate. So the window is kept by the app and not by the Secure Enclave.
- **The moment between the check and the key.** Events arrive a little after they're sent, and one carries up to twenty letters. If the Mac is unlocked in that moment by other means, up to one such piece could land in whatever is in front. Return isn't sent then. The same goes for the click: a window that opens in the few milliseconds after the window server was asked could get it.

After a restart macOS wants the password itself: no app is running yet, and with FileVault the disk is still encrypted. That isn't changed.

## Consequences

- Whoever needs real protection should leave this off and use Touch ID. The app says so.
- Face prints rest on an undocumented request. It sits behind `FacePrintBridge`, with an "unavailable on this macOS" state.
- An update of macOS can ask for a new scan of the face.
- Moving to another Mac, or restoring a backup on one, means setting it up again.
- Another USB camera means scanning the face again with it.
- A certificate with the right entitlement could one day move the window into the Secure Enclave without changing anything else.
