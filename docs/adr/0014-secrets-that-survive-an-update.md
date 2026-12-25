# 0014. Secrets that survive an update

- Status: accepted
- Date: 2026-12-25
- Milestone: M13

## Context

The app keeps tokens, API keys and Face Unlock's item in the login keychain. macOS ties each item to the program that stored it. With a certificate from Apple that's the developer's team, which stays the same. This app has a certificate of its own without a team, and then macOS writes down the hash of the exact build (`cdhash:` in the item's "partition list"). The next version is another build. So after every update macOS asked for the keychain's password, once for each key, and Face Unlock, which must not ask anything on the lock screen, got nothing and had to be set up again.

A way out had to meet four conditions:

1. It works over at least two updates in a row.
2. Other programs of the same user get no easier access than before. The Mac's login password is in there, so this comes before comfort.
3. It costs nothing and needs no second signing certificate.
4. What 0.1.2 has stored isn't lost. macOS may ask one last time.

### What was tried

With small programs, the release certificate and keychain files made for that in `~/Library/Keychains`. A file anywhere else shows nothing, because macOS only writes partitions there.

| Idea | Result |
|---|---|
| Nothing (as it was) | The same build reads, the next one gets -25293 |
| Naming the next build in the partition list when storing | macOS ignores it, the next build gets -25293 |
| Changing the partition list later | macOS asks for the password, which is what this is meant to avoid |
| The newer "data protection" keychain | Needs an entitlement that only comes with an Apple developer account |
| A file, encrypted with a key from the Secure Enclave | Works over updates, but the chip opens it for any program of the user that has the file. Condition 2 |
| A keychain file of our own with a password of its own | The password would have to lie somewhere. Condition 2 |
| The old version hands the secrets to the new one | Only works if the app updates itself. Most people replace it by hand or with Homebrew |
| An Apple developer account | Costs money every year. Condition 3 |
| **A small program that never changes** | Reads over two updates, and every other program is turned away |

## Decision

**The keeper.** Inside the app is a very small program, `Contents/XPCServices/BetterNotchOut Keeper.xpc`, and only it stores and reads the secrets. Its finished file is in the repository (`Packages/Keeper/Signed`) and goes into every release byte for byte. So its hash stays the same, and for macOS it's the same program after every update. The app may change as much as it likes.

**It answers only the released app.** A program that hands out secrets is only as good as its check of who asks. For every single message macOS says which running program sent it, and the keeper wants all of this:

- the released app's identifier and the release certificate;
- the hardened runtime, and none of the three exceptions that would let other programs in (being debugged, loading anybody's libraries, listening to `DYLD_` variables);
- a file on the disk that is still the one that's running;
- a version number it understands.

Everybody else gets no answer at all.

**Old versions are locked out.** Anybody can still download an old release, and one day an old release may turn out to have a mistake that lets other programs use it. So the keeper packs every secret into a "parcel" together with the newest version of the app that has seen it. An older version doesn't get it any more. The version is inside, where other programs can't change it, and it's the one people see (`1.0.1`), because build numbers of trial builds can be higher than those of releases.

**The app only trusts this one keeper.** Anybody can put another program in its place in a copy of the app. The app therefore names the finished file by its hash. When it stores something, the secret isn't in the first message: the keeper asks for it, and only that question, which provably comes from the finished keeper, gets the secret as its answer.

**It has no certificate.** It's signed "ad hoc": its hash is all that matters to macOS and to the app. That way the same source and the same Xcode always give exactly the same file, and anybody can check that the finished one is made from the source next to it. It has the hardened runtime and no entitlements.

**It never asks the user anything**, because it can't know whether somebody is there. The app does that:

- **A secret from before the keeper** is read by the app itself. macOS asks for the keychain's password, once for each key, and the app hands the secret over. From then on nobody asks. If the user says no, nothing is changed and macOS asks the next time.
- **Face Unlock's item** is taken over right after Touch ID, when the user is there, and never on the lock screen.
- **A locked keychain**: the app asks macOS to unlock it, as before.
- **No answer from the keeper, or a Mac without a login keychain**: the app uses the keychain itself, as before. Nothing is lost, and macOS asks after the next update.
- **Something the user does meanwhile**: macOS's question can stay open for a while. A key that's typed or removed in that time counts, and the old one doesn't come back. If two features need the same old key, macOS asks once.

**It's only there when it's needed.** macOS starts it with the first question. That answer takes 30 to 90 milliseconds, the next ones 3 to 5. It ends twelve seconds after the last question. While it runs it takes about 4.5 MB of memory. Its file has 240 kB.

**Deleting needs no keeper.** Everybody may delete keychain items, so removing a key, resetting and uninstalling work as before, also if the keeper is broken.

**Builds from source do without.** They have another identifier, so the keeper wouldn't answer them, and they use the keychain themselves. The same goes for trial builds without the release certificate.

## Security pass

Checked by a second reader who hadn't written it, by the package's tests (`KeeperTests`, `KeeperMessageTests`), the app's (`SecretKeepingTests`, `FaceVaultTests`, `FaceUnlockTests`) and `Scripts/test-keeper.sh`. That script tries the finished file with real signatures, a keychain file of its own and made-up secrets. It needs the release certificate, so it isn't part of `Scripts/ci.sh`; run it when something about the keeper, the signature or the entitlements changes.

| Rule | How it's kept | Checked by |
|---|---|---|
| Three versions in a row read the same secret | The keeper is the same file in all of them | `test-keeper.sh`, `updatesKeepSecrets` |
| Only the released app gets an answer | macOS checks the certificate and identifier of every message's sender | `test-keeper.sh`: the same certificate with another name, the same name without the certificate |
| Nobody can ask through the app | The hardened runtime is needed, its exceptions are refused | `test-keeper.sh`: each exception, and without the runtime |
| Nobody can pretend to be the app | The sender is what macOS noted when the message was sent, not a process number | `test-keeper.sh`: a program that asks and then turns into the app |
| An old version gets nothing | The version is in the parcel; a changed `Info.plist` breaks the signature | `olderVersionsAreLockedOut`; `test-keeper.sh` |
| Another keeper learns nothing | The app names the file by its hash and only answers its question | `test-keeper.sh`: a keeper that takes everything |
| The keeper is still the same file | Compared with its record, its source, the app's code, the built app and the last release | `check-keeper.sh` in `ci.sh` and `release.sh` |
| Nobody can set a trap | If another program puts an open item where the keeper is about to write, macOS gives it to the one that wrote last, and to nobody else | `test-keeper.sh` |
| It runs on macOS 14 | The keeper doesn't use Swift's main actor, which ends a program without windows there | `check-keeper.sh` looks for it in the finished file; the mistake was reproduced with macOS 14's rule on macOS 26 |
| An old secret doesn't come back | What the user saves or removes while macOS asks is counted | `newerOnesStay`, `oneQuestionForTwo` |
| Nothing is lost on the way | An old item goes only when the new one is about to be written; if the keeper can't, the app stores it itself | `oldOnesMoveIn`, `withoutTheKeeper`, `takesOverOnce`; `test-keeper.sh` |
| Everything can be deleted | The sweeper deletes by service, whoever stored it | `test-keeper.sh`, which counts what's left |

What it changes for other programs, compared with before:

- **Reading**: as before, macOS doesn't let them without the user's password. The new way leads through the keeper, which turns them away.
- **Replacing and deleting**: as before, any program of the user can do that. The keeper doesn't take an item for its own that somebody else has written into.
- **A mistake in the app** that lets another program run code inside it gives that program the secrets, as before. Before, that was only true for the exact build that stored them; now it's true for every release that isn't older than the newest one used on this Mac.
- **The lock against old versions** is as strong as the keychain's file. A program that has kept a copy of the whole file from before can put it back, and then an old release reads what's in there. Before, it could do the same.
- **A mistake in the keeper** would be new. It's small for that reason (about 360 lines of code), uses no library of ours or others, and has nothing to do but this.

## The day it has to change

As long as nothing forces it, the answer is no: don't touch `Packages/Keeper/Sources` or `Service`. `Scripts/ci.sh` and `Scripts/release.sh` stop if the file, its source or its place in the app is another one. Comments count too, because the record is about the source.

It may have to change if somebody finds a mistake in it, if a new macOS doesn't run it, or if the certificate changes, whose hash is in there. Then this happens:

1. A new keeper is another program for macOS, so after that update macOS asks for the keychain's password again, once for each key, and Face Unlock once after Touch ID. That's what happened when the keeper came. **Nothing is lost**: the app can read what the old keeper packed (`LoginKeychain.unpacked`) and hands it to the new one.
2. Say so in the changelog before people see the question.
3. Change the source, run `Scripts/make-keeper.sh --ship`, put the two new hashes into `KeeperClient.files`, run `Scripts/test-keeper.sh`, and build the release with `BNO_NEW_KEEPER=yes`.
4. If the old keeper had a mistake that gives secrets away, tell people to make new keys. An old copy of the app still works for whoever has it, and it can read what's still lying in the old way.

The same happens by itself in three other cases: with an Apple developer certificate one day, when somebody moves the app from an Intel Mac to one with Apple silicon (each kind has its own hash), and when somebody lets it run with Rosetta. macOS asks once more, and nothing is lost. None of the three was tried.

## Consequences

- The update that brings the keeper asks one last time for each key. It says "BetterNotchOut wants to access key … in your keychain" and has a field for the password of the login keychain, which is usually the Mac's. "Allow" is enough; "Always Allow" does the same here.
- Going back to an older version means typing the keys in again and setting up Face Unlock again. That's the lock against old versions, not a mistake.
- The keeper can only be built again to compare with exactly the Xcode it was made with. With another one `check-keeper.sh` says so and compares the rest.
- Not tried: macOS 14 and 15, a Mac with Intel, and an app that was downloaded with a browser. If the keeper doesn't run somewhere, the app works as it did before.
- Most keys are read away from the main thread. Stocks and the Settings pages still read theirs on it, which can cost a few frames when the keeper has to start.
- If the keeper is killed in its first ten seconds, macOS waits until they're over before it starts another one, and the app gets its answer that much later. Nothing in the app kills it.
- `security` and Keychain Access show the items with the keeper as the program that may read them. In Keychain Access a password looks strange, because the version is in front of it.
- The keeper is copied into the app by a script. Xcode would sign it again, and then it would be another program.
