// NotchKit provides the feature protocol, header buttons, commands and the helper.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the lid and the battery.
import SystemBridge

/// The Lid-Closed Awake feature's settings.
enum LidAwakeSettings {
    /// Stop when the battery runs low.
    static let stopsWhenLow = SettingKey<Bool>("lidAwake.stopsWhenLow", default: true)
    /// At this percentage.
    static let lowLevel = SettingKey<Double>("lidAwake.lowLevel", default: 20)
    /// Disconnect Bluetooth mice and keyboards while the lid is closed.
    static let disconnectsInputs = SettingKey<Bool>("lidAwake.disconnectsInputs", default: false)
    /// Show an icon beside the notch while it's on.
    static let showsStatus = SettingKey<Bool>("lidAwake.showsStatus", default: true)
}

/// Whether the Mac stays awake with the lid closed, for the button.
@MainActor
@Observable
final class LidAwakeState {
    /// On or off. Always off after a start: a Mac that never sleeps is something to decide each time.
    var isOn = false
}

/// Keeps the Mac running with the lid closed (TIME-08), without a monitor or a charger. Only an
/// administrator may switch that, so the helper does, and it switches it back when the app goes away.
///
/// The battery and the lid are only watched while it's on.
@MainActor
final class LidAwakeFeature: Feature {
    /// Stable key; also names its settings (`lidAwake.*`).
    static let id: FeatureID = "lidAwake"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Awake with Lid Closed", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Keep your Mac running with the lid closed, until you turn it off.", bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .onOff("lidAwake")
    /// Switches it from anywhere.
    static let shortcut = FeatureShortcut(LidAwakeFeature.id, "toggle")

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Keeps the Mac awake.
    private let helper: HelperController
    /// Reads the battery.
    private let power: any PowerSourceReading
    /// Reads the lid.
    private let lid: any LidReading
    /// Mice and keyboards.
    private let inputs: any BluetoothInputs
    /// Whether it's on.
    let state = LidAwakeState()
    /// Whether a switch is on its way.
    private var isSwitching = false
    /// What runs only while it's on.
    private var tokens: [ResourceLedger.Token] = []
    /// The icon beside the notch.
    private var statusToken: ResourceLedger.Token?
    /// The mice and keyboards that were disconnected; nil while the lid is open.
    private var disconnected: [String]?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real Mac.
        self.init(
            context: context, helper: .shared, power: PowerSourceBridge.shared, lid: LidBridge.shared,
            inputs: MacBluetoothInputs())
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - helper: Keeps the Mac awake.
    ///   - power: Reads the battery.
    ///   - lid: Reads the lid.
    ///   - inputs: Mice and keyboards.
    init(
        context: FeatureContext, helper: HelperController, power: any PowerSourceReading, lid: any LidReading,
        inputs: any BluetoothInputs
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.helper = helper
        // Kept.
        self.power = power
        // Kept.
        self.lid = lid
        // Kept.
        self.inputs = inputs
    }

    /// Adds the button, the command and the shortcut.
    func start() async throws {
        // Filled in while it's on.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "lidAwake", title: Self.displayName, systemImage: "laptopcomputer",
                activeSystemImage: "laptopcomputer.and.arrow.down", isActive: { [state] _ in state.isOn },
                action: { [weak self] _ in self?.toggle() }))
        // The same from the palette and everywhere else commands go.
        context.addCommands { [weak self, state] in
            // What it would do.
            [
                IslandCommand(
                    id: "lidAwake.toggle",
                    title: state.isOn
                        ? String(localized: "Sleep When the Lid Closes", bundle: .texts)
                        : String(localized: "Stay Awake with the Lid Closed", bundle: .texts),
                    systemImage: "laptopcomputer", keywords: ["lid", "clamshell", "awake", "sleep"]
                ) { self?.toggle() }
            ]
        }
        // And from the keyboard.
        context.onShortcut(Self.shortcut) { [weak self] in self?.toggle() }
        // The helper went away and let the Mac sleep again.
        context.resources.own(helper.onLoss { [weak self] in self?.helperWasLost() })
        // The icon comes and goes with its setting.
        context.onSettingChange(LidAwakeSettings.showsStatus) { [weak self] _ in self?.updateStatus() }
        // Bluetooth asks its question now, not when the lid is closed.
        context.onSettingChange(LidAwakeSettings.disconnectsInputs) { [inputs] isOn in if isOn { inputs.prepare() } }
        // Note the start.
        context.logger.info("lid awake started")
    }

    /// Lets the Mac sleep again and removes everything.
    func stop() async {
        // Whether the helper holds it.
        let wasOn = state.isOn
        // Off, with everything that came with it.
        turnedOff()
        // Everything else.
        context.resources.releaseAll()
        // Forgotten.
        isSwitching = false
        // Should this fail, the helper does it by itself once the app is gone.
        if wasOn { await helper.perform(.stayAwakeLidClosed(false)) }
        // Note the stop.
        context.logger.info("lid awake stopped")
    }

    /// Switches it.
    private func toggle() {
        // The other way round.
        set(!state.isOn, reason: nil)
    }

    /// Turns it on or off.
    /// - Parameters:
    ///   - isOn: On or off.
    ///   - reason: What to say instead of the usual words.
    private func set(_ isOn: Bool, reason: String?) {
        // One at a time, and only a real change.
        guard !isSwitching, isOn != state.isOn else { return }
        // Busy.
        isSwitching = true
        // In the background.
        context.resources.task { [weak self, helper] in
            // Through the helper.
            let failure = await helper.perform(.stayAwakeLidClosed(isOn))
            // Stopped meanwhile: what was just turned on has to go off again.
            guard let self, !Task.isCancelled else {
                // Off.
                if isOn, failure == nil { await helper.perform(.stayAwakeLidClosed(false)) }
                // Nobody to tell.
                return
            }
            // Done.
            self.isSwitching = false
            // It didn't work.
            if let failure {
                // Why.
                return self.say(HelperController.text(for: failure), symbol: "exclamationmark.triangle")
            }
            // It did.
            if isOn { self.turnedOn() } else { self.turnedOff() }
            // Said.
            self.say(
                reason
                    ?? (isOn
                        ? String(localized: "Your Mac stays awake with the lid closed", bundle: .texts)
                        : String(localized: "Your Mac sleeps when the lid closes", bundle: .texts)),
                symbol: "laptopcomputer")
        }
    }

    /// Starts watching the battery and the lid.
    private func turnedOn() {
        // On.
        state.isOn = true
        // The icon.
        updateStatus()
        // The battery.
        tokens.append(
            context.resources.task { [weak self, power] in
                // It may be low already.
                await self?.checkBattery()
                // Each change macOS announces.
                for await _ in power.changes() { await self?.checkBattery() }
            })
        // The lid.
        tokens.append(
            context.resources.task { [weak self, lid] in
                // Each time it may have moved.
                for await _ in lid.changes() { await self?.checkLid() }
            })
    }

    /// Stops watching, and connects what was disconnected.
    private func turnedOff() {
        // Off.
        state.isOn = false
        // The icon.
        updateStatus()
        // The battery and the lid.
        for token in tokens { context.resources.release(token) }
        // Forgotten.
        tokens = []
        // Mice and keyboards.
        connectInputs()
    }

    /// Turns it off when the battery runs low.
    private func checkBattery() async {
        // The battery.
        guard let battery = await power.battery(), !Task.isCancelled else { return }
        // Wanted, and running out.
        guard context.settings[LidAwakeSettings.stopsWhenLow], !battery.isPluggedIn,
            battery.percent <= Int(context.settings[LidAwakeSettings.lowLevel])
        else { return }
        // Off, saying why.
        set(false, reason: String(localized: "Battery low: your Mac can sleep again", bundle: .texts))
    }

    /// Disconnects mice and keyboards when the lid closes, and connects them when it opens.
    private func checkLid() async {
        // Closed or open.
        let isClosed = await lid.isClosed()
        // Turned off meanwhile.
        guard !Task.isCancelled else { return }
        // It just closed, and that's wanted.
        if isClosed == true, disconnected == nil, context.settings[LidAwakeSettings.disconnectsInputs] {
            // Remembered for later.
            disconnected = inputs.disconnectAll()
        } else if isClosed == false {
            // Open again.
            connectInputs()
        }
    }

    /// Connects what was disconnected.
    private func connectInputs() {
        // Only if anything was.
        if let disconnected, !disconnected.isEmpty { inputs.reconnect(disconnected) }
        // Nothing left.
        disconnected = nil
    }

    /// The helper went away, and the Mac sleeps as usual again.
    private func helperWasLost() {
        // Only if it was on.
        guard state.isOn else { return }
        // Off.
        turnedOff()
        // Worth knowing before closing the lid.
        say(
            String(localized: "The helper stopped, so your Mac sleeps when the lid closes", bundle: .texts),
            symbol: "exclamationmark.triangle")
    }

    /// Shows or removes the icon beside the notch.
    private func updateStatus() {
        // Whether it should be there.
        let wanted = state.isOn && context.settings[LidAwakeSettings.showsStatus]
        // Shown.
        if wanted, statusToken == nil {
            // A Mac on the leading side, like Keep Awake's cup.
            statusToken = context.showStatus(
                IslandStatusItem(
                    id: "lidAwake.on", systemImage: "laptopcomputer", side: .leading,
                    accessibilityLabel: String(localized: "Staying awake with the lid closed", bundle: .texts)))
        } else if !wanted, let token = statusToken {
            // Gone.
            context.resources.release(token)
            // Forgotten.
            statusToken = nil
        }
    }

    /// Shows a popup.
    /// - Parameters:
    ///   - text: The words.
    ///   - symbol: The picture.
    private func say(_ text: String, symbol: String) {
        // Briefly.
        context.showPopup(IslandPopup(systemImage: symbol, title: text, duration: 4))
    }

    /// The page: when it stops, mice and keyboards, and the helper.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Built in its own file.
        LidAwakeSettingsPage.make(context)
    }
}
