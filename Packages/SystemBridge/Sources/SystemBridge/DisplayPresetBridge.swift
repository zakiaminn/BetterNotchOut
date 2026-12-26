// CoreGraphics provides display IDs.
import CoreGraphics
// Foundation provides the Objective-C runtime and UserDefaults.
import Foundation

/// One of the presets that System Settings → Displays offers for Apple's better displays.
public struct DisplayPreset: Equatable, Sendable {
    /// Its name as System Settings shows it, e.g. "Apple XDR Display (P3-1600 nits)".
    public let name: String
    /// How bright plain white can get, in nits.
    public let whiteNits: Double
    /// How bright anything can get, in nits.
    public let peakNits: Double

    /// Creates a preset.
    /// - Parameters:
    ///   - name: Its name.
    ///   - whiteNits: How bright plain white can get.
    ///   - peakNits: How bright anything can get.
    public init(name: String, whiteNits: Double, peakNits: Double) {
        // Kept.
        self.name = name
        // Kept.
        self.whiteNits = whiteNits
        // Kept.
        self.peakNits = peakNits
    }

    /// Reads macOS's description of a preset.
    /// - Parameters:
    ///   - name: Its name.
    ///   - details: The numbers macOS keeps about it; nil comes back when one of the two is missing.
    init?(name: String, details: [String: Any]) {
        // Both limits, as real brightnesses.
        guard let white = (details["PresetMaxSDRLuminance"] as? NSNumber)?.doubleValue, white > 0,
            let peak = (details["PresetMaxHDRLuminance"] as? NSNumber)?.doubleValue, peak > 0
        else { return nil }
        // Read.
        self.init(name: name, whiteNits: white, peakNits: peak)
    }

    /// Whether it leaves room above the brightest plain white. Without that, a display at full brightness
    /// has nothing left to give.
    public var goesPastWhite: Bool {
        // A little more than rounding.
        peakNits > whiteNits * 1.05
    }
}

/// The preset a display is in, and the one to choose for more brightness.
public struct DisplayPresets: Equatable, Sendable {
    /// The preset it's in.
    public let current: DisplayPreset
    /// One that goes past plain white; nil when it has none.
    public let brighter: DisplayPreset?

    /// Creates the pair.
    /// - Parameters:
    ///   - current: The preset it's in.
    ///   - brighter: One that goes past plain white.
    public init(current: DisplayPreset, brighter: DisplayPreset?) {
        // Kept.
        self.current = current
        // Kept.
        self.brighter = brighter
    }

    /// Picks the brighter one.
    /// - Parameters:
    ///   - current: The preset it's in.
    ///   - usual: The one Apple ships the display with.
    ///   - all: Every preset it has.
    init(current: DisplayPreset, usual: DisplayPreset?, all: [DisplayPreset]) {
        // Apple's own choice first, because plain white is at its brightest there, then whichever goes highest:
        // the ones for video hold plain white at 100 nits.
        let candidates =
            [usual].compactMap(\.self) + all.sorted { ($0.whiteNits, $0.peakNits) > ($1.whiteNits, $1.peakNits) }
        // The first that has room.
        self.init(current: current, brighter: candidates.first(where: \.goesPastWhite))
    }
}

/// Reads which preset each display is in.
public protocol DisplayPresetReading: Sendable {
    /// The displays that have presets. Others, and all of them when macOS doesn't say, are left out.
    func presets() async -> [CGDirectDisplayID: DisplayPresets]
}

/// Display presets through the private MonitorPanel framework, the one Displays settings uses.
///
/// It only reads. macOS has no public way to ask, and the numbers AppKit offers don't tell a preset that
/// stops at plain white from a screen that was only turned down. Each look takes macOS a fifth of a second,
/// so it's off the main thread and only done when something changed.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.DisplayPresets.disabled -bool YES`.
public actor DisplayPresetBridge: DisplayPresetReading {
    /// The shared instance.
    public static let shared = DisplayPresetBridge()
    /// The bridge's kill switch (`SystemBridge.DisplayPresets.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "DisplayPresets")
    /// Where the framework's binary lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel"
    /// The class that lists the displays.
    static let className = "MPDisplayMgr"
    /// Every method used, by class; all are checked before any is called.
    static let methods = [
        (className, ["displays"]),
        ("MPDisplay", ["displayID", "hasPresets", "presets", "activePreset", "defaultPreset"]),
        ("MPDisplayPreset", ["presetName", "presetDictionary", "isValid"]),
    ]

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the framework, the classes and each method.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Open the framework once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing framework.
        guard framework != nil else { return .frameworkMissing(path: Self.frameworkPath) }
        // Each class.
        for (name, selectors) in Self.methods {
            // It's there.
            guard let type = NSClassFromString(name) else { return .symbolMissing(name: name) }
            // The first method it lacks.
            if let missing = selectors.first(where: { !type.instancesRespond(to: NSSelectorFromString($0)) }) {
                // Named.
                return .symbolMissing(name: "\(name).\(missing)")
            }
        }
        // Ready.
        return .available
    }

    /// The displays that have presets.
    public func presets() -> [CGDirectDisplayID: DisplayPresets] {
        // Everything it takes is there; a missing property would end the app otherwise.
        guard availability().isAvailable, let type = NSClassFromString(Self.className) as? NSObject.Type
        else { return [:] }
        // A new list each time: an old one doesn't hear of changes away from the main thread.
        let displays = type.init().value(forKey: "displays") as? [NSObject] ?? []
        // Collected.
        var found: [CGDirectDisplayID: DisplayPresets] = [:]
        // Each display that has presets.
        for display in displays where (display.value(forKey: "hasPresets") as? NSNumber)?.boolValue == true {
            // Its number, and the preset it's in.
            guard let id = (display.value(forKey: "displayID") as? NSNumber)?.uint32Value,
                let current = Self.preset(display.value(forKey: "activePreset"))
            else { continue }
            // All it has, without the empty places in macOS's list.
            let all = (display.value(forKey: "presets") as? [NSObject] ?? []).compactMap(Self.preset)
            // Kept.
            found[id] = DisplayPresets(
                current: current, usual: Self.preset(display.value(forKey: "defaultPreset")), all: all)
        }
        // By display.
        return found
    }

    /// One of macOS's presets as ours.
    /// - Parameter object: Its object; nil comes back for an empty place, or when something is missing.
    private static func preset(_ object: Any?) -> DisplayPreset? {
        // A real one with a name and its numbers.
        guard let object = object as? NSObject, (object.value(forKey: "isValid") as? NSNumber)?.boolValue == true,
            let name = object.value(forKey: "presetName") as? String,
            let details = object.value(forKey: "presetDictionary") as? [String: Any]
        else { return nil }
        // Read.
        return DisplayPreset(name: name, details: details)
    }
}

/// Presets held in memory, for tests.
public actor MemoryDisplayPresets: DisplayPresetReading {
    /// The displays that have presets.
    private var current: [CGDirectDisplayID: DisplayPresets]
    /// How often somebody looked.
    public private(set) var looks = 0

    /// Creates the displays.
    /// - Parameter current: Their presets.
    public init(_ current: [CGDirectDisplayID: DisplayPresets] = [:]) {
        // Kept.
        self.current = current
    }

    /// Changes them, as the user does in System Settings.
    /// - Parameter current: Their presets.
    public func set(_ current: [CGDirectDisplayID: DisplayPresets]) {
        // Kept.
        self.current = current
    }

    /// The displays that have presets.
    public func presets() -> [CGDirectDisplayID: DisplayPresets] {
        // Counted.
        looks += 1
        // As given.
        return current
    }
}
