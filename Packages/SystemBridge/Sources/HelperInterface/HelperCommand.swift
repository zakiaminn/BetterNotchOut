// Foundation provides JSON coding.
import Foundation

/// When the battery stops and starts charging.
public struct ChargePlan: Codable, Equatable, Sendable {
    /// The levels a limit may be set to.
    public static let stopRange = 50...100
    /// How far below the limit charging may wait before it starts again.
    public static let widestGap = 30

    /// Charging stops at this level, in percent.
    public let stopAt: Int
    /// Charging starts again at this level. One below the limit keeps it there; lower lets the
    /// battery drift down first ("sailing").
    public let resumeAt: Int
    /// Whether a battery above the limit is run down to it while the charger stays plugged in.
    public let discharges: Bool

    /// Creates a plan; `isValid` says whether the helper takes it.
    /// - Parameters:
    ///   - stopAt: Where charging stops.
    ///   - resumeAt: Where it starts again.
    ///   - discharges: Whether to run down to the limit.
    public init(stopAt: Int, resumeAt: Int, discharges: Bool) {
        // Kept.
        self.stopAt = stopAt
        // Kept.
        self.resumeAt = resumeAt
        // Kept.
        self.discharges = discharges
    }

    /// Whether both levels are in range and in order.
    public var isValid: Bool {
        // The limit first.
        Self.stopRange.contains(stopAt)
            // Then below it, but not far.
            && resumeAt < stopAt && resumeAt >= stopAt - Self.widestGap
    }
}

/// Everything the helper can be asked to do. There is nothing else: no shell, no files, no
/// commands with text in them.
public enum HelperCommand: Equatable, Sendable {
    /// Stop charging at a level.
    case limitCharge(ChargePlan)
    /// Charge to 100 % once, then go back to the limit.
    case chargeFully
    /// Forget the limit and charge as macOS does.
    case chargeNormally
    /// Keep a fan at or above a speed, in turns per minute.
    case holdFan(index: Int, speed: Int)
    /// Give a fan back to the firmware.
    case releaseFan(index: Int)
    /// Turn Low Power Mode on or off.
    case lowPowerMode(Bool)
    /// Stay awake with the lid closed, or sleep as usual.
    case stayAwakeLidClosed(Bool)

    /// The fans a Mac can have; the most in any model is below this.
    public static let fanRange = 0...7
    /// The speeds a fan can be asked for; the fan's own limits narrow this further.
    public static let speedRange = 0...12_000

    /// Whether every number is in range. The helper refuses anything else before acting.
    public var isValid: Bool {
        // By command.
        switch self {
        // The plan's own check.
        case .limitCharge(let plan): plan.isValid
        // A fan and a speed that can exist.
        case .holdFan(let index, let speed): Self.fanRange.contains(index) && Self.speedRange.contains(speed)
        // A fan that can exist.
        case .releaseFan(let index): Self.fanRange.contains(index)
        // No numbers.
        case .chargeFully, .chargeNormally, .lowPowerMode, .stayAwakeLidClosed: true
        }
    }
}

/// Why the helper didn't do what it was asked.
public enum HelperFailure: String, Error, Codable, Equatable, Sendable {
    /// A number was out of range.
    case outOfRange
    /// This Mac can't do it (no fans, no charging keys).
    case unsupported
    /// The hardware or `pmset` said no.
    case refused
    /// The helper isn't installed.
    case notInstalled
    /// The helper is installed but doesn't answer, or doesn't trust this copy of the app.
    case unreachable
}

/// What the helper is doing with the battery.
public enum ChargeState: String, Codable, Equatable, Sendable {
    /// Nothing: macOS decides.
    case normal
    /// Charging towards the limit.
    case charging
    /// At the limit, running from the charger.
    case holding
    /// Above the limit, running from the battery although the charger is plugged in.
    case discharging
    /// Charging to 100 % once.
    case toppingUp
}

/// One fan the helper holds.
public struct HeldFan: Codable, Equatable, Sendable {
    /// Which fan.
    public let index: Int
    /// The speed asked for.
    public let speed: Int

    /// Describes a held fan.
    /// - Parameters:
    ///   - index: Which fan.
    ///   - speed: The speed asked for.
    public init(index: Int, speed: Int) {
        // Kept.
        self.index = index
        // Kept.
        self.speed = speed
    }
}

/// What the helper is and does right now.
public struct HelperStatus: Codable, Equatable, Sendable {
    /// The helper's interface version (`HelperIdentity.version`).
    public var version: Int
    /// Whether this Mac has keys that stop charging.
    public var canLimitCharge: Bool
    /// Whether this Mac has keys that run from the battery while plugged in.
    public var canDischarge: Bool
    /// The charge plan, or nil when macOS decides.
    public var plan: ChargePlan?
    /// What it's doing with the battery.
    public var chargeState: ChargeState
    /// The fans it holds.
    public var fans: [HeldFan]
    /// Whether the fans were given back to the firmware because the Mac is too hot.
    public var isTooHot: Bool
    /// The hottest sensor, in degrees Celsius, while fans are held.
    public var hottest: Double?
    /// Whether it keeps the Mac awake with the lid closed.
    public var staysAwakeLidClosed: Bool

    /// Describes the helper.
    /// - Parameters:
    ///   - version: Its interface version.
    ///   - canLimitCharge: Whether it can stop charging.
    ///   - canDischarge: Whether it can run from the battery while plugged in.
    ///   - plan: The charge plan.
    ///   - chargeState: What it's doing with the battery.
    ///   - fans: The fans it holds.
    ///   - isTooHot: Whether the firmware has the fans because of heat.
    ///   - hottest: The hottest sensor.
    ///   - staysAwakeLidClosed: Whether it keeps the Mac awake with the lid closed.
    public init(
        version: Int = HelperIdentity.version, canLimitCharge: Bool = true, canDischarge: Bool = true,
        plan: ChargePlan? = nil, chargeState: ChargeState = .normal, fans: [HeldFan] = [], isTooHot: Bool = false,
        hottest: Double? = nil, staysAwakeLidClosed: Bool = false
    ) {
        // The version.
        self.version = version
        // Charging.
        self.canLimitCharge = canLimitCharge
        // Discharging.
        self.canDischarge = canDischarge
        // The plan.
        self.plan = plan
        // The battery.
        self.chargeState = chargeState
        // The fans.
        self.fans = fans
        // The heat.
        self.isTooHot = isTooHot
        // How hot.
        self.hottest = hottest
        // The lid.
        self.staysAwakeLidClosed = staysAwakeLidClosed
    }
}
