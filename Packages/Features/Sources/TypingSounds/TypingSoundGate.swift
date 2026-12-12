// AppKit provides NSWorkspace and NSRunningApplication.
import AppKit
// Carbon provides IsSecureEventInputEnabled.
import Carbon.HIToolbox
// CoreAudio provides the process object list.
import CoreAudio
// Foundation provides ProcessInfo.
import Foundation

/// What's known about one key press when deciding whether it clicks.
struct KeyPressFacts: Equatable, Sendable {
    /// Whether the key is auto-repeating (held down).
    var isRepeat = false
    /// Whether secure input is on (a password field has focus somewhere).
    var secureInput = false
    /// The bundle ID of the app in front, if known.
    var frontApp: String?
    /// Whether another app is playing audio right now.
    var otherAudioPlaying = false
}

/// Decides whether a key press makes a sound (TIME-12). Pure, so it's unit-tested.
struct TypingSoundGate: Equatable, Sendable {
    /// Apps that get sounds; empty means every app.
    var allowList: Set<String> = []
    /// Stay quiet while another app plays audio.
    var pausesForOtherAudio = true

    /// Whether this key press should click.
    /// - Parameter facts: What's known about the press.
    func shouldPlay(_ facts: KeyPressFacts) -> Bool {
        // Never in password fields: secure input means someone is typing a secret.
        guard !facts.secureInput else { return false }
        // Held keys click once, not at the repeat rate.
        guard !facts.isRepeat else { return false }
        // Only listed apps, when there's a list.
        if !allowList.isEmpty {
            // An unknown front app isn't on the list.
            guard let app = facts.frontApp, allowList.contains(app) else { return false }
        }
        // Quiet while music or a call plays, when asked.
        if pausesForOtherAudio && facts.otherAudioPlaying { return false }
        // Click.
        return true
    }
}

/// Tells whether secure input is on, so key sounds stay silent in password fields.
@MainActor
protocol SecureInputChecking {
    /// Whether some app has secure input on.
    var isSecureInputOn: Bool { get }
}

/// The system's own answer.
struct SystemSecureInput: SecureInputChecking {
    /// Asks HIToolbox; cheap and safe on the main thread.
    var isSecureInputOn: Bool {
        // True while any app (a password field, Terminal's secure keyboard entry) asks for it.
        IsSecureEventInputEnabled()
    }
}

/// Tells whether another app is playing audio.
@MainActor
protocol AudioActivityChecking {
    /// Whether some other process sends audio to an output now.
    func otherAppIsPlaying() -> Bool
}

/// Reads Core Audio's process list (macOS 14.2+) and caches the answer for two seconds, so a
/// typing burst asks Core Audio about once every two seconds, not once per key.
@MainActor
final class CoreAudioActivity: AudioActivityChecking {
    /// How long an answer stays good.
    static let cacheLife: Duration = .seconds(2)
    /// The last answer.
    private var cached = false
    /// When it was taken.
    private var cachedAt: ContinuousClock.Instant?
    /// This app's process, left out of the answer (our own clicks don't count).
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// Creates the checker.
    init() {}

    /// Whether some other process sends audio to an output now.
    func otherAppIsPlaying() -> Bool {
        // Now.
        let now = ContinuousClock.now
        // A fresh cached answer wins.
        if let cachedAt, now - cachedAt < Self.cacheLife { return cached }
        // Ask Core Audio.
        cached = Self.query(excluding: ownPID)
        // Remember when.
        cachedAt = now
        // The answer.
        return cached
    }

    /// Asks Core Audio whether a process other than `pid` runs audio output.
    /// - Parameter pid: The process to leave out.
    static func query(excluding pid: pid_t) -> Bool {
        // The process list arrived in macOS 14.2; before that, never pause.
        guard #available(macOS 14.2, *) else { return false }
        // Every audio client process.
        let processes = objectList(kAudioHardwarePropertyProcessObjectList, of: AudioObjectID(kAudioObjectSystemObject))
        // Any one, other than us, running output.
        return processes.contains { process in
            // Its PID.
            let processPID: pid_t? = scalar(kAudioProcessPropertyPID, of: process)
            // Ours doesn't count.
            guard let processPID, processPID != pid else { return false }
            // Whether it plays right now.
            let running: UInt32? = scalar(kAudioProcessPropertyIsRunningOutput, of: process)
            // Playing means non-zero.
            return (running ?? 0) != 0
        }
    }

    /// Reads a list of object IDs.
    /// - Parameters:
    ///   - selector: The property.
    ///   - object: The object to read it from.
    private static func objectList(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> [AudioObjectID]
    {
        // The property's address.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        // Its size in bytes.
        var size: UInt32 = 0
        // Ask for the size first.
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        // Room for that many IDs.
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        // Read them.
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        // The IDs actually written.
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// Reads one fixed-size value.
    /// - Parameters:
    ///   - selector: The property.
    ///   - object: The object to read it from.
    private static func scalar<Value: BinaryInteger & BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector, of object: AudioObjectID
    )
        -> Value?
    {
        // The property's address.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        // Its size.
        var size = UInt32(MemoryLayout<Value>.size)
        // Zero to start.
        var value: Value = 0
        // Read it.
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        // Nil when it failed.
        return status == noErr ? value : nil
    }
}
