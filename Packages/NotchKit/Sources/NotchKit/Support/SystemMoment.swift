// AppKit provides the running apps.
import AppKit
// CoreAudio provides the input device's state.
import CoreAudio
// CoreGraphics provides idle time and the display list.
import CoreGraphics
// SystemBridge provides the window-list and power queries, off the main thread.
import SystemBridge

/// What the user is doing right now, as far as it matters for whether to disturb them: a call, something in
/// full screen, a slideshow, or nothing at all. Each question is answered once, when it's asked.
@MainActor
public struct SystemMoment {
    /// Apps whose display-sleep hold means a slideshow is playing.
    private static let presentationApps: Set<String> = ["com.apple.iWork.Keynote", "com.microsoft.Powerpoint"]

    /// Creates the checks.
    public init() {}

    /// Seconds since the last keyboard or mouse input.
    public var idleSeconds: TimeInterval {
        // ~0 is "any event type".
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .null)
    }

    /// Whether a call (the microphone in use), a full-screen app or a presentation is on.
    public func isQuietTime() async -> Bool {
        // A call or recording: something is using the default microphone.
        if Self.microphoneInUse() { return true }
        // This app's process, never counted.
        let own = ProcessInfo.processInfo.processIdentifier
        // Every active display.
        let displays = Self.activeDisplays()
        // Full-screen apps, read off the main thread by the bridge.
        let fullScreen = await WindowListBridge.shared.fullScreenOwners(
            displays: displays, knownFullScreen: nil, ignoringPID: own)
        // Any full-screen app is a bad moment.
        if !fullScreen.isEmpty { return true }
        // Processes holding the display awake.
        let holders = await WindowListBridge.shared.processesPreventingDisplaySleep()
        // A presentation app among them means a slideshow is playing.
        return NSWorkspace.shared.runningApplications.contains { app in
            // A presentation app that holds the display awake.
            holders.contains(app.processIdentifier)
                && Self.presentationApps.contains(app.bundleIdentifier ?? "")
        }
    }

    /// The IDs of every active display.
    static func activeDisplays() -> [CGDirectDisplayID] {
        // Room for up to 16 displays.
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        // How many there are.
        var count: UInt32 = 0
        // Ask.
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        // The ones filled in.
        return Array(ids.prefix(Int(count)))
    }

    /// Whether some process is recording from the default input device.
    static func microphoneInUse() -> Bool {
        // The default input device's address.
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        // The device.
        var device = AudioObjectID(0)
        // Its size.
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        // Read it; no input device means no call.
        guard
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
                == noErr, device != 0
        else { return false }
        // Whether anyone runs it.
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        // The answer.
        var running: UInt32 = 0
        // Its size.
        size = UInt32(MemoryLayout<UInt32>.size)
        // Read it.
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        // Running means in use.
        return running != 0
    }
}
