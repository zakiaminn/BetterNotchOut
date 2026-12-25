// Foundation provides Data and Bundle.
import Foundation
// KeeperInterface provides the names both sides agree on.
import KeeperInterface
// Security checks this app's own signature.
import Security
// XPC provides the connection to the keeper. It says nothing about threads; a connection is safe to use from any.
@preconcurrency import XPC

/// Talks to the keeper, the small program inside the app that holds its secrets (docs/adr/0014).
///
/// macOS starts it when it's asked for something. It answers within a few milliseconds, or 30 to 100 the first time.
public struct KeeperClient: SecretKeeping {
    /// What macOS knows the finished keeper by: its file for Apple silicon and the one for Intel. The app talks to
    /// no other. `Scripts/check-keeper.sh` compares them with the file.
    static let files = [
        "0fb595b0640754e423e94aa74bac220f60598f9f",
        "377da77f62afe9d05e25ad8f9afc43a90f76def8",
    ]

    /// The keeper, if this copy of the app has one that would answer. Only the released app does. Builds from source
    /// have another signature and use the keychain themselves.
    public static let current: KeeperClient? = canAsk() ? KeeperClient() : nil

    /// The keychain's file; nil for the login keychain.
    let keychain: String?

    /// Creates it. Nothing is started yet.
    /// - Parameter keychain: The keychain's file; nil for the login keychain.
    init(keychain: String? = nil) {
        // Kept.
        self.keychain = keychain
    }

    /// Whether the keeper is there and would answer this program.
    private static func canAsk() -> Bool {
        // Every other copy has a name of its own. And the keeper only knows the login keychain, which nearly everybody
        // has; without one the app uses what there is by itself.
        guard AppIdentity.current.isRelease, LoginKeychain.calls.open(LoginKeychain.path) != nil else { return false }
        // This program, and what the keeper wants it to be.
        var (program, requirement): (SecCode?, SecRequirement?) = (nil, nil)
        // Itself.
        guard SecCodeCopySelf([], &program) == errSecSuccess, let program else { return false }
        // Compiled.
        guard SecRequirementCreateWithString(KeeperInterface.callers as CFString, [], &requirement) == errSecSuccess
        else { return false }
        // A trial that was signed without the certificate isn't.
        return SecCodeCheckValidity(program, [], requirement) == errSecSuccess
    }

    /// Reads a secret.
    public func read(_ name: SecretName) -> KeeperAnswer {
        // Asked.
        guard let reply = send(KeeperInterface.Task.read, name) else { return .unavailable }
        // Understood.
        return Self.answer(to: reply)
    }

    /// Stores a secret.
    public func write(_ secret: Data, as name: SecretName) -> KeeperReceipt {
        // Asked. The keeper comes back for the secret.
        guard let reply = send(KeeperInterface.Task.write, name, giving: secret) else { return .failed }
        // How it went.
        switch xpc_dictionary_get_int64(reply, KeeperInterface.Key.status) {
        // Good.
        case KeeperInterface.Status.fine: return .stored
        // The user can unlock it.
        case KeeperInterface.Status.locked: return .locked
        // Anything else.
        default: return .failed
        }
    }

    /// Understands what the keeper says about a secret.
    /// - Parameter reply: Its reply.
    static func answer(to reply: xpc_object_t) -> KeeperAnswer {
        // How it went.
        switch xpc_dictionary_get_int64(reply, KeeperInterface.Key.status) {
        // It has it.
        case KeeperInterface.Status.fine:
            // Its length.
            var length = 0
            // Its place in the message.
            guard let start = xpc_dictionary_get_data(reply, KeeperInterface.Key.secret, &length) else {
                // It should have been there.
                return .unavailable
            }
            // Copied.
            return .secret(Data(bytes: start, count: length))
        // Nothing there.
        case Int64(errSecItemNotFound): return .nothing
        // Not for us.
        case KeeperInterface.Status.newer, KeeperInterface.Status.unreadable: return .refused
        // Locked.
        case KeeperInterface.Status.locked: return .locked
        // One side doesn't understand the other.
        case KeeperInterface.Status.misunderstood: return .unavailable
        // macOS doesn't give it to the keeper, or would have to ask the user first.
        case Int64(errSecAuthFailed), Int64(errSecInteractionNotAllowed): return .foreign
        // Anything else says nothing about the secret, so it's no reason to ask the user for a password.
        default: return .failed
        }
    }

    /// Sends the keeper a message and waits for the answer.
    /// - Parameters:
    ///   - task: What to do.
    ///   - name: Which secret.
    ///   - secret: What the keeper gets when it asks for it.
    /// - Returns: The answer, or nil when there's none.
    private func send(_ task: String, _ name: SecretName, giving secret: Data? = nil) -> xpc_object_t? {
        // The message.
        let message = xpc_dictionary_create(nil, nil, 0)
        // Its parts.
        let texts = [
            (KeeperInterface.Key.task, task), (KeeperInterface.Key.service, name.service),
            (KeeperInterface.Key.account, name.account), (KeeperInterface.Key.label, name.label),
            (KeeperInterface.Key.keychain, keychain),
        ]
        // Those that are there.
        for case (let key, let value?) in texts { xpc_dictionary_set_string(message, key, value) }
        // The keeper ends when it has nothing to do, perhaps in this very moment. Then a second one starts.
        for _ in 0..<2 {
            // A connection for this one message, so the keeper can end afterwards.
            let connection = xpc_connection_create(KeeperInterface.service, nil)
            // Not needed afterwards.
            defer { xpc_connection_cancel(connection) }
            // Only messages from the finished keeper get through.
            let keeper = Self.files.map { "cdhash H\"\($0)\"" }.joined(separator: " or ")
            // Without that nothing is sent.
            let isSafe = xpc_connection_set_peer_code_signing_requirement(connection, keeper) == 0
            // When it asks for the secret. That's not on this thread, which waits below.
            xpc_connection_set_event_handler(connection) { event in Self.give(secret, to: event, on: connection) }
            // On.
            xpc_connection_activate(connection)
            // macOS doesn't understand its own language any more.
            guard isSafe else { return nil }
            // Sent, and waited for.
            let reply = xpc_connection_send_message_with_reply_sync(connection, message)
            // An answer, and not an error.
            if xpc_get_type(reply) == XPC_TYPE_DICTIONARY { return reply }
        }
        // Noted, without which secret it was.
        Log.app.error("the keeper doesn't answer")
        // Nobody there.
        return nil
    }

    /// Gives the keeper the secret it's supposed to store. It isn't in the first message, because whoever answers
    /// is only known when it says something. This is the answer to a message that provably came from the keeper.
    /// - Parameters:
    ///   - secret: The secret.
    ///   - event: What came in.
    ///   - connection: Where it came from.
    private static func give(_ secret: Data?, to event: xpc_object_t, on connection: xpc_connection_t) {
        // A question, and we have something for it.
        guard let secret, xpc_get_type(event) == XPC_TYPE_DICTIONARY,
            xpc_dictionary_get_string(event, KeeperInterface.Key.task).map({ String(cString: $0) })
                == KeeperInterface.Task.give,
            let reply = xpc_dictionary_create_reply(event)
        else { return }
        // The secret, as plain bytes.
        let bytes = Array(secret)
        // Copied into the answer.
        xpc_dictionary_set_data(reply, KeeperInterface.Key.secret, bytes, bytes.count)
        // To the one that asked.
        xpc_connection_send_message(connection, reply)
    }
}
