// Foundation provides time intervals.
import Foundation
// NotchKit provides the feature protocol, tabs, commands and the helper.
import NotchKit
// SystemBridge provides the fans and the temperature.
import SystemBridge

/// Fan speeds: automatic, at least a set speed, or by temperature (BAT-06, beta). The helper holds
/// the fans and gives them back when the app goes away, when it gets too hot, and when asked.
///
/// The temperature is only looked at while a fan follows a curve; with every fan on Auto there's
/// nothing running at all.
@MainActor
final class FansFeature: Feature {
    /// Stable key; also names its settings (`fans.*`).
    static let id: FeatureID = "fans"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Fans (beta)", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Run the fans faster than macOS would, at a set speed or by temperature.", bundle: .texts)
    }
    /// How often a curve looks at the temperature, in seconds.
    static let curveInterval: TimeInterval = 4
    /// How often the open tab reads the fans.
    static let followInterval: Duration = .seconds(2)
    /// How long to wait for the next change, so a moving slider sends one command.
    static let settling: Duration = .milliseconds(300)
    /// Smaller changes of a curve aren't worth a command, in shares of the fan's range.
    static let smallestStep = 0.03

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Reads the fans.
    private let reader: any FanReadingSource
    /// Reads the temperature.
    private let sensors: any TemperatureSensing
    /// Holds the fans.
    private let helper: HelperController
    /// How long to wait for the next change.
    private let settling: Duration
    /// What's shown.
    let model: FansModel
    /// The speeds the helper holds, by fan.
    private(set) var held: [Int: Int] = [:]
    /// The change that's waiting.
    private var pending: ResourceLedger.Token?
    /// The curves' clock.
    private var curveToken: ResourceLedger.Token?
    /// Whether fans are being set; the next look waits for the clock.
    private var isSteering = false
    /// Whether something changed meanwhile.
    private var steersAgain = false

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real Mac.
        self.init(
            context: context, reader: SMCBridge.shared, sensors: TemperatureSensors.forThisMac, helper: .shared,
            settling: Self.settling)
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - reader: Reads the fans.
    ///   - sensors: Reads the temperature.
    ///   - helper: Holds the fans.
    ///   - settling: How long to wait for the next change.
    init(
        context: FeatureContext, reader: any FanReadingSource, sensors: any TemperatureSensing,
        helper: HelperController, settling: Duration
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.reader = reader
        // Kept.
        self.sensors = sensors
        // Kept.
        self.helper = helper
        // Kept.
        self.settling = settling
        // Nothing read yet.
        model = FansModel(helper: helper)
    }

    /// Adds the tab and the commands, and takes up the choices made before.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: "fans", title: String(localized: "Fans", bundle: .texts), systemImage: "fan", order: 90,
                preferredHeight: 210
            ) { [weak self, model] in
                // Every fan.
                FansTab(
                    model: model, follow: { await self?.follow() },
                    choose: { fan, choice in self?.choose(choice, for: fan) })
            })
        // From the palette and everywhere else commands go.
        context.addCommands { [weak self] in
            // Both.
            [
                IslandCommand(
                    id: "fans.automatic", title: String(localized: "Fans: Automatic", bundle: .texts),
                    systemImage: "fan", keywords: ["fan", "cooling", "auto"]
                ) { self?.chooseForAll(FanMode.automatic) },
                IslandCommand(
                    id: "fans.full", title: String(localized: "Fans: Full Speed", bundle: .texts),
                    systemImage: "fan.fill", keywords: ["fan", "cooling", "max", "noise"]
                ) { self?.chooseForAll(FanMode.manual, share: 1) },
            ]
        }
        // A helper that just arrived knows nothing yet.
        context.resources.own(
            helper.onInstall { [weak self] in
                // It holds nothing.
                self?.held = [:]
                // Until it's told.
                self?.steerSoon()
            })
        // One that went away gave the fans back.
        context.resources.own(helper.onLoss { [weak self] in self?.helperWasLost() })
        // What was chosen before.
        model.choices = FanSettings.read(context.settings)
        // Taken up again.
        if model.isActive { steerSoon() }
        // Note the start.
        context.logger.info("fans started")
    }

    /// Gives the fans back and removes everything.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forgotten.
        (pending, curveToken) = (nil, nil)
        // Held by us.
        let fans = held.keys.sorted()
        // Not any more.
        held = [:]
        // The firmware's. Should this fail, the helper does it by itself once the app is gone.
        for fan in fans { await helper.perform(.releaseFan(index: fan)) }
        // Note the stop.
        context.logger.info("fans stopped")
    }

    /// Changes what's wanted of a fan.
    /// - Parameters:
    ///   - choice: The choice.
    ///   - fan: The fan.
    func choose(_ choice: FanChoice, for fan: Int) {
        // Shown.
        model.choices[fan] = choice
        // Remembered.
        FanSettings.write(model.choices, to: context.settings)
        // Done in a moment.
        steerSoon()
    }

    /// Changes every fan.
    /// - Parameters:
    ///   - mode: Who decides.
    ///   - share: The set speed; nil leaves it.
    private func chooseForAll(_ mode: FanMode, share: Double? = nil) {
        // In the background: the fans may not have been read yet.
        context.resources.task { [weak self] in
            // Which ones there are.
            guard let self, let fans = await self.read(), !fans.isEmpty else { return }
            // Each one.
            for fan in fans {
                // As it is now.
                var choice = self.model.choice(for: fan.id)
                // Changed.
                choice.mode = mode
                // With its speed.
                if let share { choice.share = share }
                // Sent.
                self.choose(choice, for: fan.id)
            }
        }
    }

    /// Reads the fans.
    /// - Returns: The fans, or nil when the feature stopped meanwhile.
    private func read() async -> [FanReading]? {
        // The reading.
        let fans = await reader.fans()
        // Stopped meanwhile.
        guard !Task.isCancelled else { return nil }
        // Shown.
        model.fans = fans
        // Read.
        return fans
    }

    /// Reads the fans until it's cancelled.
    private func follow() async {
        // As long as the tab is open.
        while !Task.isCancelled {
            // The speeds.
            _ = await read()
            // Whether it's too hot, or whether the helper is missing.
            if model.isActive { await helper.refresh() }
            // A little later.
            try? await Task.sleep(for: Self.followInterval)
        }
    }

    /// Sets the fans once the choices stop changing.
    private func steerSoon() {
        // Instead of the one before.
        if let pending { context.resources.release(pending) }
        // In the background.
        pending = context.resources.task { [weak self, settling] in
            // The next change replaces this one.
            guard (try? await Task.sleep(for: settling)) != nil else { return }
            // Nothing else came.
            self?.startSteering()
        }
        // The clock only runs for curves.
        followCurves()
    }

    /// Sets the fans in a task of its own, so the next change can't cut it short halfway.
    private func startSteering() {
        // In the background.
        context.resources.task { [weak self] in await self?.steer() }
    }

    /// Runs the clock while a fan follows a curve.
    private func followCurves() {
        // Whether one does.
        let wanted = model.choices.values.contains { $0.mode == .curve }
        // Start.
        if wanted, curveToken == nil {
            // Every few seconds.
            curveToken = context.resources.repeating(every: Self.curveInterval, leeway: 0.2) { [weak self] in
                // Off the main thread.
                self?.startSteering()
            }
        } else if !wanted, let token = curveToken {
            // Stop.
            context.resources.release(token)
            // Forgotten.
            curveToken = nil
        }
    }

    /// Sets every fan to what its choice asks for now. Only real changes are sent.
    func steer() async {
        // One at a time.
        guard !isSteering else {
            // Once more afterwards.
            steersAgain = true
            // Later.
            return
        }
        // Busy.
        isSteering = true
        // Done in the end.
        defer { isSteering = false }
        // Until nothing changed meanwhile.
        repeat {
            // As it is now.
            steersAgain = false
            // Each fan.
            await steerOnce()
        } while steersAgain && !Task.isCancelled
    }

    /// Sets every fan once.
    private func steerOnce() async {
        // Which fans there are; they don't change.
        let known: [FanReading]? = if let fans = model.fans { fans } else { await read() }
        // Stopped meanwhile.
        guard let fans = known, !Task.isCancelled else { return }
        // How warm it is, if anyone wants to know.
        let celsius =
            model.choices.values.contains { $0.mode == .curve }
            ? TemperatureSummary(await sensors.readings()).chip : nil
        // Each one.
        for fan in fans {
            // Stopped meanwhile.
            guard !Task.isCancelled else { return }
            // How fast it should be.
            let wanted = model.choice(for: fan.id).speed(of: fan, celsius: celsius, isHeld: held[fan.id] != nil)
            // As it is already.
            guard isWorthSending(wanted, instead: held[fan.id], to: fan) else { continue }
            // Held at that speed, or given back.
            let failure = await helper.perform(
                wanted.map { .holdFan(index: fan.id, speed: $0) } ?? .releaseFan(index: fan.id))
            // A missing helper is said in the tab, which offers to install it.
            if failure == .notInstalled { return }
            // The helper let go of everything when it fails.
            if let failure { return giveUp(HelperController.text(for: failure)) }
            // Remembered.
            held[fan.id] = wanted
        }
    }

    /// Whether a speed differs enough from the one that's held.
    /// - Parameters:
    ///   - wanted: The new speed, or nil for the firmware's.
    ///   - now: The held one, or nil when it isn't held.
    ///   - fan: The fan.
    private func isWorthSending(_ wanted: Int?, instead now: Int?, to fan: FanReading) -> Bool {
        // Taking and giving back always are.
        guard let wanted, let now else { return wanted != now }
        // So are the set speed and the ends of a curve.
        if model.choice(for: fan.id).mode == .manual || wanted == Int(fan.minimum) || wanted == Int(fan.maximum) {
            // If it's another one.
            return wanted != now
        }
        // In between, only real steps.
        return Double(abs(wanted - now)) >= Self.smallestStep * (fan.maximum - fan.minimum)
    }

    /// The helper went away and gave the fans back.
    private func helperWasLost() {
        // Only if any were held.
        guard !held.isEmpty else { return }
        // Better quiet than fighting over it.
        giveUp(String(localized: "The helper stopped, so macOS runs the fans again", bundle: .texts))
    }

    /// Sets every fan to Auto and says why.
    /// - Parameter reason: Why.
    private func giveUp(_ reason: String) {
        // Not held any more.
        held = [:]
        // Auto, keeping the speeds for next time.
        model.choices = model.choices.mapValues { choice in
            // As it was.
            var choice = choice
            // But automatic.
            choice.mode = .automatic
            // Changed.
            return choice
        }
        // Remembered.
        FanSettings.write(model.choices, to: context.settings)
        // No more clock.
        followCurves()
        // Why.
        context.showPopup(IslandPopup(systemImage: "fan", title: reason, duration: 4))
    }

    /// The page: the switch, what to expect, and the helper.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Built in its own file.
        FansSettingsPage.make(context)
    }
}
