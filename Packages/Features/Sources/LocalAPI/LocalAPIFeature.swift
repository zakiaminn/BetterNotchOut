// Foundation provides IDs.
import Foundation
// NotchKit provides the Feature protocol, messages and the Keychain.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// The settings for the local API (NOTI-09).
enum LocalAPISettings {
    /// The port. 27182 is easy to remember (it's how e begins) and below the ones macOS hands out.
    static let port = SettingKey<Int>("localAPI.port", default: 27_182)
    /// The ports to choose from: below 1024 belongs to the system.
    static let ports = 1_024...49_151
    /// When the token was made; 0 while there is none. The token itself is only in the Keychain.
    static let tokenDate = SettingKey<Double>("localAPI.tokenDate", default: 0)
}

/// How the local API is doing, for its settings page.
@MainActor
@Observable
final class LocalAPIStatus {
    /// What it's doing.
    enum State: Equatable {
        /// The feature is off.
        case off
        /// There is no token, so nothing listens.
        case noToken
        /// It listens on a port.
        case listening(Int)
        /// It can't listen; most likely another program has the port.
        case failed
    }

    /// The one the feature and its page share.
    static let shared = LocalAPIStatus()

    /// Now.
    var state = State.off
}

/// Lets programs on this Mac show messages on the island over a local connection (NOTI-09). Off by
/// default, and even then nothing listens until the user makes a token.
@MainActor
final class LocalAPIFeature: Feature {
    /// Stable key; also names its settings (`localAPI.*`).
    static let id: FeatureID = "localAPI"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Local API", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Lets scripts and programs on this Mac show messages on the island.", bundle: .texts)
    }
    /// How many named messages are remembered.
    static let namesLimit = 20

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Where the token is.
    private let secrets: any SecretStore
    /// For the settings page.
    private let status: LocalAPIStatus
    /// What a program may use up.
    private let limits: LocalAPIServer.Limits
    /// Starts and stops the server in order.
    private let work = WorkQueue()
    /// The server, while it runs.
    private(set) var server: LocalAPIServer?
    /// The popups of named messages, oldest first.
    private var named: [(name: String, popup: UUID)] = []

    /// Creates the feature with the Keychain.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // The real one.
        self.init(context: context, secrets: KeychainStore(), status: .shared)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - secrets: Where the token is.
    ///   - status: For the settings page.
    ///   - limits: What a program may use up.
    init(
        context: FeatureContext, secrets: any SecretStore, status: LocalAPIStatus,
        limits: LocalAPIServer.Limits = .init()
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.secrets = secrets
        // Kept.
        self.status = status
        // Kept.
        self.limits = limits
    }

    /// Listens, if there is a token.
    func start() async throws {
        // A new token: the old one must stop working at once.
        context.onSettingChange(LocalAPISettings.tokenDate) { [weak self] _ in self?.restart() }
        // Another port.
        context.onSettingChange(LocalAPISettings.port) { [weak self] _ in self?.restart() }
        // As things are.
        restart()
        // Listening, or known not to.
        await work.finish()
        // Noted.
        context.logger.info("local api started, listening: \(self.server != nil)")
    }

    /// Stops listening and drops every connection.
    func stop() async {
        // The settings.
        context.resources.releaseAll()
        // The server.
        work.add { [weak self] in await self?.stopServer() }
        // Nothing listens when this returns.
        await work.finish()
        // Off.
        status.state = .off
        // Forgotten.
        named = []
        // Noted.
        context.logger.info("local api stopped")
    }

    /// Starts the server again with the settings of now.
    private func restart() {
        // One after the other, so there are never two.
        work.add { [weak self] in
            // The old one.
            await self?.stopServer()
            // The new one.
            await self?.startServer()
        }
    }

    /// Stops the server, if it runs.
    private func stopServer() async {
        // Its connections too.
        await server?.stop()
        // Forgotten.
        server = nil
    }

    /// Starts a server, if there is a token.
    private func startServer() async {
        // The setting is asked first: without a token there is no reason to go to the Keychain.
        guard context.settings[LocalAPISettings.tokenDate] > 0, let token = secrets.secret(for: LocalAPIToken.account)
        else {
            // Said in Settings.
            status.state = .noToken
            // Nothing listens.
            return
        }
        // A port from the range, whatever is stored.
        let port = context.settings[LocalAPISettings.port]
        // Hidden settings can't move it out.
        guard let number = UInt16(exactly: port), port == 0 || LocalAPISettings.ports.contains(port) else {
            // Said in Settings.
            status.state = .failed
            // Nothing listens.
            return
        }
        // The server.
        let server = LocalAPIServer(
            port: number, token: token, limits: limits,
            onFailure: { [weak self] in Task { @MainActor in self?.status.state = .failed } },
            handle: { [weak self] request in await self?.answer(request) ?? .failed("not available") })
        // Listening.
        do {
            // On this port.
            let actual = try await server.start()
            // Kept.
            self.server = server
            // Said in Settings.
            status.state = .listening(Int(actual))
        } catch {
            // Said in Settings.
            status.state = .failed
            // Noted.
            context.logger.error("local api can't listen: \(error, privacy: .public)")
        }
    }

    /// Does what a program asks for.
    /// - Parameter request: The request; its token was right.
    func answer(_ request: LocalAPIRequest) -> LocalAPIReply {
        // Names are short.
        guard (request.id?.count ?? 0) <= LocalAPIRequest.idLimit else { return .failed("id too long") }
        // Each command.
        switch request.command {
        // Nothing about the user, only about the app.
        case .status:
            // Its version.
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            // And what it can do.
            return LocalAPIReply(
                ok: true, app: "BetterNotchOut", version: version ?? "",
                commands: LocalAPIRequest.Command.allCases.map(\.rawValue))
        // A message.
        case .show: return show(request)
        // Take one down.
        case .hide:
            // By name.
            guard let index = named.firstIndex(where: { $0.name == request.id }) else { return .failed("unknown id") }
            // Off the island.
            context.dismissPopup(id: named.remove(at: index).popup)
            // Done.
            return .done
        }
    }

    /// Shows a program's message.
    /// - Parameter request: The request.
    private func show(_ request: LocalAPIRequest) -> LocalAPIReply {
        // Checked like a link's.
        do {
            // Words, a symbol, a time and a bar.
            let message = try IslandMessage(
                title: request.title ?? "", text: request.message, symbol: request.symbol, seconds: request.seconds,
                progress: request.progress)
            // The popup.
            let popup = UUID()
            // A named one takes the place of the one before.
            if let name = request.id {
                // The one before.
                named.removeAll { $0.name == name }
                // The new one.
                named.append((name, popup))
                // Not endlessly.
                if named.count > Self.namesLimit { named.removeFirst() }
            }
            // On the island.
            context.showPopup(
                message.popup(from: .program, group: request.id.map { "localAPI.\($0)" }, id: popup))
            // Done.
            return .done
        } catch {
            // Why not, in the protocol's own words.
            switch error {
            // Empty.
            case .noTitle: return .failed("title missing")
            // Long.
            case .titleTooLong: return .failed("title longer than \(IslandMessage.titleLimit) characters")
            // Long.
            case .messageTooLong: return .failed("message longer than \(IslandMessage.textLimit) characters")
            // Short or long.
            case .badDuration: return .failed("seconds must be 1 to 10")
            // Not from here.
            case .notAllowed, .tooMany: return .failed("not available")
            }
        }
    }
}
