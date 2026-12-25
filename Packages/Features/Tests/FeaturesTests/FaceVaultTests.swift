// Foundation provides Data and coding.
import Foundation
// NotchKit provides the keeper's side of things.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import FaceUnlock

/// A keeper that says what a test wants.
private final class MadeUpFaceKeeper: SecretKeeping, @unchecked Sendable {
    /// What it answers.
    private let answer: KeeperAnswer
    /// What it was asked for.
    private(set) var names: [SecretName] = []
    /// Whether it was given something.
    private(set) var hasWritten = false

    /// Creates one.
    /// - Parameter answer: What it answers.
    init(_ answer: KeeperAnswer) {
        // Kept.
        self.answer = answer
    }

    /// Answers.
    func read(_ name: SecretName) -> KeeperAnswer {
        // Noted.
        names.append(name)
        // As the test wants.
        return answer
    }

    /// Takes something.
    func write(_ secret: Data, as name: SecretName) -> KeeperReceipt {
        // Noted.
        hasWritten = true
        // Always works.
        return .stored
    }
}

/// How Face Unlock's item is read.
///
/// The Mac's own keychain is never used: the file these tests name doesn't exist, the service is a random one, and
/// nothing here stores or removes anything. `Scripts/test-keeper.sh` does that with a keychain file of its own.
@Suite("Face vault")
struct FaceVaultTests {
    /// A service that nothing in any keychain has.
    private let service = "test-\(UUID().uuidString)"

    /// A vault without a keychain.
    /// - Parameter keeper: The keeper; nil for none.
    private func vault(_ keeper: MadeUpFaceKeeper?) -> KeychainVault {
        // Nothing is there.
        KeychainVault(service: service, path: "/var/empty/none.keychain-db", keys: MadeUpKeys(), keeper: keeper)
    }

    /// Both come out of what the keeper gives.
    @Test func readsThroughTheKeeper() throws {
        // A face and a password as they're stored.
        let item = try PropertyListEncoder().encode(
            SealedFace(password: SecretBytes(typed: "made up"), template: MadeUpFaces.template, keys: MadeUpKeys()))
        // The keeper has them.
        let keeper = MadeUpFaceKeeper(.secret(item))
        // The vault.
        let vault = vault(keeper)
        // The face.
        let face = try #require(vault.face())
        // The one that was stored.
        #expect(face == MadeUpFaces.template)
        // The password that belongs to it.
        #expect(vault.password(for: face)?.withBytes { Array($0) } == Array("made up".utf8))
        // No other face gets it.
        #expect(vault.password(for: MadeUpFaces.template(revision: 2)) == nil)
        // Always the same item, with a name that people understand in Keychain Access.
        #expect(
            Set(keeper.names) == [SecretName(service: service, account: "unlock", label: "BetterNotchOut Face Unlock")])
        // Nothing to take over.
        #expect(vault.takeOver() && !keeper.hasWritten)
    }

    /// Whatever else the keeper says, nothing comes out.
    @Test(arguments: [
        KeeperAnswer.nothing, .foreign, .refused, .locked, .failed, .unavailable, .secret(Data("junk".utf8)),
    ])
    func nothingToRead(answer: KeeperAnswer) {
        // The keeper.
        let keeper = MadeUpFaceKeeper(answer)
        // No face.
        #expect(vault(keeper).face() == nil)
        // No password.
        #expect(vault(keeper).password(for: MadeUpFaces.template) == nil)
        // Reading never stores anything.
        #expect(!keeper.hasWritten)
    }

    /// Only what isn't the keeper's has to be taken over, and when macOS doesn't give it out, nothing is changed.
    @Test func takingOver() {
        // An old one that macOS doesn't give out.
        let keeper = MadeUpFaceKeeper(.foreign)
        // No.
        #expect(!vault(keeper).takeOver() && !keeper.hasWritten)
        // Everything else needs no question.
        for answer in [KeeperAnswer.nothing, .refused, .locked, .failed, .unavailable] {
            // Nothing to do.
            #expect(vault(MadeUpFaceKeeper(answer)).takeOver())
        }
        // A build from source has no keeper to give it to.
        #expect(vault(nil).takeOver())
    }
}
