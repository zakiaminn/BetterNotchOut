// AppKit provides the screens' names and layout changes.
import AppKit
// NotchKit provides the feature protocol, tabs, keys and commands.
import NotchKit

/// The Displays feature's settings.
enum DisplaysSettings {
    /// The brightness keys also change monitors macOS doesn't reach.
    static let keysDriveExternals = SettingKey<Bool>("displays.keysDriveExternals", default: false)
}

/// Brightness, extra dimming, contrast, input, color temperature and refresh rate for every display
/// (DISP-01, DISP-02, DISP-03, DISP-05, DISP-06).
///
/// Displays are asked only when the tab opens, a key is pressed or a command runs. While the tab is open, the brightness
/// of those macOS controls itself is followed too.
@MainActor
final class DisplaysFeature: Feature {
    /// Stable key; also names its settings (`displays.*`).
    static let id: FeatureID = "displays"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Displays", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized:
                "Change the brightness, input, color and refresh rate of every display, also other makers' monitors.",
            bundle: .texts)
    }
    /// The tab's ID.
    static let tabID = "displays"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Where keys come from.
    private let tapCenter: EventTapCenter
    /// The displays.
    let model: DisplaysModel
    /// Listens for the keys while that's wanted and allowed.
    private var keyToken: ResourceLedger.Token?
    /// Whether Input Monitoring is granted.
    private var gate: PermissionGate?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real displays.
        self.init(context: context, hardware: DisplayHardware(), tapCenter: .shared) {
            // Each screen's name by display.
            Dictionary(
                NSScreen.screens.compactMap { screen in
                    // macOS's number for it.
                    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map {
                        // With its name.
                        ($0, screen.localizedName)
                    }
                }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - hardware: Reads and changes displays.
    ///   - tapCenter: Where keys come from.
    ///   - names: The displays' names.
    init(
        context: FeatureContext, hardware: DisplayHardware, tapCenter: EventTapCenter,
        names: @escaping @MainActor () -> [CGDirectDisplayID: String]
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.tapCenter = tapCenter
        // Asks only when needed.
        model = DisplaysModel(hardware: hardware, logger: context.logger, names: names)
    }

    /// Adds the tab and the commands. No display is asked yet.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Displays", bundle: .texts), systemImage: "display.2",
                order: 86, preferredHeight: 230
            ) { [weak self, model] in
                // The sliders.
                DisplaysTab(model: model) { self?.setRate($0, of: $1) }
            })
        // A display came, went or changed.
        context.resources.observe(NSApplication.didChangeScreenParametersNotification, in: .default) { [weak self] in
            // Read again before the next use.
            self?.model.layoutChanged()
        }
        // macOS sets pictures back after sleep.
        context.resources.observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) {
            [weak self] in self?.model.layoutChanged()
        }
        // Keys, if wanted.
        followKeys()
        // And whenever that changes.
        context.onSettingChange(DisplaysSettings.keysDriveExternals) { [weak self] _ in self?.followKeys() }
        // The same from the palette, knocks and the wheel.
        context.addCommands { [weak self] in await self?.commands() ?? [] }
        // Note the start.
        context.logger.info("displays started")
    }

    /// Puts darkened pictures back and removes everything.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forgotten.
        (keyToken, gate) = (nil, nil)
        // Every picture as it was.
        await model.restore()
        // Note the stop.
        context.logger.info("displays stopped")
    }

    /// Listens for the brightness keys while that's wanted and allowed.
    private func followKeys() {
        // Not wanted.
        guard context.settings[DisplaysSettings.keysDriveExternals] else { return stopListening() }
        // Allowed already, or not known yet.
        if let gate {
            // Listen when it is.
            if gate.isOpen { listen() }
            // The gate does the rest.
            return
        }
        // Whenever Input Monitoring is granted or taken back.
        gate = context.whileGranted([.inputMonitoring]) { [weak self] in
            // Only while it's wanted.
            if self?.context.settings[DisplaysSettings.keysDriveExternals] == true { self?.listen() }
            // Released below, since the setting can release it too.
            return []
        } end: { [weak self] in
            // Not without the permission.
            self?.stopListening()
        }
    }

    /// Stops listening for the brightness keys.
    private func stopListening() {
        // If it does.
        if let keyToken { context.resources.release(keyToken) }
        // Forgotten.
        keyToken = nil
    }

    /// Listens for the brightness keys. macOS, or the app's own overlay, handles them for the
    /// built-in display; listening sees them either way.
    private func listen() {
        // Once.
        guard keyToken == nil else { return }
        // Only system keys.
        keyToken = context.listen(to: .systemDefined, center: tapCenter) { [weak self] event in
            // The two brightness keys, when pressed.
            guard let press = SystemKeyPress(event), press.isDown,
                press.key == .brightnessUp || press.key == .brightnessDown
            else { return .pass }
            // On the main actor.
            Task { @MainActor in await self?.handle(press) }
            // Never taken away from anyone.
            return .pass
        }
    }

    /// A brightness key was pressed.
    /// - Parameter press: The key.
    private func handle(_ press: SystemKeyPress) async {
        // The displays, read the first time.
        await model.loadIfNeeded()
        // Stopped, or no longer wanted.
        guard keyToken != nil,
            let level = model.stepExternals(up: press.key == .brightnessUp, fine: press.wantsFineSteps)
        else { return }
        // With the lid closed nobody else shows the level.
        guard model.displays?.contains(where: \.isBuiltIn) == false else { return }
        // Like the other levels, and like them also over a full-screen app.
        context.showPopup(
            IslandPopup(
                systemImage: level < 0.5 ? "sun.min.fill" : "sun.max.fill",
                title: String(localized: "Brightness \(Int((level * 100).rounded()))%", bundle: .texts), duration: 1.5,
                level: level, steps: 16, group: "displays.level", showsOverFullScreen: true))
    }

    /// Changes a refresh rate.
    /// - Parameters:
    ///   - rate: The refresh rate.
    ///   - display: The display.
    private func setRate(_ rate: Double, of display: CGDirectDisplayID) {
        // In the background.
        context.resources.task { [weak self] in
            // Taken.
            guard let self, await !self.model.setRate(rate, of: display) else { return }
            // Refused.
            self.context.showPopup(
                IslandPopup(
                    systemImage: "exclamationmark.triangle",
                    title: String(localized: "The display didn't take that refresh rate", bundle: .texts), duration: 3)
            )
        }
    }

    /// What the palette offers: brightness, extra dimming and each display's refresh rates.
    private func commands() async -> [IslandCommand] {
        // Which displays there are; monitors aren't asked for this.
        let displays = await model.hardware.modes.displays()
        // Their names.
        let names = model.names()
        // Shown beside each.
        let symbol = "display"
        // For every display.
        let brightness = [
            // Brighter.
            IslandCommand(
                id: "displays.brighter", title: String(localized: "Make Displays Brighter", bundle: .texts),
                systemImage: "sun.max", keywords: ["brightness", "screen", "monitor"]
            ) { [weak self] in self?.step(up: true) },
            // Darker.
            IslandCommand(
                id: "displays.darker", title: String(localized: "Make Displays Darker", bundle: .texts),
                systemImage: "sun.min", keywords: ["brightness", "screen", "monitor"]
            ) { [weak self] in self?.step(up: false) },
            // Darker than the darkest.
            IslandCommand(
                id: "displays.extraDim", title: String(localized: "Turn Extra Dim On or Off", bundle: .texts),
                systemImage: "moon", keywords: ["dark", "night", "dim"]
            ) { [weak self] in self?.toggleDim() },
        ]
        // Each display with a choice.
        let rates = displays.filter { $0.rates.count > 1 }.flatMap { display in
            // Each rate, highest first.
            display.rates.sorted(by: >).map { rate in
                // "Studio Display: 60 Hz".
                IslandCommand(
                    id: "displays.rate.\(display.id).\(rate)",
                    title: "\(names[display.id] ?? "\(display.id)"): \(DisplayState.text(for: rate))",
                    subtitle: rate == display.currentRate
                        ? String(localized: "Current refresh rate", bundle: .texts)
                        : String(localized: "Refresh rate", bundle: .texts), systemImage: symbol,
                    keywords: ["hertz", "hz", "refresh"]
                ) { [weak self] in self?.setRate(rate, of: display.id) }
            }
        }
        // All of them.
        return brightness + rates
    }

    /// Changes every display's brightness by one step.
    /// - Parameter up: Brighter.
    private func step(up: Bool) {
        // In the background: monitors may have to be asked first.
        context.resources.task { [weak self] in
            // The displays, read the first time.
            await self?.model.loadIfNeeded()
            // Changed.
            self?.model.stepAll(up: up)
        }
    }

    /// Darkens every display to half, or puts them all back.
    private func toggleDim() {
        // In the background: the displays may have to be read first.
        context.resources.task { [weak self] in
            // The displays, read the first time.
            await self?.model.loadIfNeeded()
            // What there is.
            guard let self, let displays = self.model.displays else { return }
            // Off when any is dimmed.
            let dim = displays.contains { $0.dim > 0 } ? 0 : 0.5
            // Each one.
            for display in displays { self.model.setDim(dim, of: display.id) }
        }
    }

    /// The page: the keys and what they need.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The section.
        let keys = String(localized: "Brightness keys", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "display.2",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The keys.
                SettingsRow(
                    id: "keysDriveExternals",
                    title: String(localized: "Also change other makers' monitors", bundle: .texts), section: keys,
                    keywords: ["keyboard", "external", "monitor", "brightness"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: DisplaysSettings.keysDriveExternals,
                        title: String(localized: "Also change other makers' monitors", bundle: .texts),
                        detail: String(
                            localized: "The brightness keys then change them along with your Mac's own screen.",
                            bundle: .texts))
                },
            ] + context.permissionRows([.inputMonitoring], section: keys))
    }
}
