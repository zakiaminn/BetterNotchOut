// Foundation provides JSON and data.
import Foundation
// Network listens for programs.
import Network
// NotchKit provides the rate limit.
import NotchKit

/// Listens on 127.0.0.1 for programs on this Mac (NOTI-09): one JSON object per line, one line back.
///
/// Nothing can reach it from the network: the socket is bound to the loopback address, and a
/// connection from anywhere else is dropped. Every line needs the token; the first line that isn't a
/// request, like the start of a web page's HTTP request, ends the connection.
actor LocalAPIServer {
    /// What a program may use up.
    struct Limits: Sendable {
        /// The longest line, in bytes: the longest message with every character escaped fits.
        var line = 16_384
        /// Open connections at once.
        var connections = 8
        /// How long a connection may be silent.
        var silence: Duration = .seconds(30)
        /// Requests at once, and each second after that.
        var requests = (burst: 20, perSecond: 5.0)
        /// Wrong tokens at once, and each second after that.
        var wrongTokens = (burst: 5, perSecond: 0.1)
    }

    /// The port asked for; 0 for any free one, in tests.
    private let requestedPort: UInt16
    /// The secret.
    private let token: String
    /// What a program may use up.
    private let limits: Limits
    /// Does what a request asks for.
    private let handle: @Sendable (LocalAPIRequest) async -> LocalAPIReply
    /// Called when the listener stops by itself.
    private let onFailure: @Sendable () -> Void
    /// Everything of ours runs here.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.localapi", qos: .utility)
    /// The listener, while running.
    private var listener: NWListener?
    /// Open connections.
    private var connections: [UUID: NWConnection] = [:]
    /// Requests with the right token.
    private var requests: RateLimit
    /// Requests without it.
    private var wrongTokens: RateLimit

    /// Creates a server; nothing listens until `start()`.
    /// - Parameters:
    ///   - port: The port.
    ///   - token: The secret.
    ///   - limits: What a program may use up.
    ///   - onFailure: Called when the listener stops by itself.
    ///   - handle: Does what a request asks for.
    init(
        port: UInt16, token: String, limits: Limits = Limits(), onFailure: @escaping @Sendable () -> Void = {},
        handle: @escaping @Sendable (LocalAPIRequest) async -> LocalAPIReply
    ) {
        // Kept.
        requestedPort = port
        // Kept.
        self.token = token
        // Kept.
        self.limits = limits
        // Kept.
        self.onFailure = onFailure
        // Kept.
        self.handle = handle
        // Full.
        requests = RateLimit(burst: limits.requests.burst, perSecond: limits.requests.perSecond)
        // Full.
        wrongTokens = RateLimit(burst: limits.wrongTokens.burst, perSecond: limits.wrongTokens.perSecond)
    }

    /// Starts listening.
    /// - Returns: The port.
    func start() async throws -> UInt16 {
        // Plain TCP: it never leaves this Mac.
        let parameters = NWParameters.tcp
        // This address and no other; a listener without it would take connections from the network.
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: requestedPort) ?? .any)
        // Nor through another interface.
        parameters.requiredInterfaceType = .loopback
        // The port can be used again right after a restart.
        parameters.allowLocalEndpointReuse = true
        // The listener.
        let listener = try NWListener(using: parameters)
        // Each program.
        listener.newConnectionHandler = { [weak self] connection in
            // On the actor, or dropped when the server is gone: nobody else would close it.
            Task { if let self { await self.accept(connection) } else { connection.cancel() } }
        }
        // Its states, one after the other.
        let (states, report) = AsyncStream.makeStream(of: NWListener.State.self)
        // Told.
        listener.stateUpdateHandler = { [onFailure] state in
            // To whoever waits below.
            report.yield(state)
            // Nobody waits any more later on; it's for the settings page then.
            if case .failed = state { onFailure() }
        }
        // Kept, so a stop meanwhile reaches it.
        self.listener = listener
        // Go.
        listener.start(queue: queue)
        // Until it listens or can't.
        for await state in states {
            // Which.
            switch state {
            // It listens.
            case .ready: return listener.port?.rawValue ?? requestedPort
            // Most likely the port is taken.
            case .failed(let error), .waiting(let error):
                // Nothing left behind.
                await stop()
                // Why.
                throw error
            // Stopped meanwhile.
            case .cancelled: throw CancellationError()
            // On its way.
            default: continue
            }
        }
        // Stopped meanwhile.
        throw CancellationError()
    }

    /// Stops listening and drops every connection. The port is closed when this returns, so nothing
    /// can still get in with a token that was just replaced.
    func stop() async {
        // Nobody old.
        for connection in connections.values { connection.cancel() }
        // Forgotten.
        connections = [:]
        // Once.
        guard let listener else { return }
        // From here on, connections that are on their way are dropped too.
        self.listener = nil
        // macOS closes the port a moment later and then says so.
        let (closing, report) = AsyncStream.makeStream(of: Void.self)
        // Told.
        listener.stateUpdateHandler = { state in
            // Closed.
            if case .cancelled = state { report.finish() }
        }
        // Nobody new.
        listener.cancel()
        // Quitting must not hang on it.
        let patience = Task {
            // Far longer than it takes.
            try await Task.sleep(for: .seconds(2))
            // Enough.
            report.finish()
        }
        // Until then.
        for await _ in closing {}
        // It was quicker.
        patience.cancel()
    }

    /// How many programs are connected.
    var connectionCount: Int {
        // Open ones.
        connections.count
    }

    /// Whether an address is this Mac's own loopback.
    /// - Parameter endpoint: Where a connection comes from.
    static func isLocal(_ endpoint: NWEndpoint) -> Bool {
        // By address only; a name proves nothing.
        switch endpoint {
        // 127.0.0.1.
        case .hostPort(host: .ipv4(let address), port: _): address.isLoopback
        // Everything else.
        default: false
        }
    }

    /// Serves a new connection.
    /// - Parameter connection: The connection.
    private func accept(_ connection: NWConnection) {
        // Running, from here, and not too many.
        guard listener != nil, Self.isLocal(connection.endpoint), connections.count < limits.connections else {
            // Dropped without a word.
            return connection.cancel()
        }
        // A key.
        let id = UUID()
        // Kept.
        connections[id] = connection
        // Go.
        connection.start(queue: queue)
        // Until it ends.
        Task {
            // Line by line.
            await serve(connection)
            // Closed.
            connection.cancel()
            // Forgotten.
            connections[id] = nil
        }
    }

    /// Answers a connection's lines until it ends or breaks a rule.
    /// - Parameter connection: The connection.
    private func serve(_ connection: NWConnection) async {
        // What came without a line break yet.
        var rest = Data()
        // Whatever comes.
        while let data = await receive(from: connection) {
            // More of it.
            rest.append(data)
            // Each whole line.
            while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                // Without the break.
                let line = Data(rest[rest.startIndex..<end])
                // The remainder, counted from zero again.
                rest = Data(rest[rest.index(after: end)...])
                // Too long, or answered.
                let (reply, isOver) = line.count > limits.line ? (.failed("line too long"), true) : await answer(line)
                // Back; without a reply there is nothing to say.
                if let reply { await send(reply.line, to: connection) }
                // A rule was broken.
                if isOver { return }
            }
            // An endless line.
            if rest.count > limits.line {
                return await send(LocalAPIReply.failed("line too long").line, to: connection)
            }
        }
    }

    /// Answers one line.
    /// - Parameter line: The line.
    /// - Returns: The reply, if any, and whether the connection ends with it.
    func answer(_ line: Data) async -> (reply: LocalAPIReply?, isOver: Bool) {
        // The token comes first: without it, nothing says what else was wrong with the request.
        guard let key = try? JSONDecoder().decode(LocalAPIKey.self, from: line),
            LocalAPIToken.matches(key.token, token)
        else {
            // Said a few times; someone who guesses gets silence.
            return (wrongTokens.take() ? .failed("wrong or missing token") : nil, true)
        }
        // Not too many.
        guard requests.take() else { return (.failed("too many requests"), false) }
        // The request.
        guard let request = try? JSONDecoder().decode(LocalAPIRequest.self, from: line) else {
            // The token was right, so it's worth saying.
            return (.failed("unknown command or wrong field"), false)
        }
        // Done.
        return (await handle(request), false)
    }

    /// The next bytes, or nil when the connection ended or was silent for too long.
    /// - Parameter connection: The connection.
    private func receive(from connection: NWConnection) async -> Data? {
        // Ends a silent one, which also ends the wait below.
        let silence = Task { [limits] in
            // That long.
            try await Task.sleep(for: limits.silence)
            // Dropped.
            connection.cancel()
        }
        // Something came, or it's over.
        defer { silence.cancel() }
        // Once.
        return await withCheckedContinuation { continuation in
            // At most a line at a time.
            connection.receive(minimumIncompleteLength: 1, maximumLength: limits.line) { data, _, isComplete, error in
                // Nothing more comes after an end or an error.
                continuation.resume(returning: error != nil || (data == nil && isComplete) ? nil : data ?? Data())
            }
        }
    }

    /// Sends bytes and waits until they're out.
    /// - Parameters:
    ///   - data: The bytes.
    ///   - connection: The connection.
    private func send(_ data: Data, to connection: NWConnection) async {
        // Once.
        await withCheckedContinuation { continuation in
            // Whether it arrived is the program's concern.
            connection.send(content: data, completion: .contentProcessed { _ in continuation.resume() })
        }
    }
}
