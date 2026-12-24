// Darwin provides sockets for the other side.
import Darwin
// Foundation provides files.
import Foundation
// Swift Testing.
import Testing

// The code under test.
@testable import NotchKit

/// The Unix socket small programs of ours talk through.
@Suite struct LocalSocketTests {
    /// The messages that arrived.
    private actor Inbox {
        /// Each connection, oldest first.
        var connections: [LocalSocketConnection] = []
        /// Adds one.
        func add(_ connection: LocalSocketConnection) { connections.append(connection) }
        /// Waits for a number of them.
        /// - Parameter count: How many.
        func wait(for count: Int) async -> [LocalSocketConnection] {
            // A few seconds at most.
            for _ in 0..<500 where connections.count < count { try? await Task.sleep(for: .milliseconds(10)) }
            // Whatever came.
            return connections
        }
    }

    /// A short path: macOS allows 103 characters.
    private static func path() -> URL {
        // One folder per test.
        FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID().uuidString.prefix(8))/sock")
    }

    /// Connects like a program would.
    /// - Parameter path: The socket's file.
    /// - Returns: The socket, or nil if nobody listens.
    private static func connectTo(_ path: URL) throws -> Int32? {
        // The address.
        var address = try LocalSocketServer.address(of: path)
        // The socket.
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        // Writing after the server hung up is an error, not a signal that would end the whole test run.
        var on: Int32 = 1
        // Set.
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Connected.
        let result = withUnsafePointer(to: &address) { pointer in
            // As the general kind of address.
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                // With its size.
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        // Someone is there.
        if result == 0 { return descriptor }
        // Nobody is.
        close(descriptor)
        // Said.
        return nil
    }

    /// Sends bytes.
    private static func send(_ text: String, to descriptor: Int32) {
        // As they are.
        _ = text.withCString { Darwin.write(descriptor, $0, strlen($0)) }
    }

    /// Reads until the server hangs up.
    private static func readAll(_ descriptor: Int32) async -> String {
        // Off this thread.
        await Task.detached {
            // Everything.
            String(
                decoding: FileHandle(fileDescriptor: descriptor, closeOnDealloc: true).readDataToEndOfFile(),
                as: UTF8.self)
        }.value
    }

    /// A message arrives whole even in pieces, and the answer comes back as one line.
    @Test func carriesMessages() async throws {
        // Collected.
        let inbox = Inbox()
        // Listening.
        let server = LocalSocketServer(path: Self.path()) { connection in Task { await inbox.add(connection) } }
        // Go.
        try server.start()
        // Closed at the end.
        defer { server.stop() }
        // Someone connects.
        let client = try #require(try Self.connectTo(server.path))
        // In three pieces, with a line break in the message.
        for piece in ["BNO1 1", "1\nhello\n", "world"] {
            // Sent.
            Self.send(piece, to: client)
            // A moment later.
            try await Task.sleep(for: .milliseconds(20))
        }
        // It arrived.
        let connection = try #require(await inbox.wait(for: 1).first)
        // Whole.
        #expect(connection.message == Data("hello\nworld".utf8))
        // Answered.
        connection.reply(Data("yes".utf8))
        // Only the first answer counts.
        connection.reply(Data("no".utf8))
        // One line, then the end.
        #expect(await Self.readAll(client) == "yes\n")
    }

    /// Shells don't wait: they send and go, maybe before the app has even looked.
    @Test func hearsThoseWhoAreGone() async throws {
        // Collected.
        let inbox = Inbox()
        // Listening, but slow with the first message.
        let server = LocalSocketServer(path: Self.path()) { connection in
            // Busy, so that the others come and go meanwhile.
            if connection.message == Data("0".utf8) { usleep(200_000) }
            // Kept.
            Task { await inbox.add(connection) }
        }
        // Go.
        try server.start()
        // Closed at the end.
        defer { server.stop() }
        // One after the other.
        for number in 0..<8 {
            // Someone connects.
            let client = try #require(try Self.connectTo(server.path))
            // Its message.
            Self.send("BNO1 1\n\(number)", to: client)
            // Gone.
            close(client)
        }
        // All of them were heard.
        let all = await inbox.wait(for: 8)
        // Each one.
        #expect(Set(all.map { String(decoding: $0.message, as: UTF8.self) }) == Set((0..<8).map(String.init)))
        // Answering nobody is harmless.
        for connection in all { connection.reply(Data("yes".utf8)) }
        // Time for it.
        try await Task.sleep(for: .milliseconds(50))
    }

    /// Nothing is said when nobody answers, and a program that goes first is noticed.
    @Test func noticesHangUps() async throws {
        // Collected.
        let inbox = Inbox()
        // Listening.
        let server = LocalSocketServer(path: Self.path()) { connection in Task { await inbox.add(connection) } }
        // Go.
        try server.start()
        // Closed at the end.
        defer { server.stop() }
        // Two programs.
        let first = try #require(try Self.connectTo(server.path))
        // The other one.
        let second = try #require(try Self.connectTo(server.path))
        // Its message.
        Self.send("BNO1 1\na", to: first)
        // Arrived.
        let one = try #require(await inbox.wait(for: 1).first)
        // No answer.
        one.reply()
        // Just the end.
        #expect(await Self.readAll(first) == "")
        // The other message.
        Self.send("BNO1 1\nb", to: second)
        // Arrived.
        let two = try #require(await inbox.wait(for: 2).last)
        // It goes.
        close(second)
        // We hear about it, whether we asked before or after.
        await withCheckedContinuation { done in two.onHangUp { done.resume() } }
        // Asking again answers at once.
        await withCheckedContinuation { done in two.onHangUp { done.resume() } }
    }

    /// The socket and its folder are the user's alone, and nothing is left when it stops.
    @Test func socketIsPrivate() throws {
        // Listening.
        let server = LocalSocketServer(path: Self.path()) { _ in }
        // Go.
        try server.start()
        // The permissions of a file.
        func mode(_ url: URL) throws -> Int? {
            // As a number.
            try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        }
        // Only the user.
        #expect(try mode(server.path) == 0o600 && mode(server.path.deletingLastPathComponent()) == 0o700)
        // A second copy stays out.
        #expect(throws: LocalSocketServer.Problem.inUse) { try LocalSocketServer(path: server.path) { _ in }.start() }
        // Stopped.
        server.stop()
        // No file, nobody there.
        #expect(try !FileManager.default.fileExists(atPath: server.path.path) && Self.connectTo(server.path) == nil)
        // A file left by a crash is no obstacle.
        try Data().write(to: server.path)
        // Go again.
        try server.start()
        // There.
        let client = try #require(try Self.connectTo(server.path))
        // Closed.
        close(client)
        // Stopped.
        server.stop()
    }

    /// What isn't a message of ours, is too long or takes too long is cut off.
    @Test func cutsStrangersOff() async throws {
        // Collected.
        let inbox = Inbox()
        // Little patience.
        let limits = LocalSocketServer.Limits(message: 10, connections: 1, patience: .milliseconds(300))
        // Listening.
        let server = LocalSocketServer(path: Self.path(), limits: limits) { connection in
            // Collected.
            Task { await inbox.add(connection) }
        }
        // Go.
        try server.start()
        // Closed at the end.
        defer { server.stop() }
        // A web page's request, a long message, more than announced, a wrong length, and silence.
        for text in ["GET / HTTP/1.1\r\n\r\n", "BNO1 11\n", "BNO1 2\nabc", "BNO1 -1\n", "BNO1 5\nab"] {
            // Someone connects.
            let client = try #require(try Self.connectTo(server.path))
            // Says it.
            Self.send(text, to: client)
            // Cut off without a word.
            #expect(await Self.readAll(client) == "", "\(text)")
        }
        // Someone stays.
        let staying = try #require(try Self.connectTo(server.path))
        // Properly.
        Self.send("BNO1 1\na", to: staying)
        // Let in.
        #expect(await inbox.wait(for: 1).count == 1)
        // There's no room for another.
        let extra = try #require(try Self.connectTo(server.path))
        // Cut off at once.
        #expect(await Self.readAll(extra) == "")
        // Gone.
        close(staying)
        // A path that's too long is said, not cut.
        #expect(!LocalSocketServer.fits(URL(fileURLWithPath: "/" + String(repeating: "a", count: 103))))
        // One that fits.
        #expect(LocalSocketServer.fits(URL(fileURLWithPath: "/" + String(repeating: "a", count: 102))))
    }
}
