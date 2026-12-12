// CoreAudio provides AudioObjectID.
import CoreAudio
// Swift Testing.
import Testing

// SystemBridge is under test.
@testable import SystemBridge

/// The audio bridge: the in-memory fake's rules, and read-only calls against the real hardware.
@MainActor
struct AudioHardwareTests {
    /// Speakers for the fake.
    static let speakers = AudioDevice(
        id: 10, uid: "speakers", name: "Speakers", hasOutput: true, hasInput: false, transport: .builtIn)
    /// A display with fixed volume.
    static let display = AudioDevice(
        id: 11, uid: "display", name: "Display", hasOutput: true, hasInput: false, transport: .display)

    /// The fake changes only adjustable devices, records each write, and tells observers.
    @Test func memoryHardwareRules() {
        // Two outputs, speakers by default.
        let hardware = MemoryAudioHardware(devices: [Self.speakers, Self.display], defaults: [.output: 10])
        // Both have a volume; the display's is fixed.
        hardware.volumes = [.init(10, .output): 0.5, .init(11, .output): 1]
        // The display can't change.
        hardware.fixedVolume = [11]
        // Count volume changes.
        var changes = 0
        // Follow the speakers' volume.
        let observation = hardware.observe(.volume(10, .output)) { changes += 1 }
        // Change it.
        #expect(hardware.setVolume(1.5, of: 10, .output))
        // Clamped, observed, recorded.
        #expect(hardware.volume(of: 10, .output) == 1 && changes == 1 && hardware.writes == ["volume output 10 1.0"])
        // The display refuses.
        #expect(!hardware.setVolume(0.2, of: 11, .output) && hardware.volume(of: 11, .output) == 1)
        // Stop following.
        observation.cancel()
        // Nothing left.
        #expect(hardware.observerCount == 0)
        // An unknown device can't become the default.
        #expect(!hardware.setDefaultDevice(99, for: .output) && hardware.defaultDevice(.output) == 10)
    }

    /// The real bridge lists devices and reads the default output's volume without writing.
    @Test func coreAudioReadsOnly() {
        // The real hardware.
        let hardware = CoreAudioHardware()
        // Every device.
        let devices = hardware.devices()
        // Each has a stable ID and a name.
        #expect(devices.allSatisfy { !$0.uid.isEmpty && !$0.name.isEmpty })
        // A Mac without audio (some CI machines) has nothing more to check.
        guard let output = hardware.defaultDevice(.output) else { return }
        // The default is one of the devices.
        #expect(devices.contains { $0.id == output && $0.hasOutput })
        // Its volume, if it has one, is within range.
        if let volume = hardware.volume(of: output, .output) { #expect((0...1).contains(volume)) }
    }
}
