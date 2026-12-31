// NotchKit provides the feature protocol, tabs, commands and the helper.
import NotchKit
// SystemBridge provides the battery and macOS's own limit.
import SystemBridge

/// Stops charging at a level to spare the battery (BAT-05), through macOS's own limit where it has
/// one that can do what's asked, else through the helper.
///
/// The limit works without the app: quitting leaves it in place, switching the feature off takes it
/// back. Nothing is watched while the tab is closed.
@MainActor
final class ChargeLimitFeature: Feature {
    /// Stable key; also names its settings (`chargeLimit.*`).
    static let id: FeatureID = "chargeLimit"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Charge Limit", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Stop charging at a level you choose, so the battery lasts longer.", bundle: .texts)
    }
    /// How long to wait for the next change, so a moving slider sends one command.
    static let settling: Duration = .milliseconds(600)
    /// How often the tab asks the helper what it's doing.
    static let followInterval: Duration = .seconds(5)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Reads the battery.
    private let power: any PowerSourceReading
    /// Sets the limit.
    private let limiter: ChargeLimiter
    /// The helper.
    private let helper: HelperController
    /// How long to wait for the next change.
    private let settling: Duration
    /// What's shown.
    let model: ChargeLimitModel
    /// The change that's waiting or on its way.
    private var pending: ResourceLedger.Token?
    /// Hears about a new helper.
    private var installSubscription: ChangeSubscription?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real Mac.
        self.init(
            context: context, power: PowerSourceBridge.shared, system: SystemChargeLimitBridge.shared, helper: .shared,
            settling: Self.settling)
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - power: Reads the battery.
    ///   - system: macOS's own limit.
    ///   - helper: The helper.
    ///   - settling: How long to wait for the next change.
    init(
        context: FeatureContext, power: any PowerSourceReading, system: any SystemChargeLimiting,
        helper: HelperController, settling: Duration
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.power = power
        // Kept.
        self.helper = helper
        // Kept.
        self.settling = settling
        // Remembers who keeps the limit.
        limiter = ChargeLimiter(settings: context.settings, system: system, helper: helper)
        // Nothing read yet.
        model = ChargeLimitModel(helper: helper)
    }

    /// Adds the tab and the commands, and makes sure a limit set earlier is still in place.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: "chargeLimit", title: Self.displayName, systemImage: "battery.75percent", order: 88,
                preferredHeight: 190
            ) { [weak self, model, context] in
                // The level and the choices.
                ChargeLimitTab(
                    model: model, settings: context.settings, follow: { await self?.follow() },
                    chargeFully: { self?.chargeFully() })
            })
        // From the palette and everywhere else commands go.
        addCommands()
        // Every choice.
        context.onSettingChange(ChargeLimitSettings.isOn) { [weak self] _ in self?.applySoon() }
        // The level.
        context.onSettingChange(ChargeLimitSettings.percent) { [weak self] _ in self?.applySoon() }
        // Drifting.
        context.onSettingChange(ChargeLimitSettings.sails) { [weak self] _ in self?.applySoon() }
        // How far.
        context.onSettingChange(ChargeLimitSettings.gap) { [weak self] _ in self?.applySoon() }
        // Running down.
        context.onSettingChange(ChargeLimitSettings.discharges) { [weak self] _ in self?.applySoon() }
        // A helper that just arrived knows nothing yet.
        context.resources.own(helper.onInstall { [weak self] in self?.applySoon() })
        // What's wanted.
        model.wish = ChargeWish.read(context.settings)
        // Still in place, or put back after the helper or macOS was reinstalled.
        if model.wish != nil { applySoon() }
        // Note the start.
        context.logger.info("charge limit started")
    }

    /// Removes the tab and the commands, and the limit too unless the app is only quitting.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forgotten.
        pending = nil
        // Switched off: charging is macOS's business again.
        if !context.isQuitting, let failure = await limiter.lift() {
            // The limit stays until the helper answers again.
            context.logger.error("charge limit not lifted: \(failure.rawValue, privacy: .public)")
        }
        // Note the stop.
        context.logger.info("charge limit stopped")
    }

    /// Lifts a limit that's still in place, for example because the helper didn't answer when the feature
    /// was switched off.
    /// - Parameters:
    ///   - places: Not needed.
    ///   - settings: Who keeps the limit.
    /// - Returns: What went wrong.
    static func undoOutsideChanges(places: AppPlaces, settings: SettingsStore) async -> [String] {
        // With whoever was asked to keep it; nobody is asked if there's no limit.
        let limiter = ChargeLimiter(settings: settings, system: SystemChargeLimitBridge.shared, helper: .shared)
        // Lifted, or why not.
        return (await limiter.lift()).map { [HelperController.text(for: $0)] } ?? []
    }

    /// Offers the two commands.
    private func addCommands() {
        // Made when they're shown.
        context.addCommands { [weak self] in
            // Gone.
            guard let self else { return [] }
            // Whether there's a limit.
            let wish = self.model.wish
            // The level it would get.
            let percent = Int(self.context.settings[ChargeLimitSettings.percent])
            // On or off.
            var commands = [
                IslandCommand(
                    id: "chargeLimit.toggle",
                    title: wish == nil
                        ? String(localized: "Limit Charging to \(percent)%", bundle: .texts)
                        : String(localized: "Stop Limiting Charging", bundle: .texts),
                    systemImage: "battery.75percent", keywords: ["battery", "charge", "limit"]
                ) { [weak self] in
                    // The other way round.
                    self?.context.settings[ChargeLimitSettings.isOn].toggle()
                }
            ]
            // Only with a limit in place.
            if wish != nil {
                // Before a trip.
                commands.append(
                    IslandCommand(
                        id: "chargeLimit.full", title: String(localized: "Charge to 100% Once", bundle: .texts),
                        systemImage: "battery.100percent.bolt", keywords: ["battery", "charge", "full", "top up"]
                    ) { [weak self] in self?.chargeFully() })
            }
            // Both.
            return commands
        }
    }

    /// Reads the battery and the helper until it's cancelled.
    private func follow() async {
        // As long as the tab is open.
        while !Task.isCancelled {
            // The battery.
            model.battery = await power.battery()
            // It was read.
            model.wasRead = true
            // Who keeps the limit.
            if let wish = model.wish { model.keeper = await limiter.keeper(for: wish) }
            // Only a helper that's needed is asked; asking starts it.
            if model.keeper == .helper { await helper.refresh() }
            // A little later.
            try? await Task.sleep(for: Self.followInterval)
        }
    }

    /// Applies the settings once they stop changing.
    private func applySoon() {
        // What's wanted now.
        model.wish = ChargeWish.read(context.settings)
        // Instead of the one before.
        if let pending { context.resources.release(pending) }
        // In the background.
        pending = context.resources.task { [weak self, settling] in
            // The next change replaces this one.
            guard (try? await Task.sleep(for: settling)) != nil else { return }
            // Nothing else came.
            await self?.apply()
        }
    }

    /// Applies the settings.
    private func apply() async {
        // What's wanted.
        let wish = ChargeWish.read(context.settings)
        // Through macOS or the helper.
        let failure = await limiter.apply(wish)
        // Another change is on its way.
        guard !Task.isCancelled else { return }
        // Who keeps it.
        model.keeper = if let wish { await limiter.keeper(for: wish) } else { nil }
        // Why it didn't work.
        model.problem = failure
        // Worth saying beside the notch too, since the tab may be closed.
        if let failure { warn(failure) }
    }

    /// Charges to 100 % once.
    private func chargeFully() {
        // In the background.
        context.resources.task { [weak self, limiter] in
            // Asked for.
            if let failure = await limiter.chargeFully() {
                // It didn't work.
                self?.warn(failure)
            } else {
                // It does.
                self?.context.showPopup(
                    IslandPopup(
                        systemImage: "battery.100percent.bolt",
                        title: String(localized: "Charging to 100% once", bundle: .texts), duration: 3))
            }
        }
    }

    /// Says why something didn't work.
    /// - Parameter failure: Why.
    private func warn(_ failure: HelperFailure) {
        // Briefly.
        context.showPopup(
            IslandPopup(
                systemImage: "exclamationmark.triangle", title: HelperController.text(for: failure), duration: 4))
    }

    /// The page: the limit, its choices and the helper.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Built in its own file.
        ChargeLimitSettingsPage.make(context)
    }
}
