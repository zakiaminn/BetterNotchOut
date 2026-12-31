// Foundation says whether Low Power Mode is on.
import Foundation
// NotchKit provides the feature protocol, header buttons, commands and the helper.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the helper's commands.
import SystemBridge

/// Whether Low Power Mode is on, for the button.
@MainActor
@Observable
final class LowPowerState {
    /// On or off.
    var isOn: Bool

    /// Starts with how it is.
    /// - Parameter isOn: On or off.
    init(isOn: Bool) {
        // Kept.
        self.isOn = isOn
    }
}

/// Low Power Mode from the notch (BAT-04). Only an administrator may switch it, so the helper does.
/// macOS says when it changed, so nothing is polled.
@MainActor
final class LowPowerFeature: Feature {
    /// Stable key; also names its settings (`lowPower.*`).
    static let id: FeatureID = "lowPower"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Low Power Mode", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Switch Low Power Mode from the notch, without System Settings.", bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .onOff("lowPower")
    /// Switches it from anywhere.
    static let shortcut = FeatureShortcut(LowPowerFeature.id, "toggle")

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The helper.
    private let helper: HelperController
    /// Whether it's on now.
    private let isOn: @MainActor () -> Bool
    /// Whether a switch is on its way.
    private var isSwitching = false

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The app's helper and the real Mac.
        self.init(context: context, helper: .shared) { ProcessInfo.processInfo.isLowPowerModeEnabled }
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - helper: The helper.
    ///   - isOn: Whether Low Power Mode is on.
    init(context: FeatureContext, helper: HelperController, isOn: @escaping @MainActor () -> Bool) {
        // Kept.
        self.context = context
        // Kept.
        self.helper = helper
        // Kept.
        self.isOn = isOn
    }

    /// Adds the button, the command and the shortcut.
    func start() async throws {
        // Where the button reads its state.
        let state = LowPowerState(isOn: isOn())
        // Filled in while it's on.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "lowPower", title: Self.displayName, systemImage: "leaf", activeSystemImage: "leaf.fill",
                isActive: { _ in state.isOn }, action: { [weak self] _ in self?.toggle() }))
        // Whoever changed it.
        context.resources.observe(.NSProcessInfoPowerStateDidChange, in: .default) { [isOn] in
            // As it is now.
            state.isOn = isOn()
        }
        // The same from the palette and everywhere else commands go.
        context.addCommands { [weak self, isOn] in
            // What it would do.
            [
                IslandCommand(
                    id: "lowPower.toggle",
                    title: isOn()
                        ? String(localized: "Turn Low Power Mode Off", bundle: .texts)
                        : String(localized: "Turn Low Power Mode On", bundle: .texts),
                    systemImage: "leaf", keywords: ["battery", "energy", "save", "low power"]
                ) { self?.toggle() }
            ]
        }
        // And from the keyboard.
        context.onShortcut(Self.shortcut) { [weak self] in self?.toggle() }
        // Note the start.
        context.logger.info("low power started")
    }

    /// Removes the button, the command and the shortcut. Low Power Mode stays as it is.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("low power stopped")
    }

    /// Switches it.
    private func toggle() {
        // One at a time.
        guard !isSwitching else { return }
        // Busy.
        isSwitching = true
        // The other way round.
        let wanted = !isOn()
        // In the background.
        context.resources.task { [weak self, helper] in
            // Through the helper.
            let failure = await helper.perform(.lowPowerMode(wanted))
            // Done.
            self?.isSwitching = false
            // Stopped meanwhile.
            guard !Task.isCancelled else { return }
            // How it went.
            self?.say(wanted, failure)
        }
    }

    /// Says how a switch went.
    /// - Parameters:
    ///   - isOn: What was wanted.
    ///   - failure: Why it didn't work, or nil.
    private func say(_ isOn: Bool, _ failure: HelperFailure?) {
        // It didn't.
        if let failure {
            // Why.
            context.showPopup(
                IslandPopup(
                    systemImage: "exclamationmark.triangle", title: HelperController.text(for: failure), duration: 4))
        } else {
            // It did.
            context.showPopup(
                IslandPopup(
                    systemImage: isOn ? "leaf.fill" : "leaf",
                    title: isOn
                        ? String(localized: "Low Power Mode on", bundle: .texts)
                        : String(localized: "Low Power Mode off", bundle: .texts), duration: 2))
        }
    }

    /// The page: the switch, the shortcut and the helper.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "leaf",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The shortcut.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Switch Low Power Mode", bundle: .texts),
                    section: String(localized: "Shortcut", bundle: .texts), keywords: ["hotkey", "keyboard"]
                ) {
                    // The recorder.
                    FeatureShortcutRow(shortcut, title: String(localized: "Switch Low Power Mode", bundle: .texts))
                },
                // The helper.
                context.helperRow(section: String(localized: "Helper", bundle: .texts)),
            ])
    }
}
