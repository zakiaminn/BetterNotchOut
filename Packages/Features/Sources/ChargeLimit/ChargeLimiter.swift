// NotchKit provides the settings and the helper.
import NotchKit
// SystemBridge provides macOS's own limit.
import SystemBridge

/// The charge limit's settings.
enum ChargeLimitSettings {
    /// Whether charging is limited.
    static let isOn = SettingKey<Bool>("chargeLimit.isOn", default: false)
    /// Where charging stops, in percent.
    static let percent = SettingKey<Double>("chargeLimit.percent", default: 80)
    /// Drift down a good way before charging again.
    static let sails = SettingKey<Bool>("chargeLimit.sails", default: false)
    /// How far, in percent.
    static let gap = SettingKey<Double>("chargeLimit.gap", default: 10)
    /// Run from the battery down to the limit when it's above.
    static let discharges = SettingKey<Bool>("chargeLimit.discharges", default: false)
    /// Who keeps the limit that was set last (`ChargeLimitKeeper`), or nothing. Remembered so that a
    /// limit is only ever taken back by the app that set it.
    static let keeper = SettingKey<String>("chargeLimit.keeper", default: "")

    /// The limits to choose from.
    static let range = 50.0...95
    /// How far it may drift.
    static let gaps = 5.0...30
    /// How far it drifts without being asked: enough not to switch all the time.
    static let smallestGap = 2
}

/// Who keeps a limit.
enum ChargeLimitKeeper: String, Sendable {
    /// macOS's own charge limit, on Macs that have one.
    case system
    /// The helper.
    case helper
}

/// What the user wants of the battery.
struct ChargeWish: Equatable, Sendable {
    /// Where charging stops, in percent.
    var percent = 80
    /// How far the battery drifts down before it charges again; nil for hardly at all.
    var gap: Int?
    /// Whether to run down to the limit from above.
    var discharges = false

    /// Reads the settings.
    /// - Parameter settings: The store.
    /// - Returns: The wish, or nil when charging isn't limited.
    @MainActor
    static func read(_ settings: SettingsStore) -> ChargeWish? {
        // No limit.
        guard settings[ChargeLimitSettings.isOn] else { return nil }
        // As set.
        return ChargeWish(
            percent: Int(settings[ChargeLimitSettings.percent]),
            gap: settings[ChargeLimitSettings.sails] ? Int(settings[ChargeLimitSettings.gap]) : nil,
            discharges: settings[ChargeLimitSettings.discharges])
    }

    /// The helper's plan for it.
    var plan: ChargePlan {
        // Never further than the helper allows.
        ChargePlan(
            stopAt: percent, resumeAt: percent - (gap ?? ChargeLimitSettings.smallestGap), discharges: discharges)
    }

    /// Who can keep it: macOS itself when it has a limit that can do exactly this, else the helper.
    /// - Parameter isSystemSupported: Whether macOS has one.
    func keeper(isSystemSupported: Bool) -> ChargeLimitKeeper {
        // macOS knows only a few levels, and neither drifting nor running down.
        isSystemSupported && gap == nil && !discharges && SystemChargeLimitBridge.steps.contains(percent)
            ? .system : .helper
    }
}

/// Sets the limit and takes it back, through macOS or the helper, never both.
@MainActor
final class ChargeLimiter {
    /// Where the keeper is remembered.
    private let settings: SettingsStore
    /// macOS's own limit.
    private let system: any SystemChargeLimiting
    /// The helper.
    private let helper: HelperController
    /// The last thing in line; the next one waits for it, so a limit and its removal can't cross.
    private var last: Task<HelperFailure?, Never>?

    /// Creates a limiter.
    /// - Parameters:
    ///   - settings: Where the keeper is remembered.
    ///   - system: macOS's own limit.
    ///   - helper: The helper.
    init(settings: SettingsStore, system: any SystemChargeLimiting, helper: HelperController) {
        // Kept.
        self.settings = settings
        // Kept.
        self.system = system
        // Kept.
        self.helper = helper
    }

    /// Who keeps the limit now, or nil.
    var keeper: ChargeLimitKeeper? {
        // As remembered.
        ChargeLimitKeeper(rawValue: settings[ChargeLimitSettings.keeper])
    }

    /// Who would keep a wish.
    /// - Parameter wish: The wish.
    func keeper(for wish: ChargeWish) async -> ChargeLimitKeeper {
        // macOS if it can.
        wish.keeper(isSystemSupported: await system.isSupported())
    }

    /// Makes a wish come true.
    /// - Parameter wish: The wish, or nil for no limit.
    /// - Returns: Why it didn't work, or nil.
    func apply(_ wish: ChargeWish?) async -> HelperFailure? {
        // In line.
        await inTurn { [self] in await set(wish) }
    }

    /// Takes back the limit that was set here, if any.
    /// - Returns: Why it didn't work, or nil.
    func lift() async -> HelperFailure? {
        // In line.
        await inTurn { [self] in await set(nil) }
    }

    /// Does one thing after everything before it.
    /// - Parameter work: The thing.
    private func inTurn(_ work: @escaping @MainActor () async -> HelperFailure?) async -> HelperFailure? {
        // What came before.
        let before = last
        // After it.
        let task = Task {
            // Its turn.
            _ = await before?.value
            // Done.
            return await work()
        }
        // The next one waits for this.
        last = task
        // How it went.
        return await task.value
    }

    /// Makes a wish come true.
    /// - Parameter wish: The wish, or nil for no limit.
    /// - Returns: Why it didn't work, or nil.
    private func set(_ wish: ChargeWish?) async -> HelperFailure? {
        // No limit.
        guard let wish else { return await takeBack() }
        // Who keeps it.
        let next = await keeper(for: wish)
        // Two limits would work against each other.
        if let keeper, keeper != next, let failure = await takeBack() { return failure }
        // By keeper.
        switch next {
        // macOS itself.
        case .system:
            // Refused.
            guard await system.setLimit(wish.percent) else { return .refused }
        // The helper.
        case .helper:
            // Why not.
            if let failure = await helper.perform(.limitCharge(wish.plan)) { return failure }
        }
        // Remembered, to be taken back by the same one.
        settings[ChargeLimitSettings.keeper] = next.rawValue
        // Done.
        return nil
    }

    /// Takes back the limit that was set here, if any.
    /// - Returns: Why it didn't work, or nil.
    private func takeBack() async -> HelperFailure? {
        // By keeper.
        switch keeper {
        // There's none.
        case nil: return nil
        // macOS itself.
        case .system:
            // Refused.
            guard await system.setLimit(nil) else { return .refused }
        // The helper.
        case .helper:
            // One that was removed took its limit with it.
            if let failure = await helper.perform(.chargeNormally), failure != .notInstalled { return failure }
        }
        // Nothing left to take back.
        settings[ChargeLimitSettings.keeper] = ""
        // Done.
        return nil
    }

    /// Charges to 100 % once, then goes back to the limit.
    /// - Returns: Why it didn't work, or nil.
    func chargeFully() async -> HelperFailure? {
        // By keeper.
        switch keeper {
        // Without a limit it charges fully anyway.
        case nil: nil
        // macOS itself.
        case .system: await system.chargeFullyOnce() ? nil : .refused
        // The helper.
        case .helper: await helper.perform(.chargeFully)
        }
    }
}
