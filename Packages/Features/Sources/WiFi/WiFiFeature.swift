// AppKit provides the pasteboard.
import AppKit
// NotchKit provides the feature protocol and tabs.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the Wi-Fi reader.
import SystemBridge

/// What the Wi-Fi tab shows.
@MainActor
@Observable
final class WiFiModel {
    /// What's on the tab where the password goes.
    enum Password: Equatable {
        /// Not asked for.
        case hidden
        /// macOS is asking the user.
        case asking
        /// Shown until the tab closes.
        case shown(String)
        /// Why it can't be shown.
        case failed(WiFiPasswordError)
    }

    /// The connection, or nil when there's none.
    var details: WiFiDetails?
    /// Whether the connection was read at all.
    var wasRead = false
    /// The password, if it was asked for.
    var password = Password.hidden
}

/// The Wi-Fi connection's signal, noise, band, channel and speed (SYS-06), and the saved password
/// of the network the Mac is on, after macOS asked for the user's own (SYS-07).
@MainActor
final class WiFiFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "wifi"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Wi-Fi", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "See your Wi-Fi signal, band, channel and speed, and look up the network's password.",
            bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "wifi"
    /// How long a password stays on screen.
    static let shownFor: Duration = .seconds(60)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Reads the connection and the password.
    private let reader: any WiFiReading
    /// What the tab shows.
    let model = WiFiModel()
    /// Takes the password away after a while.
    private let forgetAlarm = DeadlineAlarm()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The Mac's Wi-Fi.
        self.init(context: context, reader: WiFiBridge.shared)
    }

    /// Creates the feature with its reader (tests pass a double).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - reader: Reads the connection and the password.
    init(context: FeatureContext, reader: any WiFiReading) {
        // Kept.
        self.context = context
        // Kept.
        self.reader = reader
    }

    /// Adds the tab. Nothing is read until it opens.
    func start() async throws {
        // macOS hides the network's name without it.
        context.permissions.register(.location)
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Wi-Fi", bundle: .texts), systemImage: "wifi", order: 74,
                preferredHeight: 170
            ) { [weak self, model] in
                // The details and the password.
                WiFiTab(
                    model: model, onUpdate: { await self?.update() }, onReveal: { self?.revealPassword() },
                    onHide: { self?.hidePassword() }, onClose: { self?.tabClosed() }, onCopy: { Self.copy($0) })
            })
        // Note the start.
        context.logger.info("wifi started")
    }

    /// Removes the tab and forgets the password.
    func stop() async {
        // Not kept.
        hidePassword()
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("wifi stopped")
    }

    /// Reads the connection again.
    func update() async {
        // Off the main thread.
        let details = await reader.details()
        // Another network has another password.
        if details?.name != model.details?.name { hidePassword() }
        // Shown.
        model.details = details
        // Read once.
        model.wasRead = true
    }

    /// Asks macOS for the network's password; macOS asks the user first.
    func revealPassword() {
        // Only for a network whose name is known, and once.
        guard let name = model.details?.name, model.password != .asking else { return }
        // Waiting for the user.
        model.password = .asking
        // The prompt can stay up as long as the user likes.
        context.resources.task { [weak self, reader] in
            // The answer.
            let password: WiFiModel.Password
            // Ask.
            do {
                // Only after the user agreed.
                password = .shown(try await reader.password(for: name))
            } catch {
                // Refused, or not saved.
                password = .failed(error as? WiFiPasswordError ?? .refused)
            }
            // The network changed meanwhile: it isn't shown.
            guard let self, self.model.password == .asking else { return }
            // Shown.
            self.model.password = password
            // macOS's prompt usually closed the island: back to the tab.
            self.context.openTab(Self.tabID)
            // Not for long.
            self.forgetAlarm.arm(at: .now + Self.shownFor) { [weak self] in self?.hidePassword() }
        }
    }

    /// Takes the password off the tab and out of memory.
    func hidePassword() {
        // No need to remind ourselves.
        forgetAlarm.cancel()
        // Gone.
        model.password = .hidden
    }

    /// The tab went away: a password that's showing goes too, but one macOS is still asking about
    /// may arrive.
    func tabClosed() {
        // The prompt is what closed it.
        guard model.password != .asking else { return }
        // Gone.
        hidePassword()
    }

    /// Puts a password on the clipboard, marked so clipboard histories leave it alone.
    /// - Parameter password: The password.
    private static func copy(_ password: String) {
        // The clipboard.
        let pasteboard = NSPasteboard.general
        // Emptied.
        pasteboard.clearContents()
        // The marker password managers use.
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        // The password.
        pasteboard.setString(password, forType: .string)
    }

    /// The page: the switch and the permission the name needs.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Listed here even before the feature was ever on.
        context.permissions.register(.location)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "wifi",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()]
                + context.permissionRows(
                    [.location], section: String(localized: "Needed for the network's name", bundle: .texts)))
    }
}
