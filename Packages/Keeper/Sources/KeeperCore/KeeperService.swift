// Darwin ends the program.
import Darwin
// Dispatch provides the queue on which everything here happens, one thing after the other.
import Dispatch
// KeeperInterface provides the names both sides agree on.
import KeeperInterface
// XPC provides the connection to the app. It says nothing about threads; here everything is on one queue.
@preconcurrency import XPC
// os provides the log.
import os

/// Runs the keeper. macOS starts it when the app asks for something, and it ends by itself.
///
/// It has a queue of its own and doesn't use Swift's main actor. A service without windows gives its main thread away,
/// and macOS 14 then takes the main queue for a mistake and ends the program at the first message.
/// `Scripts/check-keeper.sh` makes sure that nothing of the kind is in the finished file.
public enum KeeperService {
    /// Where everything happens.
    private static let queue = DispatchQueue(label: KeeperInterface.service)
    /// How long it waits for another message before it ends. macOS starts a program again only after a pause if
    /// it ran for less than ten seconds.
    private static let patience: DispatchTimeInterval = .seconds(12)
    /// How many messages there were, to notice whether another one came. Only used on the queue.
    nonisolated(unsafe) private static var count = 0
    /// Where it notes that it turned somebody away. Nothing else is written down.
    private static let log = Logger(subsystem: KeeperInterface.service, category: "keeper")

    /// Waits for messages, for as long as they come.
    public static func run() -> Never {
        // The app connects, or somebody else.
        xpc_main { KeeperService.accept($0) }
    }

    /// Listens to somebody.
    /// - Parameter connection: The connection to them.
    private static func accept(_ connection: xpc_connection_t) {
        // macOS checks every message before we see it. Without that nobody gets in.
        guard xpc_connection_set_peer_code_signing_requirement(connection, KeeperInterface.callers) == 0 else {
            // Closed.
            return xpc_connection_cancel(connection)
        }
        // One after the other.
        xpc_connection_set_target_queue(connection, queue)
        // What comes in.
        xpc_connection_set_event_handler(connection) { event in receive(event, on: connection) }
        // Go.
        xpc_connection_activate(connection)
        // Even if nothing ever comes.
        queue.async { waitAWhile() }
    }

    /// Ends the keeper when nothing more comes for a while. The app holds no connection open, so nobody misses it.
    private static func waitAWhile() {
        // One more.
        count += 1
        // Which one that was.
        let latest = count
        // A little later.
        queue.asyncAfter(deadline: .now() + patience) {
            // Nothing came since. The app asks again if its message arrives in this very moment.
            if count == latest { exit(EXIT_SUCCESS) }
        }
    }

    /// Takes a message.
    /// - Parameters:
    ///   - event: The message, or why there won't be any more.
    ///   - connection: Where it came from.
    private static func receive(_ event: xpc_object_t, on connection: xpc_connection_t) {
        // Something was wrong with the connection.
        guard xpc_get_type(event) == XPC_TYPE_DICTIONARY else {
            // Somebody else tried. macOS 14 doesn't tell that apart.
            if #available(macOS 15, *), xpc_equal(event, XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT) {
                // Noted.
                log.notice("turned a program away")
            }
            // Usually the app is just done.
            return
        }
        // Not yet.
        waitAWhile()
        // Something to answer with. Messages that don't want an answer get none.
        guard let reply = xpc_dictionary_create_reply(event) else { return }
        // Who sent it: only the app, in a version that says which one it is. That's asked before anything else is
        // sent or received here, because macOS names the sender of the message that came last.
        guard let version = Caller.version(of: event) else {
            // Noted.
            log.notice("turned a program away")
            // No answer at all.
            return xpc_connection_cancel(connection)
        }
        // The real keychain.
        let keeper = Keeper(shelf: KeychainShelf())
        // Done.
        answer(event, with: reply, from: keeper, to: version) { fetch(from: connection) }
        // Sent to whoever sent the message.
        xpc_connection_send_message(connection, reply)
    }

    /// Does what a message says and writes the result into its answer.
    /// - Parameters:
    ///   - message: The message.
    ///   - reply: The answer.
    ///   - keeper: Does it.
    ///   - version: The version of the app that asks.
    ///   - fetch: Gets the secret from the app.
    static func answer(
        _ message: xpc_object_t, with reply: xpc_object_t, from keeper: Keeper, to version: AppVersion,
        fetch: () -> [UInt8]?
    ) {
        // How it went.
        var status = KeeperInterface.Status.misunderstood
        // Which secret.
        if let place = place(in: message) {
            // What to do.
            switch text(KeeperInterface.Key.task, in: message) {
            // Read.
            case KeeperInterface.Task.read:
                // Looked up.
                let result = keeper.read(place, for: version)
                // How it went.
                status = result.status
                // The secret, if there's one.
                if let secret = result.secret {
                    // Copied into the answer.
                    xpc_dictionary_set_data(reply, KeeperInterface.Key.secret, secret, secret.count)
                }
            // Write.
            case KeeperInterface.Task.write: status = keeper.write(place, for: version, fetch: fetch)
            // Anything else.
            default: break
            }
        }
        // For the app.
        xpc_dictionary_set_int64(reply, KeeperInterface.Key.status, status)
    }

    /// Asks the app for the secret that's to be stored.
    /// - Parameter connection: The connection to the app.
    /// - Returns: Nil when it doesn't come.
    private static func fetch(from connection: xpc_connection_t) -> [UInt8]? {
        // The question.
        let question = xpc_dictionary_create(nil, nil, 0)
        // Give it to me.
        xpc_dictionary_set_string(question, KeeperInterface.Key.task, KeeperInterface.Task.give)
        // It comes right back; if the app ended, so does this.
        return secret(in: xpc_connection_send_message_with_reply_sync(connection, question))
    }

    /// Reads which secret a message is about.
    /// - Parameter message: The message.
    /// - Returns: Nil when it doesn't say.
    private static func place(in message: xpc_object_t) -> ShelfPlace? {
        // Without a service the Keychain would look at other programs' items too.
        guard let service = text(KeeperInterface.Key.service, in: message), !service.isEmpty,
            let account = text(KeeperInterface.Key.account, in: message), !account.isEmpty
        else { return nil }
        // The rest is optional.
        return ShelfPlace(
            service: service, account: account, label: text(KeeperInterface.Key.label, in: message),
            keychain: text(KeeperInterface.Key.keychain, in: message))
    }

    /// Reads a text from a message.
    /// - Parameters:
    ///   - key: Its name.
    ///   - message: The message.
    private static func text(_ key: String, in message: xpc_object_t) -> String? {
        // Copied, if it's there.
        xpc_dictionary_get_string(message, key).map { String(cString: $0) }
    }

    /// Reads the secret from a message.
    /// - Parameter message: The message, or an error.
    static func secret(in message: xpc_object_t) -> [UInt8]? {
        // Not an error.
        guard xpc_get_type(message) == XPC_TYPE_DICTIONARY else { return nil }
        // Its length.
        var length = 0
        // Its place in the message.
        guard let start = xpc_dictionary_get_data(message, KeeperInterface.Key.secret, &length) else { return nil }
        // Copied.
        return Array(UnsafeRawBufferPointer(start: start, count: length))
    }
}
