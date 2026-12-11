// Foundation provides FileManager, FileHandle and JSON coding.
import Foundation
// Network provides the TCP listener and the multicast group.
import Network
// OSLog provides Logger.
import OSLog

/// Receives files from nearby LocalSend devices with protocol v2 over plain HTTP (FILE-03).
///
/// Every request is put to the user (`decide`), one session at a time. Uploads must come from
/// the address that asked, with the session's per-file token, and may not be longer than the
/// size offered. Files land in a staging folder inside the shelf's own folder. The server only
/// runs while the setting is on.
actor LocalSendServer {
    /// An accepted transfer.
    struct Session {
        /// Its ID.
        var id: String
        /// The sender's address; uploads must come from it.
        var host: String
        /// The sender's name.
        var alias: String
        /// Where its files go.
        var folder: URL
        /// The files by ID.
        var entries: [String: Entry]
    }

    /// One file in a session.
    struct Entry {
        /// What was offered.
        var file: LocalSendFile
        /// The token the upload must carry.
        var token: String
        /// Whether it arrived.
        var isDone: Bool
    }

    /// Who we are.
    let device: LocalSendDevice
    /// Where received files are written.
    let staging: URL
    /// Listen only on this address (loopback in tests), or every interface when nil.
    private let bindHost: NWEndpoint.Host?
    /// The port asked for (0 for any).
    private let requestedPort: UInt16
    /// Asks the user whether to accept.
    private let decide: @Sendable (LocalSendOffer) async -> Bool
    /// Called for each received file with the sender's name.
    private let onReceived: @Sendable (URL, String) async -> Void
    /// Where to log (never file names or contents).
    private let logger: Logger
    /// The listener, while running.
    private var listener: NWListener?
    /// Open connections, kept alive until they close.
    private var connections: [ObjectIdentifier: LocalSendConnection] = [:]
    /// The active session.
    private var session: Session?
    /// Whether a request is waiting for the user.
    private var isDeciding = false
    /// Recent prepare requests, for rate limiting.
    private var recentRequests: [Date] = []
    /// The queue connections run on.
    let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.localsend", qos: .utility)
    /// The port actually listened on.
    private(set) var port: UInt16?

    /// Creates a server; nothing listens until `start()`.
    /// - Parameters:
    ///   - device: Our description.
    ///   - staging: Where files go.
    ///   - bindHost: Loopback in tests; nil for every interface.
    ///   - port: The port (0 for any free one).
    ///   - logger: Where to log.
    ///   - decide: Asks the user.
    ///   - onReceived: Gets each file.
    init(
        device: LocalSendDevice, staging: URL, bindHost: NWEndpoint.Host? = nil, port: UInt16 = LocalSend.port,
        logger: Logger, decide: @escaping @Sendable (LocalSendOffer) async -> Bool,
        onReceived: @escaping @Sendable (URL, String) async -> Void
    ) {
        // Keep everything.
        self.device = device
        // The folder.
        self.staging = staging
        // The address.
        self.bindHost = bindHost
        // The port.
        self.requestedPort = port
        // The log.
        self.logger = logger
        // The question.
        self.decide = decide
        // The delivery.
        self.onReceived = onReceived
    }

    /// Starts listening.
    /// - Returns: The port.
    @discardableResult
    func start() async throws -> UInt16 {
        // Already running.
        if let port { return port }
        // Plain TCP.
        let parameters = NWParameters.tcp
        // Restart quickly after a stop.
        parameters.allowLocalEndpointReuse = true
        // The port, or any.
        let nwPort = NWEndpoint.Port(rawValue: requestedPort) ?? .any
        // The listener.
        let listener: NWListener
        // Bound to one address.
        if let bindHost {
            // Only that address.
            parameters.requiredLocalEndpoint = .hostPort(host: bindHost, port: nwPort)
            // Listen.
            listener = try NWListener(using: parameters)
        } else {
            // Every interface.
            listener = try NWListener(using: parameters, on: nwPort)
        }
        // New connections.
        listener.newConnectionHandler = { [weak self] connection in
            // Hand to the actor.
            Task { await self?.accept(connection) }
        }
        // Wait until it's listening.
        let ready = ReadyGate()
        // State changes.
        listener.stateUpdateHandler = { state in
            // Per state.
            switch state {
            // Listening.
            case .ready: ready.open(with: nil)
            // Failed.
            case .failed(let error): ready.open(with: error)
            // Others: wait.
            default: break
            }
        }
        // Start on our queue.
        listener.start(queue: queue)
        // Wait.
        if let error = await ready.wait() {
            // Stop it.
            listener.cancel()
            // Report.
            throw error
        }
        // Keep it.
        self.listener = listener
        // The real port.
        let actual = listener.port?.rawValue ?? requestedPort
        // Remember.
        port = actual
        // Note it.
        logger.info("localsend listening on \(actual, privacy: .public)")
        // Done.
        return actual
    }

    /// Stops listening, closes connections and drops the session.
    func stop() {
        // The listener.
        listener?.cancel()
        // Forget it.
        listener = nil
        // No port.
        port = nil
        // Each connection.
        for connection in connections.values {
            // Close.
            connection.close()
        }
        // Forget them.
        connections = [:]
        // Drop the session and its partial files.
        cancelSession()
    }

    /// Starts serving a new connection.
    /// - Parameter connection: The connection.
    private func accept(_ connection: NWConnection) {
        // Stopped meanwhile.
        guard listener != nil else {
            // Refuse.
            connection.cancel()
            // Done.
            return
        }
        // Wrap it.
        let handler = LocalSendConnection(connection: connection, server: self, queue: queue)
        // Its key.
        let key = ObjectIdentifier(handler)
        // Keep it alive.
        connections[key] = handler
        // Forget it when it closes.
        handler.onClose = { [weak self] in
            // On the actor.
            Task { await self?.forget(key) }
        }
        // Go.
        handler.start()
    }

    /// Drops a closed connection.
    /// - Parameter key: Its key.
    private func forget(_ key: ObjectIdentifier) {
        // Remove.
        connections[key] = nil
    }

    /// Our info, for /info and /register.
    func info() -> LocalSendDevice {
        // Without the multicast flag.
        var info = device
        // Not an announcement.
        info.announce = nil
        // Done.
        return info
    }

    /// Handles POST prepare-upload: asks the user and opens a session.
    /// - Parameters:
    ///   - body: The JSON.
    ///   - host: The sender's address.
    func prepare(_ body: Data, from host: String) async -> HTTPResponse {
        // Rate limit: at most 10 requests a minute.
        let now = Date()
        // Drop old ones.
        recentRequests.removeAll { now.timeIntervalSince($0) > 60 }
        // Too many.
        guard recentRequests.count < 10 else { return HTTPResponse(status: 429) }
        // Count this one.
        recentRequests.append(now)
        // One transfer at a time.
        guard session == nil, !isDeciding else { return HTTPResponse(status: 409) }
        // Decode.
        guard let request = try? JSONDecoder().decode(LocalSendPrepareRequest.self, from: body),
            !request.files.isEmpty, request.files.count <= LocalSend.maxFiles,
            request.files.values.allSatisfy({ $0.size >= 0 })
        else { return HTTPResponse(status: 400) }
        // What to show.
        let offer = LocalSendOffer(
            alias: String(request.info.alias.prefix(60)), deviceModel: request.info.deviceModel,
            fileNames: request.files.values.map { LocalSend.safeFileName($0.fileName) }.sorted(),
            totalBytes: request.files.values.reduce(0) { $0 + $1.size })
        // Waiting for the user.
        isDeciding = true
        // Ask.
        let accepted = await decide(offer)
        // Done waiting.
        isDeciding = false
        // Declined.
        guard accepted else { return HTTPResponse(status: 403) }
        // Another session started meanwhile (can't happen while deciding, but stay safe).
        guard session == nil else { return HTTPResponse(status: 409) }
        // A folder for this session.
        let folder = staging.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        // Make it.
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            // Can't write.
            return HTTPResponse(status: 500)
        }
        // Tokens per file.
        var entries: [String: Entry] = [:]
        // Each file.
        for (id, file) in request.files {
            // A random token.
            entries[id] = Entry(file: file, token: UUID().uuidString, isDone: false)
        }
        // The session.
        let session = Session(
            id: UUID().uuidString, host: host, alias: offer.alias, folder: folder, entries: entries)
        // Keep it.
        self.session = session
        // Log counts only.
        logger.info("localsend accepted \(entries.count, privacy: .public) files")
        // The reply.
        return .json(LocalSendPrepareResponse(sessionId: session.id, files: entries.mapValues(\.token)))
    }

    /// Checks an upload's parameters and returns where to write it.
    /// - Parameters:
    ///   - query: sessionId, fileId and token.
    ///   - host: The sender's address.
    ///   - length: The body's declared length.
    /// - Returns: The file to write, or the status code to refuse with.
    func beginUpload(query: [String: String], from host: String, length: Int) -> Result<URL, UploadRefusal> {
        // The parameters.
        guard let sessionID = query["sessionId"], let fileID = query["fileId"], let token = query["token"] else {
            // Missing.
            return .failure(UploadRefusal(status: 400))
        }
        // The session.
        guard let session, session.id == sessionID else { return .failure(UploadRefusal(status: 403)) }
        // Same sender.
        guard session.host == host else { return .failure(UploadRefusal(status: 403)) }
        // The file and its token.
        guard let entry = session.entries[fileID], entry.token == token, !entry.isDone else {
            // Wrong or repeated.
            return .failure(UploadRefusal(status: 403))
        }
        // Not longer than offered.
        guard Int64(length) <= entry.file.size else { return .failure(UploadRefusal(status: 413)) }
        // A free, safe name in the session's folder.
        return .success(OutputLocation.unique(LocalSend.safeFileName(entry.file.fileName), in: session.folder))
    }

    /// Records a finished (or failed) upload and hands the file on.
    /// - Parameters:
    ///   - query: The upload's parameters.
    ///   - url: The written file.
    ///   - succeeded: Whether every byte arrived.
    func finishUpload(query: [String: String], url: URL, succeeded: Bool) async {
        // The session and file.
        guard var session, let sessionID = query["sessionId"], session.id == sessionID,
            let fileID = query["fileId"], session.entries[fileID] != nil
        else {
            // Stale: remove what was written.
            try? FileManager.default.removeItem(at: url)
            // Done.
            return
        }
        // Failed: remove the partial file.
        guard succeeded else {
            // Remove.
            try? FileManager.default.removeItem(at: url)
            // Done.
            return
        }
        // Mark it.
        session.entries[fileID]?.isDone = true
        // Store the change.
        self.session = session
        // Hand it on.
        await onReceived(url, session.alias)
        // All done: close the session.
        if self.session?.entries.values.allSatisfy(\.isDone) == true {
            // Forget it (the files stay).
            self.session = nil
            // Log.
            logger.info("localsend session finished")
        }
    }

    /// Handles POST cancel.
    /// - Parameter sessionID: The session.
    func cancel(sessionID: String?) {
        // Only the active one.
        guard let session, session.id == sessionID else { return }
        // Drop it.
        cancelSession()
    }

    /// Drops the session and removes files that didn't finish.
    private func cancelSession() {
        // Nothing open.
        guard let session else { return }
        // Forget it.
        self.session = nil
        // Nothing finished: remove the whole folder.
        if session.entries.values.allSatisfy({ !$0.isDone }) {
            // Remove.
            try? FileManager.default.removeItem(at: session.folder)
        }
    }
}

/// A refused upload's status code.
struct UploadRefusal: Error, Equatable {
    /// The HTTP status.
    var status: Int
}

/// Waits for a listener to become ready (or fail), once.
final class ReadyGate: @unchecked Sendable {
    /// Guards the state.
    private let lock = NSLock()
    /// The waiting continuation.
    private var continuation: CheckedContinuation<(any Error)?, Never>?
    /// The outcome, once known.
    private var outcome: (any Error)??

    /// Records the outcome (only the first counts).
    /// - Parameter error: nil when ready.
    func open(with error: (any Error)?) {
        // Under the lock.
        lock.lock()
        // Already decided.
        guard outcome == nil else {
            // Release.
            lock.unlock()
            // Done.
            return
        }
        // Record.
        outcome = .some(error)
        // The waiter.
        let waiter = continuation
        // Forget it.
        continuation = nil
        // Release before resuming.
        lock.unlock()
        // Wake it.
        waiter?.resume(returning: error)
    }

    /// Waits for the outcome.
    func wait() async -> (any Error)? {
        // Suspend until open() runs.
        await withCheckedContinuation { continuation in
            // Under the lock.
            lock.lock()
            // Already decided.
            if let outcome {
                // Release.
                lock.unlock()
                // Resume now.
                continuation.resume(returning: outcome)
            } else {
                // Wait.
                self.continuation = continuation
                // Release.
                lock.unlock()
            }
        }
    }
}

/// One HTTP connection: reads the request head, routes it, streams uploads to disk, replies once
/// and closes. Its state is only touched on the server's queue.
final class LocalSendConnection: @unchecked Sendable {
    /// The connection.
    private let connection: NWConnection
    /// The server.
    private weak var server: LocalSendServer?
    /// The queue everything runs on.
    private let queue: DispatchQueue
    /// Bytes read but not used yet.
    private var buffer = Data()
    /// The upload being received, if any.
    private var upload: Upload?

    /// An upload in progress.
    private struct Upload {
        /// The file.
        var url: URL
        /// Its handle.
        var handle: FileHandle
        /// The declared length.
        var length: Int
        /// The upload's parameters.
        var query: [String: String]
        /// Bytes written so far.
        var written = 0
    }
    /// Called once when closed.
    var onClose: (@Sendable () -> Void)?
    /// Whether it closed.
    private var isClosed = false
    /// The largest request head.
    private static let maxHead = 16 * 1024

    /// Wraps a connection.
    /// - Parameters:
    ///   - connection: The connection.
    ///   - server: The server.
    ///   - queue: The server's queue.
    init(connection: NWConnection, server: LocalSendServer, queue: DispatchQueue) {
        // Keep everything.
        self.connection = connection
        // The server.
        self.server = server
        // The queue.
        self.queue = queue
    }

    /// The sender's address.
    private var remoteHost: String {
        // From the endpoint.
        if case .hostPort(let host, _) = connection.endpoint {
            // Without an interface suffix.
            return "\(host)".split(separator: "%").first.map(String.init) ?? "\(host)"
        }
        // Unknown.
        return ""
    }

    /// Starts reading.
    func start() {
        // Close on failure.
        connection.stateUpdateHandler = { [weak self] state in
            // Failed or cancelled.
            switch state {
            // Gone.
            case .failed, .cancelled: self?.close()
            // Others.
            default: break
            }
        }
        // Start on the queue.
        connection.start(queue: queue)
        // Read the head.
        readHead()
    }

    /// Closes the connection once.
    func close() {
        // On the queue.
        queue.async { [self] in
            // Once.
            guard !isClosed else { return }
            // Closed now.
            isClosed = true
            // Cancel.
            connection.cancel()
            // Tell the server.
            onClose?()
        }
    }

    /// Reads until the blank line ending the head.
    private func readHead() {
        // Up to 64 KB at a time.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            // Gone.
            guard let self else { return }
            // Append.
            if let data { buffer.append(data) }
            // The end of the head.
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                // The head.
                let headData = buffer[..<range.lowerBound]
                // What follows.
                buffer = Data(buffer[range.upperBound...])
                // Parse.
                guard let head = HTTPRequestHead.parse(Data(headData)) else {
                    // Malformed.
                    respond(HTTPResponse(status: 400))
                    // Done.
                    return
                }
                // Route.
                route(head)
            } else if buffer.count > Self.maxHead || isComplete || error != nil {
                // Too big or closed early.
                respond(HTTPResponse(status: 400))
            } else {
                // More.
                readHead()
            }
        }
    }

    /// Routes a request.
    /// - Parameter head: The request head.
    private func route(_ head: HTTPRequestHead) {
        // The server.
        guard let server else { return close() }
        // Only the API.
        guard head.path.hasPrefix(LocalSend.apiPrefix) else { return respond(HTTPResponse(status: 404)) }
        // No chunked bodies.
        guard !head.isChunked else { return respond(HTTPResponse(status: 411)) }
        // The action.
        let action = String(head.path.dropFirst(LocalSend.apiPrefix.count))
        // The sender.
        let host = remoteHost
        // Per action.
        switch (head.method, action) {
        // Who are you.
        case ("GET", "info"), ("POST", "register"):
            // Reply with our info (a register body isn't needed).
            Task { [self] in respond(.json(await server.info())) }
        // An offer.
        case ("POST", "prepare-upload"):
            // Needs a length within limits.
            guard let length = head.contentLength, length <= LocalSend.maxJSONBytes else {
                // Refuse.
                return respond(HTTPResponse(status: 413))
            }
            // Read the JSON.
            readBody(length: length) { [self] body in
                // Ask the server.
                Task { [self] in respond(await server.prepare(body, from: host)) }
            }
        // A file.
        case ("POST", "upload"):
            // Needs a length.
            guard let length = head.contentLength else { return respond(HTTPResponse(status: 411)) }
            // Check it.
            Task { [self] in
                // Where to write, or why not.
                switch await server.beginUpload(query: head.query, from: host, length: length) {
                // Refused.
                case .failure(let refusal):
                    // Reply.
                    respond(HTTPResponse(status: refusal.status))
                // Accepted.
                case .success(let url):
                    // Stream on the queue.
                    queue.async { [self] in receiveFile(to: url, length: length, query: head.query) }
                }
            }
        // Cancel.
        case ("POST", "cancel"):
            // Tell the server.
            Task { [self] in
                // Drop the session.
                await server.cancel(sessionID: head.query["sessionId"])
                // OK.
                respond(HTTPResponse(status: 200))
            }
        // Anything else.
        default:
            // Not here.
            respond(HTTPResponse(status: 404))
        }
    }

    /// Reads a small body into memory.
    /// - Parameters:
    ///   - length: Its length.
    ///   - completion: Gets the bytes.
    private func readBody(length: Int, completion: @escaping @Sendable (Data) -> Void) {
        // Already have it.
        if buffer.count >= length {
            // Exactly the body.
            completion(Data(buffer.prefix(length)))
            // Done.
            return
        }
        // Read more.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            // Gone.
            guard let self else { return }
            // Append.
            if let data { buffer.append(data) }
            // Have it now.
            if buffer.count >= length {
                // Hand it over.
                completion(Data(buffer.prefix(length)))
            } else if isComplete || error != nil {
                // Closed early.
                respond(HTTPResponse(status: 400))
            } else {
                // More.
                readBody(length: length, completion: completion)
            }
        }
    }

    /// Streams an upload body to a file.
    /// - Parameters:
    ///   - url: The file.
    ///   - length: The body's length.
    ///   - query: The upload's parameters, for the server.
    private func receiveFile(to url: URL, length: Int, query: [String: String]) {
        // Create the file.
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
            let handle = try? FileHandle(forWritingTo: url)
        else { return respond(HTTPResponse(status: 500)) }
        // The upload's state.
        upload = Upload(url: url, handle: handle, length: length, query: query)
        // Bytes that came with the head.
        if !buffer.isEmpty {
            // Write them.
            guard writeUpload(buffer) else { return finishUpload(false) }
            // Used.
            buffer = Data()
        }
        // The rest.
        readUpload()
    }

    /// Reads the next chunk of an upload.
    private func readUpload() {
        // The upload.
        guard let upload else { return }
        // Done.
        if upload.written >= upload.length { return finishUpload(true) }
        // Read.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, isComplete, error in
            // Write what came.
            if let data, !data.isEmpty, !writeUpload(data) { return finishUpload(false) }
            // Done.
            if let upload = self.upload, upload.written >= upload.length { return finishUpload(true) }
            // Closed early.
            if isComplete || error != nil { return finishUpload(false) }
            // More.
            readUpload()
        }
    }

    /// Writes a chunk of the upload, never past its declared length.
    /// - Parameter data: The bytes.
    /// - Returns: Whether the write worked.
    private func writeUpload(_ data: Data) -> Bool {
        // The upload.
        guard var current = upload else { return false }
        // Only up to the length.
        let chunk = data.prefix(current.length - current.written)
        // Write.
        guard (try? current.handle.write(contentsOf: chunk)) != nil else { return false }
        // Count.
        current.written += chunk.count
        // Store.
        upload = current
        // Fine.
        return true
    }

    /// Closes the upload's file, tells the server and replies.
    /// - Parameter succeeded: Whether every byte arrived.
    private func finishUpload(_ succeeded: Bool) {
        // The upload.
        guard let finished = upload else { return }
        // Done with it.
        upload = nil
        // Close the file.
        try? finished.handle.close()
        // The server.
        guard let server else { return close() }
        // Record and reply.
        Task { [self] in
            // Record.
            await server.finishUpload(query: finished.query, url: finished.url, succeeded: succeeded)
            // Reply.
            respond(HTTPResponse(status: succeeded ? 200 : 500))
        }
    }

    /// Sends a response and closes.
    /// - Parameter response: The response.
    private func respond(_ response: HTTPResponse) {
        // Send, then close.
        connection.send(
            content: response.serialized,
            completion: .contentProcessed { [weak self] _ in
                // Close.
                self?.close()
            })
    }
}

/// Announces this Mac on the LocalSend multicast group and answers other devices' announcements,
/// so senders list it. Only runs while receiving is on.
final class LocalSendDiscovery: @unchecked Sendable {
    /// Our description.
    private let device: LocalSendDevice
    /// The group, while running.
    private var group: NWConnectionGroup?
    /// The queue.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.localsend.multicast", qos: .utility)

    /// Creates a discovery helper.
    /// - Parameter device: Our description.
    init(device: LocalSendDevice) {
        // Keep it.
        self.device = device
    }

    /// Joins the group and announces.
    func start() throws {
        // Already running.
        guard group == nil else { return }
        // The multicast group.
        let multicast = try NWMulticastGroup(
            for: [
                .hostPort(
                    host: NWEndpoint.Host(LocalSend.multicastHost),
                    port: NWEndpoint.Port(rawValue: LocalSend.port) ?? .any)
            ])
        // Over UDP.
        let group = NWConnectionGroup(with: multicast, using: .udp)
        // Our fingerprint, to ignore our own messages.
        let fingerprint = device.fingerprint
        // Messages from others.
        group.setReceiveHandler(maximumMessageSize: 16 * 1024, rejectOversizedMessages: true) {
            [weak self] _, content, _ in
            // Decode.
            guard let content, let other = try? JSONDecoder().decode(LocalSendDevice.self, from: content) else {
                return
            }
            // Someone else announcing: answer so they list us.
            if other.fingerprint != fingerprint, other.announce == true { self?.send(announce: false) }
        }
        // Announce once ready.
        group.stateUpdateHandler = { [weak self] state in
            // Ready.
            if case .ready = state { self?.send(announce: true) }
        }
        // Start.
        group.start(queue: queue)
        // Keep it.
        self.group = group
    }

    /// Leaves the group.
    func stop() {
        // Cancel.
        group?.cancel()
        // Forget it.
        group = nil
    }

    /// Sends our description.
    /// - Parameter announce: true to announce, false to answer.
    private func send(announce: Bool) {
        // Ours with the flag.
        var message = device
        // Set it.
        message.announce = announce
        // Encode.
        guard let data = try? JSONEncoder().encode(message) else { return }
        // Send to the group.
        group?.send(content: data) { _ in }
    }
}
