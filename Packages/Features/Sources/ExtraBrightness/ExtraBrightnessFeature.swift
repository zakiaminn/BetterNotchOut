// AppKit provides the wake notification.
import AppKit
// NotchKit provides the feature protocol, header buttons and commands.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge changes the picture and reads the battery.
import SystemBridge

/// The Extra Brightness feature's settings.
enum ExtraBrightnessSettings {
    /// How much of the extra brightness to use, 0…1.
    static let strength = SettingKey<Double>("extraBrightness.strength", default: 0.7)
    /// Turn it off when the charger is unplugged.
    static let needsCharger = SettingKey<Bool>("extraBrightness.needsCharger", default: false)
}

/// Whether the extra brightness is on, for the header button.
@MainActor
@Observable
final class ExtraBrightnessModel {
    /// Whether it's on.
    var isOn = false
}

/// Pushes XDR and HDR displays past their usual brightness (DISP-04).
///
/// It costs power and makes heat, so it never starts by itself, says so when it starts on battery,
/// and stops when the Mac gets hot or the battery runs low.
@MainActor
final class ExtraBrightnessFeature: Feature {
    /// Stable key; also names its settings (`extraBrightness.*`).
    static let id: FeatureID = "extraBrightness"
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Extra Brightness", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Make XDR and HDR displays brighter than macOS lets you, for example in the sun.",
            bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .onOff("extraBrightness")
    /// Turns it on or off; no keys until the user records some.
    static let shortcut = FeatureShortcut(id, "toggle")
    /// The most the picture is brightened: what these displays keep up for long.
    static let most = 1.6
    /// How often to look at the displays, the heat and the battery while it's on.
    static let interval: TimeInterval = 2
    /// The battery level it stops at.
    static let lowBattery = 20

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Asks the screens.
    private let range: any BrightRange
    /// Brightens the picture.
    private let gamma: any GammaControlling
    /// Reads the battery.
    private let power: any PowerSourceReading
    /// How hot the Mac is.
    private let heat: @MainActor () -> ProcessInfo.ThermalState
    /// Whether it's on.
    let model = ExtraBrightnessModel()
    /// What each picture is brightened by now.
    private var factors: [CGDirectDisplayID: Double] = [:]
    /// The clock while it's on.
    private var timerToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real screens.
        self.init(
            context: context, range: ScreenBrightRange(), gamma: GammaBridge.shared, power: PowerSourceBridge.shared,
            heat: { ProcessInfo.processInfo.thermalState })
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - range: Asks the screens.
    ///   - gamma: Brightens the picture.
    ///   - power: Reads the battery.
    ///   - heat: How hot the Mac is.
    init(
        context: FeatureContext, range: any BrightRange, gamma: any GammaControlling, power: any PowerSourceReading,
        heat: @escaping @MainActor () -> ProcessInfo.ThermalState
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.range = range
        // Kept.
        self.gamma = gamma
        // Kept.
        self.power = power
        // Kept.
        self.heat = heat
    }

    /// Adds the button, the command and the shortcut. The displays stay as they are.
    func start() async throws {
        // On or off from the header.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "extraBrightness", title: Self.displayName, systemImage: "sun.max",
                activeSystemImage: "sun.max.fill", isActive: { [model] _ in model.isOn }
            ) { [weak self] _ in self?.toggle() })
        // From the palette.
        context.addCommands { [weak self] in
            // One command.
            [
                IslandCommand(
                    id: "extraBrightness.toggle",
                    title: self?.model.isOn == true
                        ? String(localized: "Turn Extra Brightness Off", bundle: .texts)
                        : String(localized: "Turn Extra Brightness On", bundle: .texts), systemImage: "sun.max",
                    keywords: ["xdr", "hdr", "nits", "display", "sun"]
                ) { self?.toggle() }
            ]
        }
        // By keys.
        context.onShortcut(Self.shortcut) { [weak self] in self?.toggle() }
        // A new strength shows at once.
        context.onSettingChange(ExtraBrightnessSettings.strength) { [weak self] _ in self?.tickSoon() }
        // macOS sets pictures back after sleep, and when displays come and go.
        context.resources.observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) {
            [weak self] in self?.factors = [:]
        }
        // The layout too.
        context.resources.observe(NSApplication.didChangeScreenParametersNotification, in: .default) { [weak self] in
            // Set again at the next look.
            self?.factors = [:]
        }
        // Dark again with the feature.
        context.resources.track(.window) { [range] in range.release() }
        // Note the start.
        context.logger.info("extra brightness started")
    }

    /// Puts every picture back and removes the button.
    func stop() async {
        // Everything, with the dots.
        context.resources.releaseAll()
        // Off.
        (model.isOn, timerToken, factors) = (false, nil, [:])
        // As macOS had it.
        await gamma.restore(owner: Self.id.rawValue)
        // Note the stop.
        context.logger.info("extra brightness stopped")
    }

    /// Turns it on or off.
    func toggle() {
        // The other way round.
        if model.isOn { turnOff() } else { turnOn() }
    }

    /// Turns it on.
    private func turnOn() {
        // Nothing here can go brighter.
        guard !range.screens().isEmpty else {
            // Say so.
            say(String(localized: "No display here can go brighter", bundle: .texts), symbol: "sun.max")
            // Still off.
            return
        }
        // On.
        model.isOn = true
        // Asked for.
        range.hold()
        // Keeps asking, and keeps an eye on heat and battery.
        timerToken = context.resources.repeating(every: Self.interval, leeway: 0.1) { [weak self] in self?.tickSoon() }
        // In the background.
        context.resources.task { [weak self] in
            // The first look; it may end it right away.
            await self?.tick()
            // On battery, what it costs.
            guard let self, self.model.isOn, await self.power.battery()?.isPluggedIn == false else { return }
            // Said once.
            self.say(
                String(localized: "Extra brightness drains the battery faster", bundle: .texts), symbol: "sun.max.fill"
            )
        }
    }

    /// Turns it off.
    private func turnOff() {
        // Off.
        model.isOn = false
        // No more looks.
        if let timerToken { context.resources.release(timerToken) }
        // Forgotten.
        (timerToken, factors) = (nil, [:])
        // Not asked for any more.
        range.release()
        // Every picture as it was; finished even if the feature stops meanwhile.
        Task { [gamma] in await gamma.restore(owner: Self.id.rawValue) }
    }

    /// Looks in the background.
    private func tickSoon() {
        // Gone when the feature stops.
        context.resources.task { [weak self] in await self?.tick() }
    }

    /// Looks at the heat, the battery and the screens, and brightens the pictures to match.
    func tick() async {
        // Only while it's on.
        guard model.isOn else { return }
        // Hot.
        guard heat().rawValue < ProcessInfo.ThermalState.serious.rawValue else {
            // Off, and why.
            return stopWith(String(localized: "Extra brightness is off: your Mac is hot", bundle: .texts))
        }
        // The battery.
        if let battery = await power.battery(), !battery.isPluggedIn {
            // Only with the charger.
            if context.settings[ExtraBrightnessSettings.needsCharger] {
                // Off, and why.
                return stopWith(String(localized: "Extra brightness is off: the charger is unplugged", bundle: .texts))
            }
            // Running out.
            if battery.percent <= Self.lowBattery {
                // Off, and why.
                return stopWith(String(localized: "Extra brightness is off: the battery is low", bundle: .texts))
            }
        }
        // Turned off meanwhile.
        guard model.isOn else { return }
        // Kept asking.
        range.hold()
        // How much of it the user wants.
        let strength = context.settings[ExtraBrightnessSettings.strength]
        // Each screen.
        for screen in range.screens() {
            // As far as it goes right now.
            let factor = Self.factor(headroom: screen.headroom, strength: strength)
            // Close enough.
            if let current = factors[screen.id], abs(current - factor) < 0.01 { continue }
            // Remembered.
            factors[screen.id] = factor
            // Brightened.
            await gamma.setFactor(factor, owner: Self.id.rawValue, of: screen.id)
            // Turned off while that was under way: put it back.
            if !model.isOn { await gamma.restore(owner: Self.id.rawValue) }
        }
    }

    /// What a picture is multiplied by.
    /// - Parameters:
    ///   - headroom: How many times brighter than white the screen goes right now.
    ///   - strength: How much of that to use, 0…1.
    static func factor(headroom: Double, strength: Double) -> Double {
        // Never past what the screen shows, or bright parts would melt together.
        let top = min(max(headroom, 1), most)
        // Part of the way.
        return 1 + (top - 1) * min(max(strength, 0), 1)
    }

    /// Turns it off and says why.
    /// - Parameter reason: Why.
    private func stopWith(_ reason: String) {
        // Off already.
        guard model.isOn else { return }
        // Off.
        turnOff()
        // Why.
        say(reason, symbol: "sun.max.trianglebadge.exclamationmark")
    }

    /// Shows a popup.
    /// - Parameters:
    ///   - text: What to say.
    ///   - symbol: The picture.
    private func say(_ text: String, symbol: String) {
        // Long enough to read.
        context.showPopup(IslandPopup(systemImage: symbol, title: text, duration: 4))
    }

    /// The page: how bright, and when to stop.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The section.
        let options = String(localized: "Options", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "sun.max",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // How bright.
                SettingsRow(
                    id: "strength", title: String(localized: "Strength", bundle: .texts), section: options,
                    keywords: ["brightness", "nits", "slider"]
                ) {
                    // Part of what the display can do.
                    NumberSliderRow(
                        settings: settings, key: ExtraBrightnessSettings.strength,
                        title: String(localized: "Strength", bundle: .texts), range: 0.1...1, step: 0.1,
                        format: { ReadingText.percent($0) })
                },
                // The charger.
                SettingsRow(
                    id: "needsCharger", title: String(localized: "Only with the charger connected", bundle: .texts),
                    section: options, keywords: ["battery", "power"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: ExtraBrightnessSettings.needsCharger,
                        title: String(localized: "Only with the charger connected", bundle: .texts),
                        detail: String(
                            localized:
                                "Extra brightness uses a lot of power and makes your Mac warm. It turns off by itself when your Mac gets hot or the battery is at 20%.",
                            bundle: .texts))
                },
                // The keys.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Turn on or off", bundle: .texts), section: options,
                    keywords: ["keyboard", "shortcut", "keys"]
                ) {
                    // The recorder.
                    FeatureShortcutRow(
                        name: shortcut.rawValue, title: String(localized: "Turn on or off", bundle: .texts))
                },
            ])
    }
}
