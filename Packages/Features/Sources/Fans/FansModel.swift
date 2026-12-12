// NotchKit provides the helper.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the fans.
import SystemBridge

/// What the Fans tab shows.
@MainActor
@Observable
final class FansModel {
    /// The last reading; nil until there was one.
    var fans: [FanReading]?
    /// What the user wants, by fan. Fans without an entry are automatic.
    var choices: [Int: FanChoice] = [:]
    /// The processor's temperature, or nil when it wasn't read.
    var celsius: Double?
    /// The helper.
    let helper: HelperController

    /// Creates a model without a reading.
    /// - Parameter helper: The helper.
    init(helper: HelperController) {
        // Kept.
        self.helper = helper
    }

    /// What the user wants of a fan.
    /// - Parameter id: The fan.
    func choice(for id: Int) -> FanChoice {
        // Automatic until something was chosen.
        choices[id] ?? FanChoice()
    }

    /// Whether any fan isn't left to the firmware.
    var isActive: Bool {
        // One is enough.
        choices.values.contains { $0.mode != .automatic }
    }

    /// Whether a choice waits for the helper to be installed.
    var needsHelper: Bool {
        // Automatic works without it.
        isActive && !helper.isInstalled
    }

    /// A fan's name.
    /// - Parameter id: The fan.
    func name(of id: Int) -> String {
        // By how many there are.
        switch fans?.count {
        // No need to count.
        case 1: String(localized: "Fan", bundle: .module)
        // MacBook Pros have one on each side.
        case 2:
            id == 0 ? String(localized: "Left fan", bundle: .module) : String(localized: "Right fan", bundle: .module)
        // Mac Pros have more.
        default: String(localized: "Fan \(id + 1)", bundle: .module)
        }
    }
}
