// Foundation provides Data.
import Foundation
// KeeperInterface provides the names both sides agree on.
import KeeperInterface
// Security provides macOS's numbers.
import Security
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// XPC provides the messages.
import XPC

// The module under test.
@testable import NotchKit

/// A keeper that says what a test wants.
private final class MadeUpKeeper: SecretKeeping, @unchecked Sendable {
    /// What it answers, one after another; the last one stays. Only changed before it's asked.
    var answers: [KeeperAnswer]
    /// What it says when it gets something, in the same way.
    var receipts: [KeeperReceipt]
    /// What it was given.
    private(set) var given: [Data] = []
    /// How often it was asked.
    private(set) var questions = 0

    /// Creates one.
    /// - Parameters:
    ///   - answers: What it answers.
    ///   - receipts: What it says when it gets something.
    init(_ answers: [KeeperAnswer] = [.nothing], receipts: [KeeperReceipt] = [.stored]) {
        // Kept.
        (self.answers, self.receipts) = (answers, receipts)
    }

    /// Answers.
    func read(_ name: SecretName) -> KeeperAnswer {
        // Counted.
        questions += 1
        // The next one.
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }

    /// Takes something.
    func write(_ secret: Data, as name: SecretName) -> KeeperReceipt {
        // Whatever it says.
        given.append(secret)
        // The next one.
        return receipts.count > 1 ? receipts.removeFirst() : receipts[0]
    }
}

/// A keychain in memory, for when the keeper isn't asked. The Mac's own is never used here.
private final class MadeUpKeychain: KeychainAccess, @unchecked Sendable {
    /// What's in it. Only changed before it's used.
    var item: Data?
    /// Whether the user unlocks it.
    var opens = true
    /// What the user does while macOS asks them about an old secret.
    var meanwhile: () -> Void = {}
    /// What was done, in order.
    private(set) var steps: [String] = []

    /// Creates one.
    /// - Parameter text: What's in it.
    init(_ text: String? = nil) {
        // As bytes.
        item = text.map { Data($0.utf8) }
    }

    /// Reads.
    func read(_ name: SecretName) -> Data? {
        // Noted.
        steps.append("read")
        // What's there when macOS begins to ask.
        let found = item
        // It asks, and the user does something else first.
        meanwhile()
        // As it was.
        return found
    }

    /// Stores.
    func replace(_ secret: Data, as name: SecretName) {
        // Noted.
        steps.append("replace")
        // There.
        item = secret
    }

    /// Removes.
    func remove(_ name: SecretName) {
        // Noted.
        steps.append("remove")
        // Gone.
        item = nil
    }

    /// Unlocks.
    func unlock() -> Bool {
        // Noted.
        steps.append("unlock")
        // As the test wants.
        return opens
    }
}

/// Who gets asked for a secret, and in which order. Neither the keeper nor a keychain is used, so nothing real can
/// be read or deleted. `Scripts/test-keeper.sh` tries the real ones with a keychain file of its own.
@Suite("Secrets")
struct SecretKeepingTests {
    /// The store with both stand-ins.
    /// - Parameters:
    ///   - keeper: The keeper; nil for none.
    ///   - keychain: The keychain.
    private func store(_ keeper: MadeUpKeeper?, _ keychain: MadeUpKeychain) -> KeychainStore {
        // Under a service nobody has, and without the notes of other tests.
        KeychainStore(service: "test", keeper: keeper, keychain: keychain, changes: SecretChanges())
    }

    /// Bytes of a text.
    /// - Parameter text: The text.
    private func data(_ text: String) -> Data { Data(text.utf8) }

    /// What the keeper has comes from the keeper, and nobody else is asked.
    @Test func keeperComesFirst() {
        // One each, so they can't be mixed up.
        let (keeper, keychain) = (MadeUpKeeper([.secret(data("new"))]), MadeUpKeychain("old"))
        // The keeper's.
        #expect(store(keeper, keychain).secret(for: "a") == "new")
        // And that was all.
        #expect(keychain.steps.isEmpty && keeper.given.isEmpty)
    }

    /// What a version from before the keeper stored is read once by the app and is the keeper's from then on.
    @Test(arguments: [KeeperAnswer.foreign, .nothing]) func oldOnesMoveIn(answer: KeeperAnswer) {
        // The keeper doesn't have it, the keychain does.
        let (keeper, keychain) = (MadeUpKeeper([answer]), MadeUpKeychain("old"))
        // There it is.
        #expect(store(keeper, keychain).secret(for: "a") == "old")
        // Handed over, and the keeper wrote it, not the app.
        #expect(keeper.given == [data("old")] && keychain.steps == ["read"])
    }

    /// While macOS asks about an old key, the user types a new one or removes it. The old one doesn't come back.
    @Test func newerOnesStay() {
        // The keeper takes the new one, and has it when it's asked at the end.
        let (keeper, keychain) = (
            MadeUpKeeper([.foreign, .foreign, .secret(data("typed"))]), MadeUpKeychain("old")
        )
        // One store for both, as in the app, where they share their notes.
        let store = store(keeper, keychain)
        // A new one.
        keychain.meanwhile = { store.setSecret("typed", for: "a") }
        // The new one counts, and the old one was never handed over.
        #expect(store.secret(for: "a") == "typed" && keeper.given == [data("typed")])
        // Once more, with somebody who removes it.
        let (other, shelf) = (MadeUpKeeper([.foreign, .foreign, .nothing]), MadeUpKeychain("old"))
        // Its store.
        let second = self.store(other, shelf)
        // Removed.
        shelf.meanwhile = { second.setSecret(nil, for: "a") }
        // It stays removed.
        #expect(second.secret(for: "a") == nil && other.given.isEmpty && shelf.item == nil)
    }

    /// Two features that need the same old key at the same time get one question from macOS.
    @Test func oneQuestionForTwo() {
        // The first one took it over while the second one waited.
        let (keeper, keychain) = (MadeUpKeeper([.foreign, .secret(data("old"))]), MadeUpKeychain("old"))
        // There it is.
        #expect(store(keeper, keychain).secret(for: "a") == "old")
        // Without a question.
        #expect(keychain.steps.isEmpty && keeper.given.isEmpty)
    }

    /// While macOS asks about one key, looking for another one that was never saved doesn't wait.
    @Test func missingOnesDontWait() {
        // Nothing anywhere.
        let (keeper, keychain) = (MadeUpKeeper([.nothing]), MadeUpKeychain())
        // The notes both share.
        let changes = SecretChanges()
        // The store.
        let store = KeychainStore(service: "test", keeper: keeper, keychain: keychain, changes: changes)
        // A question is open the whole time. If this waited for it, the test would never end.
        changes.asking.withLock {
            // There's none.
            #expect(store.secret(for: "a") == nil && keychain.steps == ["read"])
        }
    }

    /// When the user says no to macOS, or there's nothing, nothing happens.
    @Test(arguments: [KeeperAnswer.foreign, .nothing]) func nothingToMove(answer: KeeperAnswer) {
        // Neither has anything to give.
        let (keeper, keychain) = (MadeUpKeeper([answer]), MadeUpKeychain())
        // None.
        #expect(store(keeper, keychain).secret(for: "a") == nil)
        // Nothing was stored.
        #expect(keeper.given.isEmpty && keychain.steps == ["read"])
    }

    /// An older version of the app doesn't get around the keeper's no, and a passing problem is no reason for a
    /// question.
    @Test(arguments: [KeeperAnswer.refused, .failed]) func noMeansNo(answer: KeeperAnswer) {
        // The keychain would have it.
        let (keeper, keychain) = (MadeUpKeeper([answer]), MadeUpKeychain("old"))
        // None.
        #expect(store(keeper, keychain).secret(for: "a") == nil)
        // It wasn't even tried.
        #expect(keychain.steps.isEmpty && keeper.given.isEmpty)
    }

    /// The user is asked to unlock a locked keychain once.
    @Test func lockedKeychain() {
        // Locked, then open.
        let (keeper, keychain) = (MadeUpKeeper([.locked, .secret(data("new"))]), MadeUpKeychain())
        // There it is.
        #expect(store(keeper, keychain).secret(for: "a") == "new" && keychain.steps == ["unlock"])
        // Somebody who doesn't want to.
        let (closed, shut) = (MadeUpKeeper([.locked]), MadeUpKeychain("old"))
        // Doesn't.
        shut.opens = false
        // None, and nobody asks again.
        #expect(store(closed, shut).secret(for: "a") == nil && shut.steps == ["unlock"] && closed.questions == 1)
    }

    /// Without a keeper, or with one that doesn't answer, the app uses the keychain itself.
    @Test func withoutTheKeeper() {
        // A build from source.
        let plain = MadeUpKeychain("old")
        // Read directly.
        #expect(store(nil, plain).secret(for: "a") == "old")
        // Stored directly.
        store(nil, plain).setSecret("other", for: "a")
        // There.
        #expect(plain.item == data("other") && plain.steps == ["read", "replace"])
        // One that doesn't answer.
        let (keeper, keychain) = (MadeUpKeeper([.unavailable], receipts: [.failed]), MadeUpKeychain("old"))
        // Read directly, and not handed over to nobody.
        #expect(store(keeper, keychain).secret(for: "a") == "old" && keeper.given.isEmpty)
        // Stored directly.
        store(keeper, keychain).setSecret("other", for: "a")
        // Nothing is lost.
        #expect(keychain.item == data("other") && keychain.steps == ["read", "replace"])
    }

    /// The keeper stores what the user types.
    @Test func storing() {
        // Both.
        let (keeper, keychain) = (MadeUpKeeper(), MadeUpKeychain())
        // Typed.
        store(keeper, keychain).setSecret("typed", for: "a")
        // The keeper's.
        #expect(keeper.given == [data("typed")] && keychain.steps.isEmpty)
        // Locked at first.
        let (slow, shut) = (MadeUpKeeper(receipts: [.locked, .stored]), MadeUpKeychain())
        // Typed.
        store(slow, shut).setSecret("typed", for: "a")
        // Unlocked, and then stored.
        #expect(slow.given.count == 2 && shut.steps == ["unlock"])
        // The user doesn't unlock it.
        let (closed, stuck) = (MadeUpKeeper(receipts: [.locked]), MadeUpKeychain("old"))
        // Doesn't.
        stuck.opens = false
        // Typed.
        store(closed, stuck).setSecret("typed", for: "a")
        // The one that was there stays.
        #expect(stuck.item == data("old") && stuck.steps == ["unlock"])
    }

    /// Everybody may remove a secret, so the keeper isn't needed for that.
    @Test func removing() {
        // One stored, in memory.
        let (keeper, keychain) = (MadeUpKeeper([.unavailable]), MadeUpKeychain("old"))
        // Taken back.
        store(keeper, keychain).setSecret(nil, for: "a")
        // Gone.
        #expect(keychain.item == nil && keychain.steps == ["remove"] && keeper.questions == 0 && keeper.given.isEmpty)
    }

    /// Everything the keeper can say, and what the app makes of it.
    @Test func answers() {
        // What an answer with a number means.
        func meaning(_ status: Int64, _ bytes: [UInt8]? = nil) -> KeeperAnswer {
            // The answer.
            let reply = xpc_dictionary_create(nil, nil, 0)
            // Its number.
            xpc_dictionary_set_int64(reply, KeeperInterface.Key.status, status)
            // Its secret.
            if let bytes { xpc_dictionary_set_data(reply, KeeperInterface.Key.secret, bytes, bytes.count) }
            // Understood.
            return KeeperClient.answer(to: reply)
        }
        // A secret.
        #expect(meaning(KeeperInterface.Status.fine, [1, 2, 3]) == .secret(Data([1, 2, 3])))
        // Good, but without one, which can't be.
        #expect(meaning(KeeperInterface.Status.fine) == .unavailable)
        // Not there.
        #expect(meaning(Int64(errSecItemNotFound)) == .nothing)
        // For a newer version only.
        #expect(meaning(KeeperInterface.Status.newer) == .refused)
        // Something strange.
        #expect(meaning(KeeperInterface.Status.unreadable) == .refused)
        // Locked.
        #expect(meaning(KeeperInterface.Status.locked) == .locked)
        // Another language.
        #expect(meaning(KeeperInterface.Status.misunderstood) == .unavailable)
        // Another program's.
        #expect(meaning(Int64(errSecAuthFailed)) == .foreign)
        // macOS would have asked.
        #expect(meaning(Int64(errSecInteractionNotAllowed)) == .foreign)
        // Something else went wrong.
        #expect(meaning(Int64(errSecIO)) == .failed)
    }

    /// If the app gets to see what the keeper packed, it finds the secret in it.
    @Test func parcelsAreUnpacked() throws {
        // The version that stored it.
        let version = try #require(AppVersion("1.2.3"))
        // As it lies in the keychain.
        let parcel = Parcel(version: version, secret: Array("made up".utf8))
        // Only the secret.
        #expect(LoginKeychain.unpacked(Data(parcel.bytes)) == data("made up"))
        // Keys that were never packed.
        for key in ["sk-made-up", "BNO", "BNO-made-up", ""] { #expect(LoginKeychain.unpacked(data(key)) == data(key)) }
        // A parcel of a later kind isn't taken for a key.
        #expect(LoginKeychain.unpacked(Data([0x42, 0x4E, 0x4F, 2, 9, 9, 9])) == nil)
    }

    /// This build isn't the released app, so it neither has a keeper nor asks for one.
    @Test func buildsFromSourceDoWithout() {
        // None.
        #expect(KeeperClient.current == nil)
        // Two files, one for each kind of processor.
        #expect(KeeperClient.files.count == 2)
        // As macOS names them.
        #expect(KeeperClient.files.allSatisfy { $0.wholeMatch(of: /[0-9a-f]{40}/) != nil })
    }
}
