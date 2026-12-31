// AppKit provides the wake notification.
import AppKit
// NotchKit provides the feature protocol, header buttons and commands.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's type.
import SwiftUI
// SystemBridge changes the picture and reads the battery and the displays' presets.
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
    /// Whether macOS gave no extra brightness the last time, so it went off by itself. For the settings page.
    var wasRefused = false
}

/// Pushes XDR and HDR displays past their usual brightness (DISP-04).
///
/// It costs power and makes heat, so it never starts by itself, says so when it starts on battery,
/// and stops when the Mac gets hot or the battery runs low. It also stops, with the reason, when the display
/// has no extra brightness to give: a button that's on always means a brighter picture.
@MainActor
final class ExtraBrightnessFeature: Feature {
    /// Stable key; also names its settings (`extraBrightness.*`).
    static let id: FeatureID = "extraBrightness"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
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
    /// How many looks in a row may find no room above white before it gives up. macOS lets the brightness up
    /// within two seconds; the rest is for a slow start, and for a moment without it.
    static let patience = 5

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Asks the screens.
    private let range: any BrightRange
    /// Finds the screens that can be brightened, or why there are none.
    private let survey: ScreenSurvey
    /// Brightens the picture.
    private let gamma: any GammaControlling
    /// Reads the battery.
    private let power: any PowerSourceReading
    /// How hot the Mac is.
    private let heat: @MainActor () -> ProcessInfo.ThermalState
    /// The time between two looks.
    private let interval: TimeInterval
    /// Whether it's on.
    let model = ExtraBrightnessModel()
    /// What each picture is brightened by now.
    private var factors: [CGDirectDisplayID: Double] = [:]
    /// The clock while it's on.
    private var timerToken: ResourceLedger.Token?
    /// How many looks in a row found no room above white.
    private var emptyLooks = 0

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real screens.
        self.init(
            context: context, range: ScreenBrightRange(), presets: DisplayPresetBridge.shared,
            gamma: GammaBridge.shared, power: PowerSourceBridge.shared,
            heat: { ProcessInfo.processInfo.thermalState })
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - range: Asks the screens.
    ///   - presets: Reads the displays' presets.
    ///   - gamma: Brightens the picture.
    ///   - power: Reads the battery.
    ///   - heat: How hot the Mac is.
    ///   - interval: The time between two looks; tests that count looks do them all themselves.
    init(
        context: FeatureContext, range: any BrightRange, presets: any DisplayPresetReading,
        gamma: any GammaControlling, power: any PowerSourceReading,
        heat: @escaping @MainActor () -> ProcessInfo.ThermalState,
        interval: TimeInterval = ExtraBrightnessFeature.interval
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.range = range
        // The same screens, with their presets.
        survey = ScreenSurvey(range: range, reader: presets)
        // Kept.
        self.gamma = gamma
        // Kept.
        self.power = power
        // Kept.
        self.heat = heat
        // Kept.
        self.interval = interval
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
        // While the screen is locked, asleep or covered, macOS takes the brightness away; that's no answer.
        context.resources.own(context.screenLock.follow { [weak self] _ in self?.emptyLooks = 0 })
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
        // On, and nothing is known about how it goes.
        (model.isOn, model.wasRefused, emptyLooks) = (true, false, 0)
        // Keeps asking, and keeps an eye on heat and battery.
        timerToken = context.resources.repeating(every: interval, leeway: 0.1) { [weak self] in
            // One of the looks that count.
            self?.tickSoon(isRegular: true)
        }
        // In the background.
        context.resources.task { [weak self] in
            // The screens and their presets; the user may have chosen another one a moment ago.
            guard let limit = await self?.survey.look(fresh: true).limit else {
                // Something can go brighter.
                await self?.begin()
                // On its way.
                return
            }
            // Nothing can: off again, and why.
            self?.stop(for: limit)
        }
    }

    /// Takes the first look, and warns about the battery.
    private func begin() async {
        // The first look; it may end it right away.
        await tick()
        // On battery, what it costs.
        guard model.isOn, await power.battery()?.isPluggedIn == false else { return }
        // Said once.
        say(String(localized: "Extra brightness drains the battery faster", bundle: .texts), symbol: "sun.max.fill")
    }

    /// Turns it off.
    private func turnOff() {
        // Off.
        model.isOn = false
        // No more looks.
        if let timerToken { context.resources.release(timerToken) }
        // Forgotten.
        (timerToken, factors, emptyLooks) = (nil, [:], 0)
        // Not asked for any more.
        range.release()
        // Every picture as it was; finished even if the feature stops meanwhile.
        Task { [gamma] in await gamma.restore(owner: Self.id.rawValue) }
    }

    /// Looks in the background.
    /// - Parameter isRegular: Whether the clock asked for it.
    private func tickSoon(isRegular: Bool = false) {
        // Gone when the feature stops.
        context.resources.task { [weak self] in await self?.tick(isRegular: isRegular) }
    }

    /// Looks at the heat, the battery and the screens, and brightens the pictures to match.
    /// - Parameter isRegular: Whether the clock asked for it. Only those looks are counted, since moving the
    ///   strength slider asks for many in a second.
    func tick(isRegular: Bool = false) async {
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
        // What the screens allow now.
        let finding = await survey.look()
        // Turned off meanwhile.
        guard model.isOn else { return }
        // The user chose a preset that ends at white. No screens at all is something else: a shut lid opens again.
        if case .preset = finding.limit, let limit = finding.limit { return stop(for: limit) }
        // Nothing for a while.
        if isRegular, givesUp(on: finding.screens) {
            // Perhaps because of a preset; else macOS keeps the reason to itself.
            let reason = await survey.look(fresh: true).limit ?? .macOS
            // Off, and why.
            return stop(for: reason)
        }
        // How much of it the user wants.
        let strength = context.settings[ExtraBrightnessSettings.strength]
        // Each screen.
        for screen in finding.screens {
            // As far as it goes right now.
            let factor = Self.factor(headroom: screen.headroom, strength: strength)
            // Close enough.
            if let current = factors[screen.id], abs(current - factor) < 0.01 { continue }
            // Kept in macOS's log when it begins or ends, for whoever wants to know what a screen allowed.
            if ((factors[screen.id] ?? 1) > 1) != (factor > 1) {
                // Only numbers.
                context.logger.notice(
                    "display \(screen.id, privacy: .public) allows \(screen.headroom, privacy: .public) of \(screen.ceiling, privacy: .public), brightened by \(factor, privacy: .public)"
                )
            }
            // Remembered.
            factors[screen.id] = factor
            // Brightened.
            await gamma.setFactor(factor, owner: Self.id.rawValue, of: screen.id)
            // Turned off while that was under way: put it back.
            if !model.isOn { await gamma.restore(owner: Self.id.rawValue) }
        }
    }

    /// Whether the screens have had no room above white for so long that there won't be any.
    /// - Parameter screens: The screens that should have some.
    private func givesUp(on screens: [BrightScreen]) -> Bool {
        // Behind the lock screen, asleep or with the lid shut there's nothing to see either way.
        let isHidden = context.screenLock.isCovered || context.screenLock.isDisplayAsleep || screens.isEmpty
        // One more, or from the start.
        emptyLooks = isHidden || screens.contains(where: \.hasRoom) ? 0 : emptyLooks + 1
        // Long enough.
        return emptyLooks >= Self.patience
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

    /// Turns it off because no display can go brighter, and says why.
    /// - Parameter limit: What's in the way.
    private func stop(for limit: BrightnessLimit) {
        // Off already.
        guard model.isOn else { return }
        // For whoever reads the log.
        context.logger.notice("extra brightness went off: \(String(describing: limit), privacy: .public)")
        // Each reason.
        switch limit {
        // This Mac has no such display.
        case .noDisplay:
            // Said.
            stopWith(String(localized: "No display here can go brighter", bundle: .texts))
        // macOS said no.
        case .macOS:
            // For the page.
            model.wasRefused = true
            // Said.
            stopWith(String(localized: "macOS allows no extra brightness right now", bundle: .texts))
        // The user can do something about it.
        case .preset(let current, let brighter):
            // Off.
            turnOff()
            // What, and where.
            showPresetCard(current: current, brighter: brighter)
        }
    }

    /// Shows which preset is in the way and which one isn't, with a button to System Settings.
    /// - Parameters:
    ///   - current: The preset the display is in.
    ///   - brighter: The one to choose.
    private func showPresetCard(current: DisplayPreset, brighter: DisplayPreset) {
        // To take it down after a click.
        let id = UUID()
        // The card with its button.
        let card = IslandPopupCard(size: PresetCard.size) { [weak self] in
            // Type-erased for the popup.
            AnyView(
                PresetCard(current: current, brighter: brighter) {
                    // The popup is done.
                    self?.context.dismissPopup(id: id)
                    // Where the preset is chosen.
                    DisplaySettings.open()
                })
        }
        // Long enough to read; it waits while the pointer is on it.
        context.showPopup(
            IslandPopup(
                systemImage: "sun.max.trianglebadge.exclamationmark", title: PresetCard.title, duration: 10,
                card: card, id: id))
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
        // Looks at the displays while the page is open.
        let survey = ScreenSurvey(range: ScreenBrightRange(), reader: DisplayPresetBridge.shared)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "sun.max",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Whether the display can do it at all.
                SettingsRow(
                    id: "limit", title: String(localized: "What your display allows", bundle: .texts),
                    keywords: ["preset", "reference mode", "xdr", "hdr", "nits"]
                ) {
                    // One sentence, and the way to another preset.
                    BrightnessLimitRow(survey: survey, model: (context.running as? ExtraBrightnessFeature)?.model)
                },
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
