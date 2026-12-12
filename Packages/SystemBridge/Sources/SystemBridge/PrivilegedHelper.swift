// Foundation provides XPC connections.
import Foundation
// HelperInterface provides the commands.
import HelperInterface
// os provides the lock around a reply.
import os

/// The privileged helper, as the app sees it.
public protocol PrivilegedHelping: Sendable {
    /// Whether it's installed.
    func installation() async -> HelperInstallation
    /// Installs or updates it. macOS asks for an administrator's password.
    /// - Parameter reason: What the prompt says.
    func install(reason: String) async throws
    /// Removes it and everything it changed. macOS asks for an administrator's password.
    /// - Parameter reason: What the prompt says.
    func remove(reason: String) async throws
    /// What it's doing, or nil when it doesn't answer.
    func status() async -> HelperStatus?
    /// Has it do something.
    /// - Parameter command: The command.
    func perform(_ command: HelperCommand) async throws
    /// Something each time the helper went away while it held a fan or the lid, and so let go of
    /// them, until the stream is dropped.
    func losses() -> AsyncStream<Void>
}

/// Talks to the helper over XPC.
///
/// The line stays open only while the helper holds something for the app, because the helper lets
/// go of fans and the lid the moment the line breaks. Otherwise it's closed after each command and
/// the helper ends by itself.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.Helper.disabled -bool YES`.
public actor PrivilegedHelper: PrivilegedHelping {
    /// The shared instance.
    public static let shared = PrivilegedHelper()
    /// The bridge's kill switch (`SystemBridge.Helper.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "Helper")
    /// How long the helper may take to answer.
    private static let patience: Duration = .seconds(8)

    /// Something the helper holds only while the line is open.
    private enum Hold: Hashable {
        /// A fan.
        case fan(Int)
        /// The lid.
        case lid
    }

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// Installs and removes.
    private let installer: HelperInstaller
    /// The open line, if any.
    private var connection: NSXPCConnection?
    /// Counts lines, so news about an old one is ignored.
    private var lineNumber = 0
    /// What the helper holds for us.
    private var holds: Set<Hold> = []
    /// Questions still waiting for an answer; the line must stay open for them.
    private var pending = 0
    /// Who wants to know about losses.
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    /// Creates the app's side of the helper.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        // For the running app.
        installer = HelperInstaller()
    }

    /// Whether it's installed.
    public func installation() -> HelperInstallation {
        // Switched off counts as not there.
        Self.killSwitch.isEngaged(in: defaults) ? .missing : installer.installation()
    }

    /// Installs or updates it.
    /// - Parameter reason: What the prompt says.
    public func install(reason: String) async throws {
        // Switched off, or a copy of the app that can't.
        guard !Self.killSwitch.isEngaged(in: defaults), let script = installer.installScript() else {
            throw HelperFailure.unsupported
        }
        // The old one's line.
        close()
        // Asked.
        try await HelperInstaller.runAsRoot(script, reason: reason)
    }

    /// Removes it and everything it changed.
    /// - Parameter reason: What the prompt says.
    public func remove(reason: String) async throws {
        // Nothing to lose track of.
        close()
        // Asked.
        try await HelperInstaller.runAsRoot(HelperInstaller.removeScript(), reason: reason)
    }

    /// What it's doing, or nil when it doesn't answer.
    public func status() async -> HelperStatus? {
        // Installed for this app.
        guard installation() == .installed else { return nil }
        // Asked.
        let data = try? await ask { helper, answer in helper.describe { answer(.success($0)) } }
        // The line isn't needed any longer.
        closeIfIdle()
        // Read.
        return data.flatMap { try? JSONDecoder().decode(HelperStatus.self, from: $0) }
    }

    /// Has it do something.
    /// - Parameter command: The command.
    public func perform(_ command: HelperCommand) async throws {
        // Checked here too, so a mistake shows up early.
        guard command.isValid else { throw HelperFailure.outOfRange }
        // Installed for this app.
        guard installation() == .installed else { throw HelperFailure.notInstalled }
        // Asked.
        let problem: String? = try await ask { helper, answer in helper.send(command) { answer(.success($0)) } }
        // The line isn't needed any longer, unless something is held.
        defer { closeIfIdle() }
        // Refused.
        if let problem { throw HelperFailure(rawValue: problem) ?? HelperFailure.refused }
        // What it holds now.
        note(command)
    }

    /// Something each time the helper let go of things by going away.
    public nonisolated func losses() -> AsyncStream<Void> {
        // Only the latest matters.
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Its key.
        let id = UUID()
        // Listens from now on.
        Task { await self.listen(id, continuation) }
        // Until it's dropped.
        continuation.onTermination = { _ in Task { await self.forget(id) } }
        // Ready.
        return stream
    }

    /// Adds a listener.
    /// - Parameters:
    ///   - id: Its key.
    ///   - continuation: Where to tell it.
    private func listen(_ id: UUID, _ continuation: AsyncStream<Void>.Continuation) {
        // Kept.
        listeners[id] = continuation
    }

    /// Removes a listener.
    /// - Parameter id: Its key.
    private func forget(_ id: UUID) {
        // Gone.
        listeners[id] = nil
    }

    /// Remembers what a command made the helper hold or let go.
    /// - Parameter command: The command, after it worked.
    private func note(_ command: HelperCommand) {
        // By command.
        switch command {
        // A fan held.
        case .holdFan(let index, _): holds.insert(.fan(index))
        // A fan back.
        case .releaseFan(let index): holds.remove(.fan(index))
        // The lid.
        case .stayAwakeLidClosed(let isOn): if isOn { holds.insert(.lid) } else { holds.remove(.lid) }
        // The rest doesn't depend on the line.
        case .limitCharge, .chargeFully, .chargeNormally, .lowPowerMode: break
        }
    }

    /// Sends one question and waits for its answer, but not forever.
    /// - Parameter question: Asks the helper; the answer goes to its second argument, once.
    private func ask<Answer: Sendable>(
        _ question: (any HelperXPC, @escaping @Sendable (Result<Answer, HelperFailure>) -> Void) -> Void
    ) async throws -> Answer {
        // One more.
        pending += 1
        // One less once it's answered.
        defer { pending -= 1 }
        // The line.
        let connection = line()
        // Whoever answers first: the helper, the line breaking, or the clock.
        return try await withCheckedThrowingContinuation { continuation in
            // Answered yet.
            let answered = OSAllocatedUnfairLock(initialState: false)
            /// Passes on the first answer only.
            let answer: @Sendable (Result<Answer, HelperFailure>) -> Void = { result in
                // The first.
                let isFirst = answered.withLock { done in
                    // Before this one.
                    defer { done = true }
                    // Not yet.
                    return !done
                }
                // Passed on.
                if isFirst { continuation.resume(with: result) }
            }
            // The helper, or the line breaking.
            let remote = connection.remoteObjectProxyWithErrorHandler { _ in answer(.failure(.unreachable)) }
            // As its interface.
            guard let helper = remote as? any HelperXPC else { return answer(.failure(.unreachable)) }
            // Asked.
            question(helper, answer)
            // The clock.
            Task {
                // Its patience.
                try? await Task.sleep(for: Self.patience)
                // Too late, unless it answered.
                answer(.failure(.unreachable))
            }
        }
    }

    /// The open line, opened if needed.
    private func line() -> NSXPCConnection {
        // Open already.
        if let connection { return connection }
        // To the helper, which runs as root.
        let connection = NSXPCConnection(machServiceName: HelperIdentity.label, options: .privileged)
        // What it understands.
        connection.remoteObjectInterface = NSXPCInterface(with: (any HelperXPC).self)
        // Only to the helper this app carries: nothing else may answer under its name.
        if let requirement = CodeIdentity.requirement(of: installer.tool) {
            // macOS checks every message.
            connection.setCodeSigningRequirement(requirement)
        }
        // A new line.
        lineNumber += 1
        // Its number.
        let number = lineNumber
        // The helper went away.
        let broken: @Sendable () -> Void = { [weak self] in Task { await self?.lineBroke(number) } }
        // It crashed.
        connection.interruptionHandler = broken
        // It's gone, or it was never there.
        connection.invalidationHandler = broken
        // Open.
        connection.resume()
        // Kept.
        self.connection = connection
        // Ready.
        return connection
    }

    /// Tells everyone when a line broke that the helper held something over.
    /// - Parameter number: The line's number.
    private func lineBroke(_ number: Int) {
        // An old one.
        guard number == lineNumber, connection != nil else { return }
        // Whether it mattered.
        let lost = !holds.isEmpty
        // The helper let go of everything.
        close()
        // Nothing to tell.
        guard lost else { return }
        // Everyone who listens.
        for listener in listeners.values {
            // Told.
            listener.yield()
        }
    }

    /// Closes the line when nothing depends on it.
    private func closeIfIdle() {
        // Nothing held, and nobody waiting for an answer.
        if holds.isEmpty, pending == 0 { close() }
    }

    /// Closes the line.
    private func close() {
        // Nothing held over a closed line.
        holds = []
        // The line.
        let old = connection
        // Gone first, so its end isn't news.
        connection = nil
        // Closed.
        old?.invalidate()
    }
}

/// A helper held in memory, for tests. Nothing it's told reaches the Mac.
public actor MemoryHelper: PrivilegedHelping {
    /// Whether it's installed.
    public private(set) var state: HelperInstallation
    /// Every command that worked, in order.
    public private(set) var commands: [HelperCommand] = []
    /// What it says it's doing.
    public private(set) var current: HelperStatus
    /// Why the next commands fail, or nil.
    private var failure: HelperFailure?
    /// Where losses are announced.
    private let announcements: AsyncStream<Void>.Continuation
    /// What listeners read.
    private nonisolated let stream: AsyncStream<Void>

    /// Creates a helper.
    /// - Parameters:
    ///   - installation: Whether it's installed.
    ///   - status: What it says it's doing.
    public init(_ installation: HelperInstallation = .installed, status: HelperStatus = HelperStatus()) {
        // Kept.
        state = installation
        // Kept.
        current = status
        // One listener is enough for a test.
        (stream, announcements) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Whether it's installed.
    public func installation() -> HelperInstallation {
        // As set.
        state
    }

    /// Pretends to install.
    /// - Parameter reason: What the prompt would say.
    public func install(reason: String) throws {
        // Refused, as if the user closed the prompt.
        if let failure { throw failure }
        // There.
        state = .installed
    }

    /// Pretends to remove.
    /// - Parameter reason: What the prompt would say.
    public func remove(reason: String) throws {
        // Refused, as if the user closed the prompt.
        if let failure { throw failure }
        // Gone.
        state = .missing
        // And so is everything it did.
        current = HelperStatus()
    }

    /// What it says it's doing.
    public func status() -> HelperStatus? {
        // Only when it's there.
        state == .installed ? current : nil
    }

    /// Remembers a command.
    /// - Parameter command: The command.
    public func perform(_ command: HelperCommand) throws {
        // Only when it's there.
        guard state == .installed else { throw HelperFailure.notInstalled }
        // Out of range, like the real one.
        guard command.isValid else { throw HelperFailure.outOfRange }
        // Made to fail.
        if let failure { throw failure }
        // Remembered.
        commands.append(command)
    }

    /// Makes the next commands fail, or work again with nil.
    /// - Parameter failure: Why.
    public func fail(with failure: HelperFailure?) {
        // Kept.
        self.failure = failure
    }

    /// Changes what it says it's doing.
    /// - Parameter status: The new answer.
    public func report(_ status: HelperStatus) {
        // Kept.
        current = status
    }

    /// Pretends the helper went away while holding something.
    public func lose() {
        // Announced.
        announcements.yield()
    }

    /// The announcements.
    public nonisolated func losses() -> AsyncStream<Void> {
        // The one stream.
        stream
    }
}
