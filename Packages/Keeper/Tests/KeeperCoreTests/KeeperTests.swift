// CoreFoundation provides what a signature says about a program.
import CoreFoundation
// Foundation turns dictionaries into the Keychain's kind.
import Foundation
// KeeperInterface provides the names both sides agree on.
import KeeperInterface
// Security provides the Keychain's answers.
import Security
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// XPC provides messages.
import XPC

// What's tested.
@testable import KeeperCore

/// A keychain in memory. The real one is never used in tests.
private final class MemoryShelf: Shelf {
    /// What lies there, by service and account.
    var parcels: [String: [UInt8]] = [:]
    /// Whether it's unlocked.
    var isUnlocked = true
    /// Whether what's there belongs to another program.
    var isForeign = false
    /// What happened, in order.
    var log: [String] = []

    /// A place as text.
    private func key(_ place: ShelfPlace) -> String { "\(place.service)/\(place.account)" }

    /// Whether it's unlocked.
    func isOpen(for place: ShelfPlace) -> Bool { isUnlocked }

    /// Looks for a parcel.
    func find(_ place: ShelfPlace) -> (status: OSStatus, bytes: [UInt8]?) {
        // Noted.
        log.append("find")
        // Nothing there.
        guard let bytes = parcels[key(place)] else { return (errSecItemNotFound, nil) }
        // Not for us, as macOS says it.
        return isForeign ? (errSecAuthFailed, nil) : (errSecSuccess, bytes)
    }

    /// Puts a new one there.
    func put(_ bytes: [UInt8], at place: ShelfPlace) -> OSStatus {
        // Noted.
        log.append("put")
        // It's the keeper's from now on.
        isForeign = false
        // There.
        parcels[key(place)] = bytes
        // It worked.
        return errSecSuccess
    }

    /// Changes one.
    func change(_ bytes: [UInt8], at place: ShelfPlace) -> OSStatus {
        // Noted.
        log.append("change")
        // There.
        parcels[key(place)] = bytes
        // It worked.
        return errSecSuccess
    }
}

/// What the keeper hands out, and to whom.
@Suite struct KeeperTests {
    /// A made-up secret.
    private static let made = Array("made up".utf8)
    /// Where it lies.
    private static let place = ShelfPlace(service: "service", account: "account")

    /// Reads a version that is one.
    private static func version(_ text: String) throws -> AppVersion { try #require(AppVersion(text)) }

    /// Versions are compared by their numbers, and a beta comes before its release.
    @Test func versionsHaveAnOrder() throws {
        // From old to new.
        let texts = [
            "0.1.2", "0.9.0", "0.10.0", "1.0.0-beta.2", "1.0.0-beta.10", "1.0.0", "1.0.1-beta.1", "1.0.1", "2.0.0",
        ]
        // Read.
        let versions = try texts.map(Self.version)
        // Each is older than the next.
        #expect(zip(versions, versions.dropFirst()).allSatisfy { $0 < $1 })
        // Zeros in front change nothing.
        #expect(try Self.version("1.02.3") == Self.version("1.2.3"))
    }

    /// Everything that isn't exactly a version is refused.
    @Test(arguments: [
        "", "1", "1.0", "1.0.0.0", "1..0", "1.0.0-", "1.0.0-beta", "1.0.0-beta.", "1.0.0-alpha.1", "-1.0.0", "+1.0.0",
        "1.0.0 ", "1.0.x", "1234567890.0.0", "1.0.0-beta.1.2", "١.0.0",
    ])
    func oddVersionsAreNone(_ text: String) {
        // None.
        #expect(AppVersion(text) == nil)
    }

    /// What's packed comes out again, also nothing at all.
    @Test func parcelsKeepTheirContents() throws {
        // Some secrets.
        for secret in [[], Self.made, [UInt8](repeating: 0, count: 5000)] {
            // Packed.
            let parcel = Parcel(version: try Self.version("12.34.56-beta.7"), secret: secret)
            // Unpacked.
            #expect(Parcel(parcel.bytes) == parcel)
        }
    }

    /// Something else in the keychain isn't mistaken for a parcel, however it's cut off.
    @Test func brokenParcelsAreNone() throws {
        // A good one.
        let good = Parcel(version: try Self.version("1.0.0"), secret: []).bytes
        // Every shorter one.
        for length in 0..<good.count { #expect(Parcel(Array(good.prefix(length))) == nil) }
        // A key that an earlier version stored.
        #expect(Parcel(Self.made) == nil)
        // A later form.
        #expect(Parcel([0x42, 0x4E, 0x4F, 2] + good.dropFirst(4)) == nil)
        // No version inside.
        #expect(Parcel([0x42, 0x4E, 0x4F, 1, 3, 0xFF, 0xFE, 0xFD, 1]) == nil)
    }

    /// The next versions read what an earlier one stored.
    @Test func updatesKeepSecrets() throws {
        // Empty.
        let shelf = MemoryShelf()
        // The keeper.
        let keeper = Keeper(shelf: shelf)
        // Stored by one version.
        #expect(keeper.write(Self.place, for: try Self.version("1.0.0")) { Self.made } == KeeperInterface.Status.fine)
        // Read by it and by two later ones.
        for text in ["1.0.0", "1.1.0", "2.0.0"] {
            // Read.
            let result = keeper.read(Self.place, for: try Self.version(text))
            // It's still the same.
            #expect(result.status == KeeperInterface.Status.fine && result.secret == Self.made)
        }
    }

    /// Once a newer version has seen a secret, an older one gets nothing, and it doesn't change that.
    @Test func olderVersionsAreLockedOut() throws {
        // Empty.
        let shelf = MemoryShelf()
        // The keeper.
        let keeper = Keeper(shelf: shelf)
        // Stored by the first.
        _ = keeper.write(Self.place, for: try Self.version("1.0.0")) { Self.made }
        // Read by the second.
        _ = keeper.read(Self.place, for: try Self.version("1.1.0"))
        // The first asks again, and so does a beta of the second.
        for text in ["1.0.0", "1.1.0-beta.3"] {
            // Asked.
            let result = keeper.read(Self.place, for: try Self.version(text))
            // Not any more.
            #expect(result.status == KeeperInterface.Status.newer && result.secret == nil)
        }
        // The second still can. It was written into the parcel once.
        #expect(keeper.read(Self.place, for: try Self.version("1.1.0")).secret == Self.made)
        // No more often than needed.
        #expect(shelf.log.filter { $0 == "change" }.count == 1)
    }

    /// An older version may still store a new secret, because it brings its own.
    @Test func olderVersionsCanStartOver() throws {
        // Empty.
        let keeper = Keeper(shelf: MemoryShelf())
        // Stored by a newer one.
        _ = keeper.write(Self.place, for: try Self.version("2.0.0")) { Self.made }
        // Replaced by an older one.
        #expect(keeper.write(Self.place, for: try Self.version("1.0.0")) { [1] } == KeeperInterface.Status.fine)
        // It can read that.
        #expect(keeper.read(Self.place, for: try Self.version("1.0.0")).secret == [1])
    }

    /// What belongs to another program, isn't there or was written into isn't handed out.
    @Test func onlyItsOwnParcels() throws {
        // Empty.
        let shelf = MemoryShelf()
        // The keeper.
        let keeper = Keeper(shelf: shelf)
        // Which version asks.
        let version = try Self.version("1.0.0")
        // Nothing there.
        #expect(keeper.read(Self.place, for: version).status == Int64(errSecItemNotFound))
        // Written by somebody else.
        shelf.parcels["service/account"] = Self.made
        // It isn't ours.
        #expect(keeper.read(Self.place, for: version) == (KeeperInterface.Status.unreadable, nil))
        // Stored by an earlier version of the app itself.
        shelf.isForeign = true
        // macOS says no.
        #expect(keeper.read(Self.place, for: version) == (Int64(errSecAuthFailed), nil))
    }

    /// While the keychain is locked nothing is deleted, and the app isn't even asked for the new secret.
    @Test func lockedKeychainStaysAsItIs() throws {
        // Something in it.
        let shelf = MemoryShelf()
        // The keeper.
        let keeper = Keeper(shelf: shelf)
        // Which version asks.
        let version = try Self.version("1.0.0")
        // Stored.
        _ = keeper.write(Self.place, for: version) { Self.made }
        // Locked.
        (shelf.isUnlocked, shelf.log) = (false, [])
        // Reading says so.
        #expect(keeper.read(Self.place, for: version) == (KeeperInterface.Status.locked, nil))
        // Writing too.
        let status = keeper.write(Self.place, for: version) {
            // Nobody should ask.
            Issue.record("the secret was fetched")
            // Something.
            return [1]
        }
        // Nothing was touched.
        #expect(status == KeeperInterface.Status.locked && shelf.log.isEmpty)
    }

    /// If the secret never comes, the old one stays.
    @Test func missingSecretChangesNothing() throws {
        // Something in it.
        let shelf = MemoryShelf()
        // The keeper.
        let keeper = Keeper(shelf: shelf)
        // Which version asks.
        let version = try Self.version("1.0.0")
        // Stored.
        _ = keeper.write(Self.place, for: version) { Self.made }
        // The app ended meanwhile.
        #expect(keeper.write(Self.place, for: version) { nil } == KeeperInterface.Status.misunderstood)
        // The old one.
        #expect(keeper.read(Self.place, for: version).secret == Self.made)
    }
}

/// What the keeper makes of messages and of who sent them.
@Suite struct KeeperMessageTests {
    /// Asks a keeper something.
    /// - Parameters:
    ///   - texts: What's in the message.
    ///   - keeper: The keeper.
    ///   - secret: What the app has for it.
    /// - Returns: Its answer.
    private static func ask(_ texts: [String: String], _ keeper: Keeper, secret: [UInt8]? = nil) throws -> (
        Int64, [UInt8]?
    ) {
        // The message.
        let message = xpc_dictionary_create(nil, nil, 0)
        // Its texts.
        for (key, value) in texts { xpc_dictionary_set_string(message, key, value) }
        // The answer.
        let reply = xpc_dictionary_create(nil, nil, 0)
        // Filled in.
        KeeperService.answer(message, with: reply, from: keeper, to: try #require(AppVersion("1.0.0"))) { secret }
        // How it went, and the secret.
        return (xpc_dictionary_get_int64(reply, KeeperInterface.Key.status), KeeperService.secret(in: reply))
    }

    /// A secret goes in and comes out again.
    @Test func messagesAreUnderstood() throws {
        // The keeper.
        let keeper = Keeper(shelf: MemoryShelf())
        // Which secret.
        let place = [KeeperInterface.Key.service: "s", KeeperInterface.Key.account: "a"]
        // Stored.
        let write = place.merging([KeeperInterface.Key.task: KeeperInterface.Task.write]) { $1 }
        // It worked, and the answer doesn't repeat it.
        #expect(try Self.ask(write, keeper, secret: [1, 2, 0, 3]) == (KeeperInterface.Status.fine, nil))
        // Read.
        let read = place.merging([KeeperInterface.Key.task: KeeperInterface.Task.read]) { $1 }
        // The same.
        #expect(try Self.ask(read, keeper) == (KeeperInterface.Status.fine, [1, 2, 0, 3]))
    }

    /// Half a message does nothing. Without a service the Keychain would look at other programs' items.
    @Test func halfMessagesDoNothing() throws {
        // Something to find.
        let shelf = MemoryShelf()
        // The keeper.
        let keeper = Keeper(shelf: shelf)
        // Each of them lacks something.
        let messages: [[String: String]] = [
            [:], ["task": "read"], ["task": "read", "service": "s"], ["task": "read", "account": "a"],
            ["task": "read", "service": "", "account": "a"], ["task": "write", "service": "s", "account": ""],
            ["service": "s", "account": "a"], ["task": "delete", "service": "s", "account": "a"],
        ]
        // None is understood.
        for message in messages {
            // Asked.
            #expect(try Self.ask(message, keeper, secret: [1]) == (KeeperInterface.Status.misunderstood, nil))
        }
        // And nothing was looked at.
        #expect(shelf.log.isEmpty)
    }

    /// macOS understands who may ask, and this test doesn't.
    @Test func callersAreARequirement() {
        // Compiled.
        #expect(Caller.requirement(KeeperInterface.callers) != nil)
        // Nonsense isn't.
        #expect(Caller.requirement("nobody at all") == nil)
        // This program.
        var program: SecCode?
        // Itself.
        #expect(SecCodeCopySelf([], &program) == errSecSuccess)
        // It isn't the app.
        #expect(
            program.map { SecCodeCheckValidity($0, [], Caller.requirement(KeeperInterface.callers)) } != errSecSuccess)
    }

    /// The version comes from a program that runs hardened, or not at all.
    @Test func versionNeedsTheHardenedRuntime() {
        // The mark for the hardened runtime.
        let hardened = SecCodeSignatureFlags.runtime.rawValue
        // What the signature covers.
        let info = ["CFBundleShortVersionString": "1.2.3"]
        // Good.
        let good: [CFString: Any] = [kSecCodeInfoFlags: hardened, kSecCodeInfoPList: info]
        // Read.
        #expect(Caller.version(in: good as CFDictionary)?.text == "1.2.3")
        // Without the mark, the Info.plist, the version, or a version that is one.
        let bad: [[CFString: Any]] = [
            [kSecCodeInfoFlags: 0, kSecCodeInfoPList: info], [kSecCodeInfoPList: info], [kSecCodeInfoFlags: hardened],
            [kSecCodeInfoFlags: hardened, kSecCodeInfoPList: [String: String]()],
            [kSecCodeInfoFlags: hardened, kSecCodeInfoPList: ["CFBundleShortVersionString": 123]],
            [
                kSecCodeInfoFlags: hardened,
                kSecCodeInfoPList: ["CFBundleShortVersionString": String(repeating: "1", count: 100)],
            ],
        ]
        // None of them.
        for facts in bad { #expect(Caller.version(in: facts as CFDictionary) == nil) }
    }
}
