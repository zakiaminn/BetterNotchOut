// NotchKit provides the helper.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the battery.
import SystemBridge

/// What the Charge Limit tab shows.
@MainActor
@Observable
final class ChargeLimitModel {
    /// What the user wants; nil for no limit.
    var wish: ChargeWish?
    /// The last reading; nil on Macs without a battery.
    var battery: BatteryDetails?
    /// Whether the battery was read at least once.
    var wasRead = false
    /// Who keeps the limit, or would.
    var keeper: ChargeLimitKeeper?
    /// Why the limit doesn't work, or nil.
    var problem: HelperFailure?
    /// The helper.
    let helper: HelperController

    /// Creates a model without a reading.
    /// - Parameter helper: The helper.
    init(helper: HelperController) {
        // Kept.
        self.helper = helper
    }

    /// Whether the limit waits for the helper to be installed.
    var needsHelper: Bool {
        // Only a limit the helper has to keep.
        wish != nil && keeper == .helper && !helper.isInstalled
    }

    /// What the battery is doing about the limit, in words.
    var state: String {
        // How it is.
        Self.text(wish: wish, battery: battery, state: keeper == .helper ? helper.status?.chargeState : nil)
    }

    /// What the battery is doing about a limit, in words.
    /// - Parameters:
    ///   - wish: What the user wants.
    ///   - battery: The battery.
    ///   - state: What the helper says it's doing, if it keeps the limit.
    static func text(wish: ChargeWish?, battery: BatteryDetails?, state: ChargeState?) -> String {
        // No limit.
        guard let wish else { return String(localized: "No limit", bundle: .module) }
        // These three look unplugged or ordinary to macOS, so the helper's word goes first.
        switch state {
        // The charger is cut.
        case .discharging: return String(localized: "Running down to \(wish.percent)%", bundle: .module)
        // Once to the top.
        case .toppingUp: return String(localized: "Charging to 100% once", bundle: .module)
        // At the limit, or drifting below it.
        case .holding where battery?.isPluggedIn == true: return String(localized: "Holding", bundle: .module)
        // The rest is up to the charger.
        case .holding, .charging, .normal, nil: break
        }
        // Nothing charges.
        guard battery?.isPluggedIn == true else { return String(localized: "On battery", bundle: .module) }
        // Up to the limit.
        return (battery?.percent ?? 0) < wish.percent
            ? String(localized: "Charging to \(wish.percent)%", bundle: .module)
            : String(localized: "Holding", bundle: .module)
    }
}
