// CoreGraphics provides display IDs.
import CoreGraphics
// Foundation provides UserDefaults and UUID.
import Foundation
// Swift Testing.
import Testing

// SystemBridge is under test.
@testable import SystemBridge

/// Monitors over DDC/CI, gamma and refresh rates. Nothing here reaches a real display.
struct DisplayControlTests {
    /// A monitor on a pretend wire.
    private final class PretendMonitor: MonitorWire {
        /// The settings it has.
        var settings: [UInt8: (current: UInt16, maximum: UInt16)]
        /// Messages it ignores before it listens, as real ones do.
        var deafFor: Int
        /// Whether it only takes questions whose checksum leaves out the source address.
        let isPicky: Bool
        /// The answer waiting to be read.
        private var answer: [UInt8]?
        /// How many messages came.
        private(set) var messages = 0

        /// Creates a monitor.
        /// - Parameters:
        ///   - settings: The settings it has.
        ///   - deafFor: Messages it ignores first.
        ///   - isPicky: Whether it wants the other checksum.
        init(_ settings: [UInt8: (current: UInt16, maximum: UInt16)], deafFor: Int = 0, isPicky: Bool = false) {
            // Kept.
            self.settings = settings
            // Kept.
            self.deafFor = deafFor
            // Kept.
            self.isPicky = isPicky
        }

        /// Takes a message.
        /// - Parameter bytes: The message.
        func send(_ bytes: [UInt8]) -> Bool {
            // Counted.
            messages += 1
            // Not listening yet.
            guard deafFor == 0 else {
                // One less.
                deafFor -= 1
                // The wire refuses.
                return false
            }
            // A change: kept.
            if bytes.count == 6, bytes[1] == 0x03 {
                // High byte, low byte.
                settings[bytes[2]]?.current = UInt16(bytes[3]) << 8 | UInt16(bytes[4])
                // Taken.
                return true
            }
            // A question, with the checksum this monitor wants.
            let expected = DDCPacket.checksum(Array(bytes.dropLast()), seed: isPicky ? 0x6E : 0x3F)
            // Answered only when it's right and the setting exists.
            if bytes.last == expected, let setting = settings[bytes[2]] {
                // The answer's body.
                let body: [UInt8] = [
                    0x6E, 0x88, 0x02, 0x00, bytes[2], 0x00, UInt8(setting.maximum >> 8), UInt8(setting.maximum & 0xFF),
                    UInt8(setting.current >> 8), UInt8(setting.current & 0xFF),
                ]
                // With its checksum.
                answer = body + [DDCPacket.checksum(body, seed: 0x50)]
            } else {
                // Silence.
                answer = nil
            }
            // Taken.
            return true
        }

        /// Gives the answer.
        /// - Parameter count: How many bytes.
        func receive(_ count: Int) -> [UInt8]? {
            // Once.
            defer { answer = nil }
            // If there is one.
            return answer
        }
    }

    /// Messages are exactly what the standard says.
    @Test func packets() {
        // The standard's own example: read the brightness.
        #expect(DDCPacket.question(.brightness) == [0x82, 0x01, 0x10, 0xAC])
        // Set the brightness to 50: each byte combined gives the last.
        #expect(DDCPacket.change(.brightness, to: 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
        // An answer: 60 of 100.
        let reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x3C, 0xFC]
        // Read.
        #expect(DDCPacket.level(in: reply, for: .brightness) == MonitorLevel(current: 60, maximum: 100))
        // About something else.
        #expect(DDCPacket.level(in: reply, for: .contrast) == nil)
        // Damaged.
        #expect(DDCPacket.level(in: reply.dropLast() + [0x00], for: .brightness) == nil)
        // Cut short.
        #expect(DDCPacket.level(in: Array(reply.prefix(5)), for: .brightness) == nil)
        // As shares.
        #expect(MonitorLevel(current: 60, maximum: 100).share == 0.6)
        // A monitor that says nothing useful.
        #expect(MonitorLevel(current: 60, maximum: 0).share == 0)
    }

    /// A channel tries again, in the form the monitor wants, and gives up in the end.
    @Test func channelTriesAgain() async {
        /// A channel that doesn't wait long.
        /// - Parameter monitor: The monitor.
        func channel(_ monitor: PretendMonitor) -> MonitorChannel {
            // Short waits.
            MonitorChannel(wire: monitor, answerDelay: .milliseconds(1), messageGap: .milliseconds(1))
        }
        // Deaf at first.
        let sleepy = PretendMonitor([0x10: (60, 100)], deafFor: 2)
        // Answers in the end.
        #expect(await channel(sleepy).read(.brightness) == MonitorLevel(current: 60, maximum: 100))
        // Wants the other checksum.
        let picky = PretendMonitor([0x12: (30, 80)], isPicky: true)
        // Gets it on the second try.
        #expect(await channel(picky).read(.contrast) == MonitorLevel(current: 30, maximum: 80))
        // Two messages.
        #expect(picky.messages == 2)
        // Doesn't know the setting.
        #expect(await channel(picky).read(.input) == nil)
        // Changes arrive.
        #expect(await channel(sleepy).write(.brightness, 25))
        // Kept by the monitor.
        #expect(sleepy.settings[0x10]?.current == 25)
        // A dead wire.
        #expect(await !channel(PretendMonitor([:], deafFor: .max)).write(.brightness, 1))
    }

    /// The bridge finds its calls or names what's missing, obeys its kill switch, and never
    /// treats the Mac's own screen as a monitor.
    @Test func monitorBridge() async {
        // Switched on: every call is there on a supported system.
        let bridge = MonitorControlBridge(defaultsSuiteName: "display-tests-\(UUID().uuidString)")
        // Found.
        #expect(await bridge.availability() == .available)
        // The Mac's own screen has no such wire.
        if CGDisplayIsBuiltin(CGMainDisplayID()) != 0 {
            // Nothing asked, nothing sent.
            #expect(await bridge.level(of: .brightness, on: CGMainDisplayID()) == nil)
        }
        // Switched off.
        let killed = MonitorControlBridge(
            defaultsSuiteName: HardwareReadingTests.killedSuite(MonitorControlBridge.killSwitch))
        // Says so.
        #expect(await killed.availability() == .killed)
    }

    /// Owners' factors multiply, stay within range, and tests can't change a real screen.
    @Test func gamma() async {
        // Nobody.
        #expect(GammaBridge.combined([:]) == 1)
        // A dimmed display with extra brightness.
        #expect(GammaBridge.combined(["dim": 0.5, "boost": 1.5]) == 0.75)
        // Never black.
        #expect(GammaBridge.combined(["a": 0.1, "b": 0.1]) == GammaBridge.range.lowerBound)
        // A table halved.
        let table = GammaBridge.GammaTable(red: [0, 1], green: [0, 0.8], blue: [0, 0.6])
        // All three colors alike.
        #expect(table.scaled(by: 0.5) == GammaBridge.GammaTable(red: [0, 0.5], green: [0, 0.4], blue: [0, 0.3]))
        // The shared one does nothing in a test.
        #expect(await !GammaBridge.shared.setFactor(0.5, owner: "test", of: CGMainDisplayID()))
        // The double keeps owners apart.
        let memory = MemoryGamma()
        // Two owners.
        await memory.setFactor(0.5, owner: "dim", of: 1)
        // The second.
        await memory.setFactor(1.5, owner: "boost", of: 1)
        // One leaves.
        await memory.restore(owner: "dim")
        // The other stays.
        #expect(await memory.factors == [1: ["boost": 1.5]])
    }

    /// Only rates of the same size count, each once.
    @Test func refreshRates() async {
        /// A mode.
        /// - Parameters:
        ///   - width: Width in points.
        ///   - rate: Refresh rate.
        ///   - isUsable: Whether macOS offers it.
        func mode(_ width: Int, _ rate: Double, isUsable: Bool = true) -> DisplayModeInfo {
            // Half as high, twice as sharp.
            DisplayModeInfo(
                width: width, height: width / 2, pixelWidth: width * 2, pixelHeight: width, rate: rate,
                isUsable: isUsable)
        }
        // A monitor's modes.
        let modes = [
            mode(1920, 120), mode(1920, 60), mode(1920, 60.001), mode(1920, 59.94), mode(1280, 144),
            mode(1920, 240, isUsable: false), mode(1920, 0),
        ]
        // Same size, usable, known, each once, lowest first.
        #expect(DisplayModeInfo.rates(in: modes, matching: mode(1920, 60)) == [59.94, 60, 120])
        // The double only takes what a display offers.
        let displays = MemoryDisplayModes([DisplayModes(id: 2, isBuiltIn: false, rates: [60, 120], currentRate: 60)])
        // Offered.
        #expect(await displays.setRate(120, of: 2))
        // Not offered.
        #expect(await !displays.setRate(75, of: 2))
        // Changed once.
        #expect(await displays.current.first?.currentRate == 120)
    }
}
