// AppKit provides sounds and System Settings.
import AppKit
// NotchKit provides the feature protocol, cards and popups.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the glow's colors.
import SwiftUI
// SystemBridge reads the battery and the processes.
import SystemBridge

/// The Battery feature's settings.
enum BatterySettings {
    /// Warn when the battery runs low.
    static let alertsLow = SettingKey<Bool>("battery.alertsLow", default: true)
    /// At this percentage.
    static let lowLevel = SettingKey<Double>("battery.lowLevel", default: 20)
    /// Say when the charger comes and goes.
    static let alertsPlugged = SettingKey<Bool>("battery.alertsPlugged", default: true)
    /// Say when the battery is charged.
    static let alertsCharged = SettingKey<Bool>("battery.alertsCharged", default: false)
    /// To this percentage.
    static let chargedLevel = SettingKey<Double>("battery.chargedLevel", default: 80)
    /// Warn when an app keeps the processor busy on battery.
    static let alertsDrain = SettingKey<Bool>("battery.alertsDrain", default: false)
    /// Light up the screen's edges with an alert.
    static let glows = SettingKey<Bool>("battery.glows", default: false)
    /// Play a sound with an alert.
    static let playsSound = SettingKey<Bool>("battery.playsSound", default: false)
    /// Show the battery in the menu bar.
    static let showsInMenuBar = SettingKey<Bool>("battery.showsInMenuBar", default: false)
}

/// The battery, for the card and the menu bar.
@MainActor
@Observable
final class BatteryModel {
    /// The last reading; nil on Macs without a battery.
    var battery: BatteryDetails?
    /// Whether Low Power Mode is on.
    var isLowPower = false
}

/// Battery details, alerts and a menu bar battery (BAT-01, BAT-02, BAT-03). macOS says when the
/// battery changes, so nothing is polled; only the optional look for busy apps has a clock, and only
/// while the Mac runs on battery.
@MainActor
final class BatteryFeature: Feature {
    /// Stable key; also names its settings (`battery.*`).
    static let id: FeatureID = "battery"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Battery", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "See your Mac's battery in detail, and hear when it's low, charged, or drained by an app.",
            bundle: .texts)
    }
    /// How often to look for busy apps.
    static let drainInterval: TimeInterval = 60

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Reads the battery.
    private let power: any PowerSourceReading
    /// Reads the processes.
    private let stats: any SystemStatsReading
    /// Reads the accessories' batteries.
    private let devices: any DeviceBatteryReading
    /// Lights up the screens.
    private let glow: any ScreenGlowing
    /// What's shown.
    let model = BatteryModel()
    /// The menu bar battery.
    private let menuBar: BatteryMenuBar
    /// Which alerts to show.
    private var rules = BatteryRules()
    /// Who's busy.
    private var drain = DrainWatch()
    /// When the processes were last looked at.
    private var lastLook: ContinuousClock.Instant?
    /// The clock for that.
    private var drainToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real Mac.
        self.init(
            context: context, power: PowerSourceBridge.shared, stats: SystemStatsBridge.shared,
            devices: IOKitBatteryReader(), glow: ScreenGlow())
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - power: Reads the battery.
    ///   - stats: Reads the processes.
    ///   - devices: Reads the accessories' batteries.
    ///   - glow: Lights up the screens.
    init(
        context: FeatureContext, power: any PowerSourceReading, stats: any SystemStatsReading,
        devices: any DeviceBatteryReading, glow: any ScreenGlowing
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.power = power
        // Kept.
        self.stats = stats
        // Kept.
        self.devices = devices
        // Kept.
        self.glow = glow
        // Shows the model.
        menuBar = BatteryMenuBar(
            model: model, readDevices: { await devices.batteries() },
            openSettings: {
                // macOS's own page.
                if let page = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                    // Opened.
                    NSWorkspace.shared.open(page)
                }
            })
    }

    /// Reads the battery, then waits for macOS to say it changed.
    func start() async throws {
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "battery.card", title: String(localized: "Battery", bundle: .texts),
                systemImage: "battery.100percent", order: 98, defaultSpan: .wide
            ) { [weak self, model] span in
                // The details, read again while it's open.
                BatteryCard(model: model, span: span) { await self?.read() }
            })
        // The menu bar item goes with the feature.
        context.resources.track(.registration) { [menuBar] in menuBar.remove() }
        // A glow too.
        context.resources.track(.window) { [glow] in glow.cancel() }
        // What's there now.
        await read()
        // Each change macOS announces.
        context.resources.task { [weak self, power] in
            // Until the feature stops.
            for await _ in power.changes() {
                // Read.
                await self?.read()
            }
        }
        // Low Power Mode colors the menu bar battery.
        context.resources.observe(.NSProcessInfoPowerStateDidChange, in: .default) { [weak self] in
            // Drawn again.
            self?.updateLowPower()
        }
        // The menu bar battery comes and goes with its setting.
        context.onSettingChange(BatterySettings.showsInMenuBar) { [weak self] _ in self?.updateMenuBar() }
        // The clock for busy apps too.
        context.onSettingChange(BatterySettings.alertsDrain) { [weak self] _ in self?.followDrain() }
        // Note the start.
        context.logger.info("battery started")
        // The lock screen, the desktop widgets and the pet can know about the battery.
        context.offerGlance(
            \.battery,
            GlanceSource(read: { [model] in
                // Nothing on a Mac without one.
                model.battery.map { battery in
                    // With the time left or to full.
                    BatteryGlance(
                        percent: battery.percent, isCharging: battery.isCharging, isPluggedIn: battery.isPluggedIn,
                        detail: BatteryText.time(battery) ?? "")
                }
            }))
    }

    /// Removes the card, the menu bar item and the clock.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forgotten.
        drainToken = nil
        // Starts over next time.
        (rules, drain, lastLook) = (BatteryRules(), DrainWatch(), nil)
        // Note the stop.
        context.logger.info("battery stopped")
    }

    /// Reads the battery and says what's worth saying.
    private func read() async {
        // The reading.
        let battery = await power.battery()
        // Stopped meanwhile.
        guard !Task.isCancelled else { return }
        // Only real changes reach the views.
        if model.battery != battery { model.battery = battery }
        // The menu bar.
        updateLowPower()
        // Busy apps only matter on battery.
        followDrain()
        // No battery, nothing to say.
        guard let battery else { return }
        // What the user wants to hear about.
        let settings = context.settings
        // Compared with before.
        let alerts = rules.check(
            battery,
            options: BatteryAlertOptions(
                low: settings[BatterySettings.alertsLow] ? Int(settings[BatterySettings.lowLevel]) : nil,
                charged: settings[BatterySettings.alertsCharged] ? Int(settings[BatterySettings.chargedLevel]) : nil,
                plugged: settings[BatterySettings.alertsPlugged]))
        // Each one.
        for alert in alerts { say(alert) }
    }

    /// Shows an alert.
    /// - Parameter alert: The alert.
    private func say(_ alert: BatteryAlert) {
        // By kind.
        switch alert {
        // Running out.
        case .low(let battery):
            // How much, and for how long.
            say(
                String(localized: "Battery low: \(battery.percent)%", bundle: .texts), battery,
                symbol: "battery.25percent", color: .red)
        // Enough.
        case .charged(let battery):
            // How much.
            say(
                String(localized: "Battery charged to \(battery.percent)%", bundle: .texts), nil,
                symbol: "battery.100percent.bolt", color: .green)
        // The charger came.
        case .pluggedIn(let battery):
            // How much, and until when.
            say(
                String(localized: "Plugged in, \(battery.percent)%", bundle: .texts), battery, symbol: "powerplug",
                color: .green)
        // The charger went.
        case .unplugged(let battery):
            // How much, and for how long.
            say(
                String(localized: "On battery, \(battery.percent)%", bundle: .texts), battery,
                symbol: BatteryText.symbol(battery), color: .orange)
        }
    }

    /// Shows a popup, with a glow and a sound if wanted.
    /// - Parameters:
    ///   - text: What to say.
    ///   - battery: Adds the time left, if macOS knows it.
    ///   - symbol: The picture.
    ///   - color: The glow's color.
    private func say(_ text: String, _ battery: BatteryDetails?, symbol: String, color: Color) {
        // With the time, if there is one.
        let title = battery.flatMap(BatteryText.time).map { "\(text) · \($0)" } ?? text
        // Beside the notch.
        context.showPopup(IslandPopup(systemImage: symbol, title: title, duration: 4, group: "battery"))
        // Around the screen.
        if context.settings[BatterySettings.glows] { glow.glow(color) }
        // To hear.
        if context.settings[BatterySettings.playsSound] { NSSound(named: color == .red ? "Sosumi" : "Glass")?.play() }
    }

    /// Takes over whether Low Power Mode is on.
    private func updateLowPower() {
        // Only real changes reach the views.
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        // Changed.
        if model.isLowPower != isLowPower { model.isLowPower = isLowPower }
        // Drawn again.
        updateMenuBar()
    }

    /// Shows, draws or removes the menu bar battery.
    private func updateMenuBar() {
        // Wanted.
        if context.settings[BatterySettings.showsInMenuBar] {
            // There.
            menuBar.install()
            // With the current level.
            menuBar.refresh()
        } else {
            // Gone.
            menuBar.remove()
        }
    }

    /// Runs the clock for busy apps while it's wanted and the Mac runs on battery.
    private func followDrain() {
        // Whether it should run.
        let wanted = context.settings[BatterySettings.alertsDrain] && model.battery?.isPluggedIn == false
        // Start.
        if wanted, drainToken == nil {
            // Every minute, whenever it suits macOS.
            drainToken = context.resources.repeating(every: Self.drainInterval, leeway: 0.2) { [weak self] in
                // Off the main thread.
                self?.context.resources.task { await self?.lookForDrain() }
            }
        } else if !wanted, let token = drainToken {
            // Stop.
            context.resources.release(token)
            // Forgotten.
            drainToken = nil
            // Starts over next time.
            (drain, lastLook) = (DrainWatch(), nil)
        }
    }

    /// Looks for an app that keeps the processor busy.
    /// - Parameter seconds: How long ago the last look was; nil for the real time.
    func lookForDrain(after seconds: Double? = nil) async {
        // Every process.
        let samples = await stats.processes()
        // Stopped, or plugged in meanwhile.
        guard !Task.isCancelled, drainToken != nil else { return }
        // The time.
        let now = ContinuousClock.now
        // Since the last look.
        let passed = seconds ?? lastLook.map { Double(($0.duration(to: now)).components.seconds) } ?? 0
        // Remembered.
        lastLook = now
        // The busiest one that just crossed the line; itself doesn't count.
        guard
            let busy = drain.check(samples, seconds: passed).first(where: {
                // Somebody else.
                $0.id != ProcessInfo.processInfo.processIdentifier
            })
        else { return }
        // Who it is.
        say(
            String(localized: "\(busy.name) is using a lot of battery", bundle: .texts), nil,
            symbol: "bolt.trianglebadge.exclamationmark", color: .orange)
    }

    /// The page: alerts, how they show, and the menu bar.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Built in its own file.
        BatterySettingsPage.make(context)
    }
}
