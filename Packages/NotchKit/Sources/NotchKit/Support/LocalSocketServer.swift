// Darwin provides sockets.
import Darwin
// Foundation provides Data, URL and Dispatch.
import Foundation

/// One program that connected and sent its message. It can be answered once, and says when the program
/// hangs up first.
public final class LocalSocketConnection: @unchecked Sendable {
    /// What the program sent.
    public private(set) var message = Data()
    /// The server's queue; everything below happens on it.
    private let queue: DispatchQueue
    /// The socket; -1 once closed.
    private var descriptor: Int32
    /// Tells when there's something to read.
    private var source: DispatchSourceRead?
    /// What came in and isn't a message yet.
    private var buffer = Data()
    /// The length the program announced.
    private var expected: Int?
    /// Whether the message is complete.
    private(set) var isComplete = false
    /// Whether an answer may be written: not to someone who was gone before we looked.
    private let canAnswer: Bool
    /// The longest message.
    private let largest: Int
    /// Called once the message is complete.
    private let onMessage: @Sendable (LocalSocketConnection) -> Void
    /// Called when the socket is closed, by either side.
    private let onClose: @Sendable (LocalSocketConnection) -> Void
    /// Called when the program hangs up before it was answered.
    private var hangUpHandler: (@Sendable () -> Void)?
    /// Whether the program hung up.
    private var hungUp = false

    /// Wraps an accepted socket.
    /// - Parameters:
    ///   - descriptor: The socket; closed by us.
    ///   - canAnswer: Whether an answer may be written.
    ///   - largest: The longest message.
    ///   - queue: The server's queue.
    ///   - onMessage: Called once the message is complete.
    ///   - onClose: Called when the socket is closed.
    init(
        descriptor: Int32, canAnswer: Bool, largest: Int, queue: DispatchQueue,
        onMessage: @escaping @Sendable (LocalSocketConnection) -> Void,
        onClose: @escaping @Sendable (LocalSocketConnection) -> Void
    ) {
        // Kept.
        self.descriptor = descriptor
        // Kept.
        self.canAnswer = canAnswer
        // Kept.
        self.largest = largest
        // Kept.
        self.queue = queue
        // Kept.
        self.onMessage = onMessage
        // Kept.
        self.onClose = onClose
    }

    /// Starts reading. On the server's queue.
    func start() {
        // Woken when bytes arrive or the other side goes.
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        // Read them.
        source.setEventHandler { [weak self] in self?.read() }
        // The socket is closed only when nobody looks at it any more.
        source.setCancelHandler { [descriptor] in Darwin.close(descriptor) }
        // Kept.
        self.source = source
        // Go.
        source.resume()
    }

    /// Sends the answer and hangs up. Only the first call counts.
    /// - Parameter answer: One line, or nil to hang up without an answer.
    public func reply(_ answer: Data? = nil) {
        // In turn.
        queue.async { [self] in
            // Answered or gone already.
            guard descriptor >= 0 else { return }
            // The answer, as one line.
            if let answer, canAnswer { write(answer + Data("\n".utf8)) }
            // That's all.
            close()
        }
    }

    /// Calls back when the program hangs up before it's answered; at once if it already did.
    /// - Parameter handler: The callback, on the server's queue.
    public func onHangUp(_ handler: @escaping @Sendable () -> Void) {
        // In turn.
        queue.async { [self] in
            // Too late to wait for it.
            if hungUp { return handler() }
            // Already answered: nothing to say any more.
            if descriptor >= 0 { hangUpHandler = handler }
        }
    }

    /// Closes the socket. On the server's queue.
    func close() {
        // Once.
        guard descriptor >= 0 else { return }
        // Not ours any more; the source closes it.
        descriptor = -1
        // Nobody looks at it any more.
        source?.cancel()
        // Forgotten.
        source = nil
        // Whatever it held on to.
        hangUpHandler = nil
        // The server forgets us.
        onClose(self)
    }

    /// Reads what arrived.
    private func read() {
        // A good piece at a time.
        var chunk = [UInt8](repeating: 0, count: 65_536)
        // Read.
        let count = Darwin.read(descriptor, &chunk, chunk.count)
        // Nothing right now.
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        // The other side is gone.
        guard count > 0 else {
            // Whether someone waits to hear it.
            let handler = isComplete ? hangUpHandler : nil
            // Noted, for whoever asks later.
            hungUp = true
            // Closed.
            close()
            // Told.
            handler?()
            // Done.
            return
        }
        // One message is all there is; more would be a program that does something else.
        guard !isComplete else { return close() }
        // Added.
        buffer.append(contentsOf: chunk[0..<count])
        // Maybe it's all there.
        parse()
    }

    /// Looks whether the message is complete: a line `BNO1 <bytes>`, then that many bytes.
    private func parse() {
        // The length comes first.
        if expected == nil {
            // Up to the first line break.
            guard let end = buffer.firstIndex(of: UInt8(ascii: "\n")) else {
                // No program of ours starts with a long line.
                if buffer.count > 64 { close() }
                // Wait for more.
                return
            }
            // The line.
            let words = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self).split(separator: " ")
            // Ours, with a length that's allowed.
            guard words.count == 2, words[0] == "BNO1", let length = Int(words[1]), (0...largest).contains(length)
            else { return close() }
            // Remembered.
            expected = length
            // The rest is the message.
            buffer = Data(buffer[buffer.index(after: end)...])
        }
        // Not all of it yet.
        guard let expected, buffer.count >= expected else { return }
        // Longer than announced.
        guard buffer.count == expected else { return close() }
        // There it is.
        message = buffer
        // Not needed twice.
        buffer = Data()
        // Done reading.
        isComplete = true
        // Handed over.
        onMessage(self)
    }

    /// Writes everything, or gives up if the other side is gone.
    /// - Parameter data: What to write.
    private func write(_ data: Data) {
        // Answers are short and fit the socket's buffer, so this never waits long.
        _ = fcntl(descriptor, F_SETFL, 0)
        // As bytes.
        data.withUnsafeBytes { bytes in
            // How much went out.
            var sent = 0
            // Until all did.
            while sent < bytes.count {
                // The rest.
                let count = Darwin.write(descriptor, bytes.baseAddress?.advanced(by: sent), bytes.count - sent)
                // Interrupted: again.
                if count < 0, errno == EINTR { continue }
                // Gone.
                guard count > 0 else { return }
                // On.
                sent += count
            }
        }
    }
}

/// Listens on a Unix socket for small programs of ours that run as the same user, like a hook in a shell.
///
/// Unlike a port, a Unix socket is a file: only the user's own programs can open it, and neither a web
/// page nor another computer can. Each connection carries one message, `BNO1 <bytes>` on a line of its
/// own and then that many bytes, and may get one line back.
public final class LocalSocketServer: @unchecked Sendable {
    /// Why it can't listen.
    public enum Problem: Error, Equatable {
        /// The path is longer than macOS allows for a socket.
        case pathTooLong
        /// Another copy of the app listens there.
        case inUse
        /// macOS said no.
        case system(Int32)
    }

    /// What programs may use up.
    public struct Limits: Sendable {
        /// The longest message, in bytes.
        public var message: Int
        /// Open connections at once.
        public var connections: Int
        /// How long a program may take to send its message.
        public var patience: Duration

        /// Sets the limits.
        /// - Parameters:
        ///   - message: The longest message, in bytes.
        ///   - connections: Open connections at once.
        ///   - patience: How long a program may take to send its message.
        public init(message: Int = 4 * 1024 * 1024, connections: Int = 32, patience: Duration = .seconds(5)) {
            // Kept.
            self.message = message
            // Kept.
            self.connections = connections
            // Kept.
            self.patience = patience
        }
    }

    /// The socket's file.
    public let path: URL
    /// What programs may use up.
    private let limits: Limits
    /// Gets each message.
    private let onMessage: @Sendable (LocalSocketConnection) -> Void
    /// Everything happens here.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.socket", qos: .userInitiated)
    /// Tells when someone connects.
    private var listener: DispatchSourceRead?
    /// Everyone connected.
    private var connections: [ObjectIdentifier: LocalSocketConnection] = [:]

    /// Creates a server; nothing listens until `start()`.
    /// - Parameters:
    ///   - path: The socket's file, in a folder of its own.
    ///   - limits: What programs may use up.
    ///   - onMessage: Gets each message, on the server's queue.
    public init(
        path: URL, limits: Limits = Limits(), onMessage: @escaping @Sendable (LocalSocketConnection) -> Void
    ) {
        // Kept.
        self.path = path
        // Kept.
        self.limits = limits
        // Kept.
        self.onMessage = onMessage
    }

    /// Starts listening. Its folder is made private to the user.
    public func start() throws {
        // The address.
        var address = try Self.address(of: path)
        // Only the user looks into the folder.
        try ConfigFileEditor.makePrivateFolder(path.deletingLastPathComponent())
        // A file left behind by a crash is in the way, a running copy isn't.
        if FileManager.default.fileExists(atPath: path.path) {
            // Someone answers there.
            if Self.answers(at: address) { throw Problem.inUse }
            // Nobody does.
            unlink(path.path)
        }
        // The socket.
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        // No sockets left.
        guard descriptor >= 0 else { throw Problem.system(errno) }
        // Programs we start don't get it.
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        // Never waits.
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        // At its path.
        let bound = Self.withPointer(to: &address) { bind(descriptor, $0, $1) }
        // For the user alone, before anyone can connect.
        guard bound == 0, chmod(path.path, 0o600) == 0, listen(descriptor, 16) == 0 else {
            // Why.
            let code = errno
            // Not left open.
            Darwin.close(descriptor)
            // Said.
            throw Problem.system(code)
        }
        // Woken when someone connects.
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        // Let them in.
        source.setEventHandler { [weak self] in self?.accept(on: descriptor) }
        // Closed only when nobody looks at it any more.
        source.setCancelHandler { Darwin.close(descriptor) }
        // Kept.
        queue.sync { listener = source }
        // Go.
        source.resume()
    }

    /// Stops listening and hangs up on everyone, without answers. Never call it from the server's queue.
    public func stop() {
        // In turn, and done when this returns.
        queue.sync {
            // Once.
            guard let listener else { return }
            // Nobody new.
            listener.cancel()
            // Forgotten.
            self.listener = nil
            // The file goes too: programs then see at once that nobody is there.
            unlink(path.path)
            // Nobody old; closing takes them out of the list.
            for connection in Array(connections.values) { connection.close() }
        }
    }

    /// Lets everyone in who is waiting.
    /// - Parameter descriptor: The listening socket.
    private func accept(on descriptor: Int32) {
        // Until nobody waits any more.
        while true {
            // The next one.
            let client = Darwin.accept(descriptor, nil, nil)
            // That's all.
            guard client >= 0 else { return }
            // Another user's program, or too many at once.
            guard Self.isSameUser(client), connections.count < limits.connections else {
                // Not let in.
                Darwin.close(client)
                // The next one.
                continue
            }
            // Programs we start don't get it.
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            // Reading never waits.
            _ = fcntl(client, F_SETFL, O_NONBLOCK)
            // Writing to someone who's gone is an error, not the end of the app.
            var on: Int32 = 1
            // Set; that fails if it's gone already. What it sent still counts, but it can't be answered.
            let canAnswer =
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
            // Wrapped.
            let connection = LocalSocketConnection(
                descriptor: client, canAnswer: canAnswer, largest: limits.message, queue: queue,
                onMessage: onMessage,
                onClose: { [weak self] in self?.connections[ObjectIdentifier($0)] = nil })
            // Kept until it closes.
            connections[ObjectIdentifier(connection)] = connection
            // Go.
            connection.start()
            // Someone who says nothing doesn't stay.
            queue.asyncAfter(deadline: .now() + limits.patience.timeInterval) { [weak connection] in
                // Unless the message is there.
                if let connection, !connection.isComplete { connection.close() }
            }
        }
    }

    // MARK: Addresses

    /// Whether a program can listen at a path.
    /// - Parameter path: The path.
    public static func fits(_ path: URL) -> Bool {
        // It has an address.
        (try? address(of: path)) != nil
    }

    /// Whether the program at the other end runs as the same user.
    /// - Parameter descriptor: The connected socket.
    private static func isSameUser(_ descriptor: Int32) -> Bool {
        // Its user.
        var user = uid_t.max
        // Its group.
        var group = gid_t.max
        // As macOS knows it, not as the program says.
        return getpeereid(descriptor, &user, &group) == 0 && user == geteuid()
    }

    /// The socket address for a path.
    /// - Parameter path: The path.
    static func address(of path: URL) throws -> sockaddr_un {
        // Empty.
        var address = sockaddr_un()
        // Unix.
        address.sun_family = sa_family_t(AF_UNIX)
        // The path as bytes, with the zero at the end.
        let bytes = Array(path.path.utf8CString)
        // There's little room for it.
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Problem.pathTooLong }
        // Copied in.
        withUnsafeMutableBytes(of: &address.sun_path) { room in
            // Byte for byte.
            bytes.withUnsafeBytes { room.copyMemory(from: $0) }
        }
        // Its size.
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        // Ready.
        return address
    }

    /// Hands an address to a C function.
    /// - Parameters:
    ///   - address: The address.
    ///   - body: Gets the pointer and the size.
    private static func withPointer(
        to address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32
    ) -> Int32 {
        // As the general kind of address.
        withUnsafePointer(to: &address) { pointer in
            // The same bytes.
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                // With its size.
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// Whether someone listens at an address.
    /// - Parameter address: The address.
    private static func answers(at address: sockaddr_un) -> Bool {
        // A socket to try with.
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        // No sockets left: nobody can say.
        guard descriptor >= 0 else { return false }
        // Closed again.
        defer { Darwin.close(descriptor) }
        // A copy to point at.
        var address = address
        // It takes the connection.
        return withPointer(to: &address) { connect(descriptor, $0, $1) } == 0
    }
}
