// Foundation provides XPC.
import Foundation

/// Names both sides agree on.
public enum HelperIdentity {
    /// The helper's bundle identifier, launchd label and Mach service name.
    public static let label = "io.github.zakiaminn.betternotchout.helper"
    /// The interface's version; raised whenever the app and an older helper wouldn't understand
    /// each other, so the app can offer to update it.
    public static let version = 1
    /// Where macOS keeps privileged helpers.
    public static let toolPath = "/Library/PrivilegedHelperTools/\(label)"
    /// The launchd job.
    public static let jobPath = "/Library/LaunchDaemons/\(label).plist"
    /// Where the helper remembers what to undo after a crash or a restart.
    public static let stateDirectory = "/Library/Application Support/\(label)"
    /// The launchd argument that carries the code requirement callers must meet.
    public static let requirementArgument = "--client-requirement"
}

/// The helper's interface over XPC: one method per command, numbers and yes/no only.
///
/// Every reply is nil when it worked, or a `HelperFailure`'s raw value.
@objc public protocol HelperXPC {
    /// What the helper is and does, as JSON (`HelperStatus`).
    /// - Parameter reply: Receives it.
    func describe(reply: @escaping @Sendable (Data) -> Void)
    /// Stops charging at a level.
    /// - Parameters:
    ///   - stopAt: Where charging stops, in percent.
    ///   - resumeAt: Where it starts again.
    ///   - discharges: Whether to run down to the limit.
    ///   - reply: How it went.
    func limitCharge(stopAt: Int, resumeAt: Int, discharges: Bool, reply: @escaping @Sendable (String?) -> Void)
    /// Charges to 100 % once.
    /// - Parameter reply: How it went.
    func chargeFully(reply: @escaping @Sendable (String?) -> Void)
    /// Forgets the limit.
    /// - Parameter reply: How it went.
    func chargeNormally(reply: @escaping @Sendable (String?) -> Void)
    /// Keeps a fan at or above a speed.
    /// - Parameters:
    ///   - index: Which fan.
    ///   - speed: Turns per minute.
    ///   - reply: How it went.
    func holdFan(index: Int, speed: Int, reply: @escaping @Sendable (String?) -> Void)
    /// Gives a fan back to the firmware.
    /// - Parameters:
    ///   - index: Which fan.
    ///   - reply: How it went.
    func releaseFan(index: Int, reply: @escaping @Sendable (String?) -> Void)
    /// Turns Low Power Mode on or off.
    /// - Parameters:
    ///   - isOn: On or off.
    ///   - reply: How it went.
    func setLowPowerMode(_ isOn: Bool, reply: @escaping @Sendable (String?) -> Void)
    /// Stays awake with the lid closed, or sleeps as usual.
    /// - Parameters:
    ///   - isOn: On or off.
    ///   - reply: How it went.
    func setStaysAwakeLidClosed(_ isOn: Bool, reply: @escaping @Sendable (String?) -> Void)
}

extension HelperXPC {
    /// Sends a command through its method.
    /// - Parameters:
    ///   - command: The command.
    ///   - reply: How it went.
    public func send(_ command: HelperCommand, reply: @escaping @Sendable (String?) -> Void) {
        // One method each.
        switch command {
        // The limit.
        case .limitCharge(let plan):
            // Its three parts.
            limitCharge(stopAt: plan.stopAt, resumeAt: plan.resumeAt, discharges: plan.discharges, reply: reply)
        // Once to 100 %.
        case .chargeFully: chargeFully(reply: reply)
        // No limit.
        case .chargeNormally: chargeNormally(reply: reply)
        // A fan's speed.
        case .holdFan(let index, let speed): holdFan(index: index, speed: speed, reply: reply)
        // A fan back.
        case .releaseFan(let index): releaseFan(index: index, reply: reply)
        // Low Power Mode.
        case .lowPowerMode(let isOn): setLowPowerMode(isOn, reply: reply)
        // The lid.
        case .stayAwakeLidClosed(let isOn): setStaysAwakeLidClosed(isOn, reply: reply)
        }
    }
}
