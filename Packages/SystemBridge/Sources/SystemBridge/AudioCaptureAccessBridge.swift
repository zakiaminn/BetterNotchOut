// Foundation provides UserDefaults and CFString bridging.
import Foundation

/// Whether the app may record what the Mac plays (System Audio Recording).
public enum AudioCaptureAccess: String, Equatable, Sendable {
    /// Allowed.
    case granted
    /// Turned off in System Settings.
    case denied
    /// Not asked yet.
    case notDetermined
    /// Can't be told (the bridge is off or missing).
    case unknown
}

/// Checks and asks for System Audio Recording.
public protocol AudioCaptureAccessChecking: Sendable {
    /// The current state, without asking.
    func access() async -> AudioCaptureAccess
    /// Asks the user (macOS shows its prompt the first time).
    /// - Returns: Whether it's allowed now.
    func request() async -> Bool
}

/// System Audio Recording through the private TCC framework, which has the only way to read the
/// grant without starting a tap. Tapping an app while access is denied delivers silence, and a
/// tap that mutes the app would then silence it, so the mixer only taps apps once this says
/// granted.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.TCC.disabled -bool YES`;
/// then the state is `unknown` and the mixer stays off.
public actor AudioCaptureAccessBridge: AudioCaptureAccessChecking {
    /// The shared instance.
    public static let shared = AudioCaptureAccessBridge()
    /// The bridge's kill switch (`SystemBridge.TCC.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "TCC")
    /// The oldest macOS this bridge has been checked on (System Audio Recording arrived in 14.4).
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 4, patchVersion: 0)
    /// Where the framework's binary lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC"
    /// The TCC service for System Audio Recording.
    static let service = "kTCCServiceAudioCapture"
    /// `TCCAccessPreflight(service, options)`: 0 granted, 1 denied, other values not asked yet.
    private typealias PreflightFunction = @convention(c) (CFString, CFDictionary?) -> Int32
    /// `TCCAccessRequest(service, options, completion)`: asks and reports the answer.
    private typealias RequestFunction =
        @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?
    /// The preflight function.
    private var preflight: PreflightFunction?
    /// The request function.
    private var requestFunction: RequestFunction?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the macOS version, the framework and each symbol.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Older systems weren't checked.
        guard SystemVersion.isAtLeast(Self.minimumSystem) else {
            // Say which version is needed.
            return .unsupportedSystem(minimum: SystemVersion.describe(Self.minimumSystem))
        }
        // Open the framework once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing framework.
        guard let framework else { return .frameworkMissing(path: Self.frameworkPath) }
        // Look the symbols up once.
        if preflight == nil {
            // The check.
            preflight = framework.function(named: "TCCAccessPreflight", as: PreflightFunction.self)
            // The prompt.
            requestFunction = framework.function(named: "TCCAccessRequest", as: RequestFunction.self)
        }
        // The check is required.
        guard preflight != nil else { return .symbolMissing(name: "TCCAccessPreflight") }
        // So is the prompt.
        guard requestFunction != nil else { return .symbolMissing(name: "TCCAccessRequest") }
        // Ready.
        return .available
    }

    /// The current state, without asking.
    public func access() -> AudioCaptureAccess {
        // Unavailable: can't tell.
        guard availability().isAvailable, let preflight else { return .unknown }
        // Ask TCC.
        switch preflight(Self.service as CFString, nil) {
        // Allowed.
        case 0: return .granted
        // Turned off.
        case 1: return .denied
        // Not asked yet.
        default: return .notDetermined
        }
    }

    /// Asks the user; macOS shows its prompt only the first time.
    /// - Returns: Whether it's allowed now.
    public func request() async -> Bool {
        // Unavailable: no.
        guard availability().isAvailable, let requestFunction else { return false }
        // Wait for the answer.
        return await withCheckedContinuation { continuation in
            // Ask.
            requestFunction(Self.service as CFString, nil) { granted in
                // Hand the answer back.
                continuation.resume(returning: granted)
            }
        }
    }
}

/// System Audio Recording held in memory, for tests.
public actor MemoryAudioCaptureAccess: AudioCaptureAccessChecking {
    /// The state.
    public var state: AudioCaptureAccess
    /// What a request turns `notDetermined` into.
    public var answer: Bool
    /// How many times it was asked.
    public private(set) var requests = 0

    /// Creates a state.
    /// - Parameters:
    ///   - state: The current state.
    ///   - answer: The user's answer to a prompt.
    public init(_ state: AudioCaptureAccess, answer: Bool = true) {
        // Store it.
        self.state = state
        // Store the answer.
        self.answer = answer
    }

    /// The state.
    public func access() -> AudioCaptureAccess {
        // As set.
        state
    }

    /// Answers a prompt.
    public func request() -> Bool {
        // Counted.
        requests += 1
        // Only an unasked state changes.
        if state == .notDetermined { state = answer ? .granted : .denied }
        // Allowed now?
        return state == .granted
    }
}
