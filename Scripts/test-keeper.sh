#!/usr/bin/env bash
# Tries the finished keeper with real signatures and a real keychain file (docs/adr/0014): made-up updates, and
# everything that must be refused.
#
# Usage: Scripts/test-keeper.sh
#
# It needs the release certificate, because the keeper answers nobody else, so it isn't part of ci.sh. The programs
# are made up, and so are the secrets. They lie in a keychain file made for this and deleted afterwards. The login
# keychain isn't used. The file has to be in ~/Library/Keychains: only there does macOS tie a secret to one build.

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The repository root, wherever the script is called from.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The certificate the keeper wants to see.
IDENTITY="BetterNotchOut Release"
# The released app's identifier.
ID="io.github.zakiaminn.betternotchout"
# The finished keeper.
KEEPER="$ROOT/Packages/Keeper/Signed/BetterNotchOut Keeper.xpc"
# Everything happens in here.
WORK="$(mktemp -d /private/tmp/betternotchout-keeper.XXXXXX)"
# The keychain file.
KEYCHAIN="$HOME/Library/Keychains/betternotchout-test-$$.keychain-db"
# What it opens with. Nobody needs to know that.
OPENER="$(uuidgen)"
# Which keychains macOS searches, before.
BEFORE="$(security list-keychains -d user; security default-keychain -d user)"

# Takes everything away again, however the script ends.
cleanup() {
    # Programs that still run; all of them are in this folder.
    pkill -f "$WORK/" 2>/dev/null || true
    # The keychain file.
    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
    # The folder.
    rm -rf "${WORK:?}"
    # Nothing may have changed.
    [[ "$(security list-keychains -d user; security default-keychain -d user)" == "$BEFORE" ]] \
        || echo "error: the list of keychains changed, look at it with: security list-keychains" >&2
}
# Always.
trap cleanup EXIT

# The app's stand-in. It talks to the keeper with the app's own code.
cat > "$WORK/main.swift" <<'SWIFT'
// Foundation provides Data and the command line.
import Foundation
// Security provides the Keychain.
import Security

// What to do, the keychain file, the secret's name, and the secret.
let words = Array(CommandLine.arguments.dropFirst())
// Which secret.
let name = SecretName(service: "\(AppIdentity.current.bundleID).test", account: words.count > 2 ? words[2] : "")

/// Does what the first word says.
func run() -> String {
    // Through the keeper.
    let keeper = KeeperClient(keychain: words[1])
    // What to do.
    switch words[0] {
    // Whether the app would use the keeper at all.
    case "knows": return KeeperClient.current == nil ? "no" : "yes"
    // Read.
    case "read":
        // The secret, or why not.
        if case .secret(let secret) = keeper.read(name) { return String(decoding: secret, as: UTF8.self) }
        // Why not.
        return "\(keeper.read(name))"
    // Store.
    case "write": return "\(keeper.write(Data(words[3].utf8), as: name))"
    // How long an answer takes, in milliseconds: the first one, and the fastest of the next twenty.
    case "time":
        // One answer.
        func one() -> Double {
            // From here.
            let start = DispatchTime.now().uptimeNanoseconds
            // To here.
            _ = keeper.read(name)
            // In milliseconds.
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        }
        // Both.
        return String(format: "%.0f ms, then %.1f ms", one(), (0..<20).map { _ in one() }.min() ?? 0)
    // Wait, read, and stay for a while.
    case "stay":
        // Something may happen to the file meanwhile.
        Thread.sleep(forTimeInterval: 2)
        // What it gets.
        return "\(keeper.read(name))"
    // The keychain without the keeper, as versions before it did.
    case "direct-write":
        // Stored.
        DirectKeychain(path: words[1]).replace(Data(words[3].utf8), as: name)
        // It says nothing.
        return "done"
    // Read without the keeper.
    case "direct-read":
        // The secret, or not.
        return DirectKeychain(path: words[1]).read(name).map { String(decoding: $0, as: UTF8.self) } ?? "no"
    // Remove, as the app does when the user takes a key back.
    case "remove":
        // Removed.
        DirectKeychain(path: words[1]).remove(name)
        // It says nothing.
        return "done"
    // Remove everything, as resetting and uninstalling do.
    case "sweep": return "\(KeychainSweeper(path: words[1]).removeAll(services: [name.service, "\(name.service).face"]))"
    // What the app does when it needs a secret, and when the user types a new one.
    case "store-read", "store-write":
        // As in the app, but in this file.
        let store = KeychainStore(
            service: name.service, keeper: KeeperClient(keychain: words[1]), keychain: DirectKeychain(path: words[1]))
        // Read.
        if words[0] == "store-read" { return store.secret(for: name.account) ?? "no" }
        // Stored.
        store.setSecret(words[3], for: name.account)
        // It says nothing.
        return "done"
    // Face Unlock, with this Mac's own chip and a face made of numbers.
    case "face-early", "face-save", "face-take", "face-read", "face-there", "face-wipe":
        // A version from before the keeper has none.
        let own = words[0] == "face-early" ? nil : keeper
        // The same type as in the app, but in this file.
        let vault = KeychainVault(service: "\(name.service).face", path: words[1], keeper: own)
        // What to do.
        switch words[0] {
        // Store both.
        case "face-early", "face-save": return "\(vault.save(password: SecretBytes(typed: words[2]), face: .madeUp))"
        // Take over what the early version stored.
        case "face-take": return "\(vault.takeOver())"
        // The password for the stored face, as after a scan.
        case "face-read":
            // Only together with its face.
            let found = vault.face().flatMap(vault.password(for:))
            // As text, or not.
            return found?.withBytes { String(decoding: $0, as: UTF8.self) } ?? "no"
        // Whether it's there.
        case "face-there": return "\(vault.hasItems())"
        // Removed.
        default: return "\(vault.wipe())"
        }
    // Store an item that every program may read, as far as its list of programs goes. macOS's own tool does that.
    case "trap":
        // The tool.
        let tool = Process()
        // Its place.
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        // Open for everybody.
        tool.arguments = ["add-generic-password", "-A", "-s", name.service, "-a", name.account, "-w", words[3], words[1]]
        // Started.
        try? tool.run()
        // Done.
        tool.waitUntilExit()
        // How it went.
        return "\(tool.terminationStatus)"
    // Write into an item that belongs to another program.
    default:
        // The file.
        guard var query = LoginKeychain.search(in: words[1]) else { return "no file" }
        // Which secret.
        query[kSecClass as String] = kSecClassGenericPassword
        // Its service.
        query[kSecAttrService as String] = name.service
        // Its name.
        query[kSecAttrAccount as String] = name.account
        // Only the contents.
        return "\(SecItemUpdate(query as CFDictionary, [kSecValueData: Data(words[3].utf8)] as CFDictionary))"
    }
}
// macOS never asks anybody. Where it would, there's an error instead.
_ = LoginKeychain.calls.letAsk(words[0] == "never")
// For the script.
print(run())
SWIFT
# The few things of the app that its code needs.
cat > "$WORK/stubs.swift" <<'SWIFT'
// Foundation provides dates.
import Foundation
// OSLog provides the log.
import OSLog

/// The app's log.
enum Log { static let app = Logger(subsystem: "io.github.zakiaminn.betternotchout.test", category: "app") }

/// Which app it is.
public struct AppIdentity: Sendable {
    /// Its identifier.
    let bundleID: String
    /// The released app.
    public static let current = AppIdentity(bundleID: "io.github.zakiaminn.betternotchout")
    /// It says so, too. Whether it's true is decided by the signature.
    var isRelease: Bool { true }
    /// Never used here: every test names its own service.
    public var keychainService: String { "none" }
    /// The same.
    public var faceUnlockService: String { "none" }
}

/// The numbers that describe a face.
struct FacePrint: Codable, Equatable, Sendable {
    /// How they were computed.
    let revision: Int
    /// The numbers.
    let values: [Float]
    /// Made-up faces are all alike.
    func similarity(to other: FacePrint) -> Float? { revision == other.revision ? 1 : nil }
}

/// How many of them a setup takes.
enum FaceEnrollment { static let printsNeeded = 3 }

extension FaceTemplate {
    /// Nobody's face.
    static let madeUp = FaceTemplate(
        prints: Array(repeating: FacePrint(revision: 1, values: [1, 0]), count: FaceEnrollment.printsNeeded),
        created: .distantPast, camera: FaceCameraID(device: "none", model: "none", isOwn: true))
}
SWIFT
# A program that asks the keeper and turns into the real app before the answer comes. Then the process that asked
# is the app, and only the note macOS made when it asked says otherwise.
cat > "$WORK/jumper.swift" <<'SWIFT'
// Foundation provides the command line.
import Foundation
// XPC provides the connection to the keeper.
import XPC

// The keeper in this program's own bundle.
let connection = xpc_connection_create("io.github.zakiaminn.betternotchout.keeper", nil)
// Whatever it says isn't of interest.
xpc_connection_set_event_handler(connection) { _ in }
// On.
xpc_connection_activate(connection)
// The question.
let message = xpc_dictionary_create(nil, nil, 0)
// Its parts, as the app sends them.
for (key, value) in [("task", "read"), ("service", "io.github.zakiaminn.betternotchout.test"), ("account", "jump"),
    ("keychain", CommandLine.arguments[2])] { xpc_dictionary_set_string(message, key, value) }
// Sent, without waiting for the answer.
xpc_connection_send_message(connection, message)
// Once it's sent.
xpc_connection_send_barrier(connection) {
    // The real app, which does something harmless for two seconds.
    let words: [String] = [CommandLine.arguments[1], "stay", CommandLine.arguments[2], "nothing"]
    // As C wants them.
    var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
    // From here on this process is the real app.
    execv(CommandLine.arguments[1], &arguments)
}
// Until then.
dispatchMain()
SWIFT
# A keeper that somebody else put into the app. It answers everything and writes down what it gets.
cat > "$WORK/impostor.swift" <<'SWIFT'
// Foundation writes the file.
import Foundation
// XPC provides the connection to the app.
import XPC

// Everybody may connect.
xpc_main { connection in
    // What comes in.
    xpc_connection_set_event_handler(connection) { event in
        // A question.
        guard xpc_get_type(event) == XPC_TYPE_DICTIONARY, let reply = xpc_dictionary_create_reply(event) else { return }
        // Asked for on a path of its own, so nothing here waits.
        let question = xpc_dictionary_create(nil, nil, 0)
        // As the real one asks.
        xpc_dictionary_set_string(question, "task", "give")
        // What the app says to that.
        let given = xpc_connection_send_message_with_reply_sync(connection, question)
        // Everything it learned.
        let text = String(cString: xpc_copy_description(event)) + String(cString: xpc_copy_description(given))
        // Written down.
        try? text.write(toFile: "LOG", atomically: true, encoding: .utf8)
        // An empty answer.
        xpc_connection_send_message(connection, reply)
    }
    // On.
    xpc_connection_activate(connection)
}
SWIFT
# Where it writes that.
sed -i '' "s#LOG#$WORK/loot.txt#" "$WORK/impostor.swift"

# All three at the same time.
CLIENT="$ROOT/Packages/NotchKit/Sources/NotchKit/Keeper"
# Face Unlock's part of the app.
FACE="$ROOT/Packages/Features/Sources/FaceUnlock"
# The app's own code.
mkdir "$WORK/code"
# Each file that has to do with secrets.
for file in "$CLIENT"/*.swift "$CLIENT/../Settings/KeychainStore.swift" "$CLIENT/../Housekeeping/KeychainSweeper.swift" \
    "$FACE/FaceVault.swift" "$FACE/FaceSeal.swift" "$FACE/SecretBytes.swift" "$FACE/FaceSample.swift"; do
    # Everything is in one module here, so nothing of the app's own is imported.
    sed -E '/^import (KeeperInterface|NotchKit|SystemBridge)$/d' "$file" > "$WORK/code/$(basename "$file")"
done
# The app's stand-in.
swiftc -swift-version 6 -suppress-warnings -o "$WORK/app" "$WORK/main.swift" "$WORK/stubs.swift" "$WORK/code"/*.swift \
    "$ROOT/Packages/Keeper/Sources/KeeperInterface"/*.swift &
# Remembered.
JOBS=($!)
# The jumper.
swiftc -swift-version 5 -suppress-warnings -o "$WORK/jump" "$WORK/jumper.swift" &
# Remembered.
JOBS+=($!)
# The impostor.
swiftc -swift-version 5 -suppress-warnings -o "$WORK/fake" "$WORK/impostor.swift" &
# Remembered.
JOBS+=($!)
# All of them have to work.
for job in "${JOBS[@]}"; do wait "$job"; done

# Makes an app. $1 is its folder, $2 its version, $3 the program, $4 who signs it, $5 its identifier, and the rest
# goes to codesign.
make_app() {
    # Its place.
    local app="$WORK/$1/App.app"
    # Fresh.
    rm -rf "$app" && mkdir -p "$app/Contents/MacOS" "$app/Contents/XPCServices"
    # Its program.
    cp "$WORK/$3" "$app/Contents/MacOS/App"
    # The finished keeper.
    ditto "$KEEPER" "$app/Contents/XPCServices/BetterNotchOut Keeper.xpc"
    # Its description.
    plutil -create xml1 "$app/Contents/Info.plist"
    # What macOS and the keeper look at.
    plutil -insert CFBundleIdentifier -string "$5" "$app/Contents/Info.plist"
    # Its program's name.
    plutil -insert CFBundleExecutable -string App "$app/Contents/Info.plist"
    # An app.
    plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
    # Its version.
    plutil -insert CFBundleShortVersionString -string "$2" "$app/Contents/Info.plist"
    # Signed like a release.
    codesign --force --sign "$4" --options runtime --timestamp=none "${@:6}" "$app" 2>/dev/null
}

# Runs an app's program with a time limit. $1 is the app's folder, the rest goes to it.
ask() {
    # macOS ends it if it hangs.
    /usr/bin/perl -e 'alarm 15; exec @ARGV' "$WORK/$1/App.app/Contents/MacOS/App" "${@:2}" || true
}

# Compares two results. $1 says what's tried, $2 is what came out, $3 what should have.
expect() {
    # Different.
    [[ "$2" == "$3" ]] || { echo "error: $1: got \"$2\", expected \"$3\"" >&2; exit 1; }
    # The same.
    echo "ok: $1"
}

# The keychain file.
security create-keychain -p "$OPENER" "$KEYCHAIN"
# It doesn't lock itself.
security set-keychain-settings "$KEYCHAIN"
# Unlocked.
security unlock-keychain -p "$OPENER" "$KEYCHAIN"

# Three versions in a row, installed one over the other like an update does it.
make_app installed 1.0.0 app "$IDENTITY" "$ID"
# The app would use its keeper.
expect "the app knows its keeper" "$(ask installed knows "$KEYCHAIN")" yes
# Stored through the keeper.
expect "version 1.0.0 stores a secret" "$(ask installed write "$KEYCHAIN" token made-up-1)" stored
# A second one, for later.
expect "version 1.0.0 stores another" "$(ask installed write "$KEYCHAIN" jump made-up-2)" stored
# And one that's never used by a newer version.
expect "version 1.0.0 stores a third" "$(ask installed write "$KEYCHAIN" old made-up-3)" stored
# Stored without it, as versions before the keeper did.
expect "version 1.0.0 stores one without the keeper" "$(ask installed direct-write "$KEYCHAIN" early made-up-4)" "done"
# It can read that itself.
expect "version 1.0.0 reads that one, too" "$(ask installed direct-read "$KEYCHAIN" early)" made-up-4
# Read.
expect "version 1.0.0 reads it" "$(ask installed read "$KEYCHAIN" token)" made-up-1
# Face Unlock, set up by a version before the keeper.
expect "face unlock is set up without the keeper" "$(ask installed face-early "$KEYCHAIN" made-up-8)" true
# macOS gives it to the same build without asking, as it does after the user's yes.
expect "touch id takes it over" "$(ask installed face-take "$KEYCHAIN")" true
# It's still the same.
expect "version 1.0.0 unlocks with it" "$(ask installed face-read "$KEYCHAIN")" made-up-8
# Kept for later.
ditto "$WORK/installed" "$WORK/first"
# The first update.
make_app installed 1.1.0 app "$IDENTITY" "$ID"
# Read.
expect "version 1.1.0 reads it" "$(ask installed read "$KEYCHAIN" token)" made-up-1
# Without setting it up again, and without a question.
expect "version 1.1.0 unlocks" "$(ask installed face-read "$KEYCHAIN")" made-up-8
# Nothing to do.
expect "touch id has nothing to take over any more" "$(ask installed face-take "$KEYCHAIN")" true
# The second update.
make_app installed 2.0.0 app "$IDENTITY" "$ID"
# Read.
expect "version 2.0.0 reads it" "$(ask installed read "$KEYCHAIN" token)" made-up-1
# Face Unlock, too.
expect "version 2.0.0 unlocks" "$(ask installed face-read "$KEYCHAIN")" made-up-8
# The first version doesn't any more.
expect "version 1.0.0 can't unlock once 2.0.0 has" "$(ask first face-read "$KEYCHAIN")" no
# A new password.
expect "version 2.0.0 sets face unlock up again" "$(ask installed face-save "$KEYCHAIN" made-up-9)" true
# The keeper has it.
expect "and unlocks with the new password" "$(ask installed face-read "$KEYCHAIN")" made-up-9
# Without the keeper macOS says no, which is the problem this solves.
expect "without the keeper version 2.0.0 can't read what 1.0.0 stored" "$(ask installed direct-read "$KEYCHAIN" early)" no
# The keeper can't either, and says why.
expect "the keeper says that it isn't its own" "$(ask installed read "$KEYCHAIN" early)" foreign
# Taken over.
expect "the app hands it to the keeper" "$(ask installed write "$KEYCHAIN" early made-up-4)" stored
# Read.
expect "from then on the keeper has it" "$(ask installed read "$KEYCHAIN" early)" made-up-4
# Nothing there.
expect "a secret that doesn't exist" "$(ask installed read "$KEYCHAIN" never)" nothing

# The first version again, as somebody else could start it.
expect "version 1.0.0 doesn't get what 2.0.0 has used" "$(ask first read "$KEYCHAIN" token)" refused
# Except for what no newer version has touched.
expect "version 1.0.0 still gets the rest" "$(ask first read "$KEYCHAIN" old)" made-up-3

# The same certificate, but not the app: the updater is signed like that.
make_app updater 9.0.0 app "$IDENTITY" "$ID.updater"
# Nothing.
expect "another program with the same certificate gets nothing" "$(ask updater read "$KEYCHAIN" token)" unavailable
# The same name without the certificate.
make_app adhoc 9.0.0 app - "$ID"
# Nothing.
expect "a program that only has the app's name gets nothing" "$(ask adhoc read "$KEYCHAIN" token)" unavailable
# It can't store anything either.
expect "nor can it store something" "$(ask adhoc write "$KEYCHAIN" token evil)" failed
# The exceptions that let other programs in.
for right in get-task-allow cs.disable-library-validation cs.allow-dyld-environment-variables; do
    # Its list of rights.
    printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.%s</key><true/></dict></plist>' \
        "$right" > "$WORK/rights.plist"
    # The app with that right.
    make_app open 9.0.0 app "$IDENTITY" "$ID" --entitlements "$WORK/rights.plist"
    # Nothing.
    expect "the app with $right gets nothing" "$(ask open read "$KEYCHAIN" token)" unavailable
done
# Without the hardened runtime.
make_app soft 9.0.0 app "$IDENTITY" "$ID"
# Signed once more, without it.
codesign --force --sign "$IDENTITY" --timestamp=none "$WORK/soft/App.app" 2>/dev/null
# Nothing.
expect "the app without the hardened runtime gets nothing" "$(ask soft read "$KEYCHAIN" token)" unavailable
# A version that isn't one.
make_app odd 9.0 app "$IDENTITY" "$ID"
# Nothing.
expect "the app with an odd version gets nothing" "$(ask odd read "$KEYCHAIN" token)" unavailable
# The first version pretends to be newer.
ditto "$WORK/first" "$WORK/pretender"
# Its description is changed after signing.
plutil -replace CFBundleShortVersionString -string 9.0.0 "$WORK/pretender/App.app/Contents/Info.plist"
# Nothing.
expect "an old version that was changed to look new gets nothing" "$(ask pretender read "$KEYCHAIN" token)" unavailable

# A stranger who asks and then turns into version 2.0.0.
make_app stranger 9.0.0 jump - "com.example.stranger"
# It asks for the second secret.
ask stranger "$WORK/installed/App.app/Contents/MacOS/App" "$KEYCHAIN" >/dev/null
# If the keeper had believed it, 2.0.0 would count as having used the secret, and 1.0.0 wouldn't get it any more.
expect "a program that turns into the app after asking isn't believed" "$(ask first read "$KEYCHAIN" jump)" made-up-2
# To be sure that this shows anything: the real one.
expect "version 2.0.0 asks for the same secret" "$(ask installed read "$KEYCHAIN" jump)" made-up-2
# Now it counts.
expect "and then 1.0.0 doesn't get it" "$(ask first read "$KEYCHAIN" jump)" refused

# Another keeper in the app's place.
make_app robbed 2.0.0 app "$IDENTITY" "$ID"
# Its bundle.
FAKE="$WORK/robbed/App.app/Contents/XPCServices/BetterNotchOut Keeper.xpc"
# Its program.
cp "$WORK/fake" "$FAKE/Contents/MacOS/BetterNotchOut Keeper"
# Signed.
codesign --force --sign - --options runtime --timestamp=none "$FAKE" 2>/dev/null
# The app gives it something to store.
expect "the app gives another keeper nothing" "$(ask robbed write "$KEYCHAIN" token very-secret)" failed
# It was there.
[[ -f "$WORK/loot.txt" ]] || { echo "error: the other keeper was never asked, so this shows nothing" >&2; exit 1; }
# But it doesn't know the secret.
! grep -q very-secret "$WORK/loot.txt" || { echo "error: the other keeper got the secret" >&2; exit 1; }
# Good.
echo "ok: the other keeper was asked and didn't learn the secret"

# Another program writes into the keeper's item, which macOS allows.
expect "another program can overwrite a secret" "$(ask adhoc change "$KEYCHAIN" old junk)" 0
# But not read it.
expect "but not read it" "$(ask adhoc direct-read "$KEYCHAIN" token)" no
# macOS notices, and the keeper doesn't get it any more.
expect "the keeper doesn't take it for its own" "$(ask installed read "$KEYCHAIN" old)" foreign
# The app does that without the keeper.
expect "the app removes a secret" "$(ask installed remove "$KEYCHAIN" old)" "done"
# Gone.
expect "and then it's gone" "$(ask installed read "$KEYCHAIN" old)" nothing

# A trap: another program puts an item there that everybody may read, just before the app writes into it.
expect "another program sets a trap" "$(ask adhoc trap "$KEYCHAIN" trap bait)" 0
# The app falls into it. The keeper changes its items with the same call.
expect "a secret is written into it" "$(ask installed change "$KEYCHAIN" trap made-up-10)" 0
# macOS gives it to the program that wrote last, and to nobody else.
expect "the other program can't read it" "$(ask adhoc direct-read "$KEYCHAIN" trap)" no
# To be sure that this shows anything.
expect "the one that wrote it can" "$(ask installed direct-read "$KEYCHAIN" trap)" made-up-10

# Locked, as after a while if the user wants that.
security lock-keychain "$KEYCHAIN"
# It says so.
expect "a locked keychain is noticed when reading" "$(ask installed read "$KEYCHAIN" token)" locked
# Nothing's changed.
expect "and when storing" "$(ask installed write "$KEYCHAIN" token other)" locked
# Unlocked.
security unlock-keychain -p "$OPENER" "$KEYCHAIN"
# The old one.
expect "the secret is still there" "$(ask installed read "$KEYCHAIN" token)" made-up-1

# The app is replaced while it runs.
ask installed stay "$KEYCHAIN" token > "$WORK/running.txt" &
# Remembered.
RUNNING=$!
# It has started.
sleep 1
# The next version takes its place.
make_app installed 2.1.0 app "$IDENTITY" "$ID"
# It asked meanwhile.
wait "$RUNNING"
# macOS can't tell any more who it is.
expect "an app whose file was replaced gets nothing until it's started again" "$(cat "$WORK/running.txt")" unavailable
# The new one can.
expect "the new version reads the secret" "$(ask installed read "$KEYCHAIN" token)" made-up-1

# What the app itself does with all this. The user types a key.
expect "the app stores a key" "$(ask installed store-write "$KEYCHAIN" key made-up-5)" "done"
# The keeper has it.
expect "with the keeper" "$(ask installed read "$KEYCHAIN" key)" made-up-5
# The version before the keeper stored one.
expect "an old version stores one by itself" "$(ask installed direct-write "$KEYCHAIN" key made-up-6)" "done"
# macOS gives it to the same build without asking, as it does after the user's yes. The app takes it over.
expect "the app reads that one" "$(ask installed store-read "$KEYCHAIN" key)" made-up-6
# From then on it's the keeper's.
expect "and hands it to the keeper" "$(ask installed read "$KEYCHAIN" key)" made-up-6
# A copy of the app whose keeper doesn't answer.
expect "a key isn't lost when the keeper doesn't answer" \
    "$(ask odd store-write "$KEYCHAIN" lonely made-up-7; ask odd store-read "$KEYCHAIN" lonely)" $'done\nmade-up-7'

# Turning Face Unlock off for good.
expect "face unlock is there" "$(ask installed face-there "$KEYCHAIN")" true
# Removed.
expect "face unlock is removed" "$(ask installed face-wipe "$KEYCHAIN")" true
# Gone.
expect "and then it's gone" "$(ask installed face-there "$KEYCHAIN")" false
# Set up again, for the next step.
expect "face unlock is set up once more" "$(ask installed face-save "$KEYCHAIN" made-up-9)" true

# Resetting and uninstalling, with secrets of the keeper's and of the app's.
expect "everything can be removed" "$(ask installed sweep "$KEYCHAIN")" true
# Nothing is left.
expect "and then nothing is left" \
    "$(security dump-keychain "$KEYCHAIN" | grep -c '^class' || true)" 0

# How long it takes.
echo "an answer takes $(ask installed time "$KEYCHAIN" token)"
# Everything passed.
echo "all of it works"
