// Foundation provides UserDefaults and UUID.
import Foundation
// HelperInterface provides the controller.
import HelperInterface
// Swift Testing.
import Testing

// SystemBridge is under test.
@testable import SystemBridge

/// Reading the Mac's hardware: the controller, temperatures, the battery, statistics.
struct HardwareReadingTests {
    /// A float as the controller stores it.
    /// - Parameter value: The number.
    static func float(_ value: Float) -> SMCValue {
        // Four bytes.
        SMCValue(type: "flt ", bytes: withUnsafeBytes(of: value) { Array($0) })
    }

    /// A private defaults suite with one kill switch engaged.
    /// - Parameter killSwitch: The switch.
    static func killedSuite(_ killSwitch: KillSwitch) -> String {
        // A unique name.
        let name = "hardware-tests-\(UUID().uuidString)"
        // Engaged.
        killSwitch.setEngaged(true, in: UserDefaults(suiteName: name) ?? .standard)
        // Ready.
        return name
    }

    /// Keys keep their four characters, and numbers survive being stored and read in every type.
    @Test func controllerValues() {
        // Four characters as one number.
        #expect(SMCKey("F0Ac").code == 0x4630_4163)
        // And back.
        #expect(SMCKey("F0Ac").description == "F0Ac")
        // A float.
        #expect(Self.float(1200).number == 1200)
        // An undefined one isn't a number.
        #expect(Self.float(.nan).number == nil)
        // Intel's fans: 1200 turns in quarters, high byte first.
        #expect(SMCValue(type: "fpe2", bytes: [0x12, 0xC0]).number == 1200)
        // Intel's temperatures, below zero too.
        #expect(SMCValue(type: "sp78", bytes: [0xFF, 0x80]).number == -0.5)
        // Text isn't a number.
        #expect(SMCValue(type: "ch8*", bytes: [1, 2]).number == nil)
        // Each type takes a number and gives it back.
        for (type, size) in [("flt ", 4), ("fpe2", 2), ("ui8 ", 1), ("ui16", 2), ("ui32", 4), ("hex_", 1)] {
            // Stored in the key's own size.
            let stored = SMCValue(type: type, bytes: .init(repeating: 0, count: size)).replacing(with: 8)
            // The same size, the same number.
            #expect(stored?.bytes.count == size && stored?.number == 8, "\(type)")
        }
        // Too big for one byte.
        #expect(SMCValue(type: "ui8 ", bytes: [0]).replacing(with: 256) == nil)
        // Never negative.
        #expect(Self.float(0).replacing(with: -1) == nil)
    }

    /// The controller in memory refuses what the real one refuses.
    @Test func controllerInMemory() async throws {
        // Two keys.
        let controller = MemorySMC(["F0Tg": Self.float(0), "CHTE": SMCValue(type: "ui32", bytes: [0, 0, 0, 0])])
        // Set in the key's own type.
        try await controller.set(1, for: "CHTE")
        // Read back.
        #expect(await controller.number("CHTE") == 1)
        // A missing key.
        await #expect(throws: SMCError.missingKey("F9Tg")) { try await controller.set(1, for: "F9Tg") }
        // A locked one.
        await controller.lock(["F0Tg"])
        // Refused.
        await #expect(throws: SMCError.refused("F0Tg")) { try await controller.set(2000, for: "F0Tg") }
        // Found by their beginning.
        #expect(await controller.keys(startingWith: ["F0"]) == ["F0Tg"])
    }

    /// Fans are read with their range and who holds them; the kill switch hides them.
    @Test func fans() async {
        // Two fans, the second one held through the newer key.
        let controller = MemorySMC([
            "#KEY": SMCValue(type: "ui32", bytes: [0, 0, 0, 9]), "FNum": SMCValue(type: "ui8 ", bytes: [2]),
            "F0Ac": Self.float(0), "F0Mn": Self.float(1200), "F0Mx": Self.float(5779),
            "F0Md": SMCValue(type: "ui8 ", bytes: [0]), "F1Ac": Self.float(2500), "F1Mn": Self.float(1200),
            "F1Mx": Self.float(6241), "F1md": SMCValue(type: "ui8 ", bytes: [1]),
        ])
        // Both.
        #expect(
            await SMCBridge(controller: controller, defaultsSuiteName: "hardware-tests-\(UUID().uuidString)").fans()
                == [
                    FanReading(id: 0, speed: 0, minimum: 1200, maximum: 5779),
                    FanReading(id: 1, speed: 2500, minimum: 1200, maximum: 6241, isHeld: true),
                ])
        // Switched off.
        let killed = SMCBridge(controller: controller, defaultsSuiteName: Self.killedSuite(SMCBridge.killSwitch))
        // Says so and reads nothing.
        #expect(await killed.availability() == .killed)
        // Nothing.
        #expect(await killed.fans().isEmpty)
    }

    /// The real controller reads or says it isn't there; nothing is written.
    @Test func realControllerReadsOnly() async {
        // The real one.
        let controller = AppleSMC()
        // Not in a virtual machine.
        guard await controller.isAvailable() else { return }
        // A key no Mac has.
        #expect(await controller.read("zzzz") == nil)
    }

    /// The summary takes each part's hottest believable sensor.
    @Test func temperatureSummary() {
        // As a Mac reports them, with one sensor off and one broken.
        let summary = TemperatureSummary([
            TemperatureReading(sensor: "PMU tdie1", celsius: 44.5),
            TemperatureReading(sensor: "PMU tdie2", celsius: 61),
            TemperatureReading(sensor: "PMU tdie3", celsius: 0), TemperatureReading(sensor: "PMU tdie4", celsius: 900),
            TemperatureReading(sensor: "gas gauge battery", celsius: 31),
            TemperatureReading(sensor: "NAND CH0 temp", celsius: 36),
            TemperatureReading(sensor: "PMU tcal", celsius: 51),
        ])
        // The hottest real one of each.
        #expect(summary == TemperatureSummary(chip: 61, battery: 31, storage: 36))
        // Nothing read.
        #expect(TemperatureSummary([]) == TemperatureSummary())
    }

    /// The sensor bridge finds its calls or names what's missing; its kill switch works.
    @Test func temperatureBridge() async {
        // Switched off.
        let killed = TemperatureSensorBridge(defaultsSuiteName: Self.killedSuite(TemperatureSensorBridge.killSwitch))
        // Says so.
        #expect(await killed.availability() == .killed)
        // Reads nothing.
        #expect(await killed.readings().isEmpty)
        // Switched on: every call is there on a supported system.
        #expect(
            await TemperatureSensorBridge(defaultsSuiteName: "hardware-tests-\(UUID().uuidString)").availability()
                == .available)
    }

    /// A battery's registry entry becomes details, on Apple silicon and on Intel.
    @Test func batteryDetails() {
        // Apple silicon on battery: the current is a negative number.
        let portable = BatteryDetails.parse([
            "CurrentCapacity": 64, "MaxCapacity": 100, "ExternalConnected": false, "IsCharging": false,
            "AvgTimeToEmpty": 245, "AvgTimeToFull": 65_535, "CycleCount": 793, "NominalChargeCapacity": 5002,
            "DesignCapacity": 6075, "Temperature": 3042, "Amperage": -1000, "Voltage": 12_000,
        ])
        // Everything read.
        #expect(
            portable
                == BatteryDetails(
                    percent: 64, minutesLeft: 245, cycles: 793, capacity: 5002, designCapacity: 6075, celsius: 30.42,
                    watts: -12))
        // Its health.
        #expect(portable?.health == 82)
        // Intel, charging: the levels are milliamp hours.
        let charging = BatteryDetails.parse([
            "CurrentCapacity": 2500, "MaxCapacity": 5000, "ExternalConnected": true, "IsCharging": true,
            "AvgTimeToFull": 65_535, "AdapterDetails": ["Watts": 96],
        ])
        // Half full, no time yet, the charger's watts.
        #expect(charging?.percent == 50 && charging?.minutesLeft == nil && charging?.chargerWatts == 96)
        // Not a battery.
        #expect(BatteryDetails.parse(["Product": "Keyboard"]) == nil)
    }

    /// Shares come from two counts, also when a counter wraps around.
    @Test func coreShares() {
        // Half busy.
        #expect(
            CoreTicks(user: 30, system: 20, idle: 50, nice: 0).busyShare(
                since: CoreTicks(user: 0, system: 0, idle: 0, nice: 0))
                == 0.5)
        // Wrapped around.
        #expect(
            CoreTicks(user: 4, system: 0, idle: 15, nice: 0)
                .busyShare(since: CoreTicks(user: .max, system: 0, idle: 0, nice: 0)) == 0.25)
        // No time passed.
        #expect(
            CoreTicks(user: 1, system: 1, idle: 1, nice: 1).busyShare(
                since: CoreTicks(user: 1, system: 1, idle: 1, nice: 1))
                == 0)
    }

    /// The real statistics make sense. They're public API and only read.
    @Test func realStatistics() async throws {
        // The real reader.
        let stats = SystemStatsBridge()
        // As many cores as macOS says.
        #expect(await stats.cores().count == ProcessInfo.processInfo.processorCount)
        // The memory.
        let memory = try #require(await stats.memory())
        // Some of it is used, never more than there is.
        #expect(
            memory.used > 0 && memory.used <= memory.total && memory.total == ProcessInfo.processInfo.physicalMemory)
        // This test is one of the programs.
        let own = try #require(await stats.processes().first { $0.id == getpid() })
        // It has used the processor and memory, and it has a name.
        #expect(own.cpuSeconds > 0 && own.memory > 0 && !own.name.isEmpty)
        // A driver's statistics.
        #expect(SystemStatsBridge.graphicsShare(["Device Utilization %": 31]) == 0.31)
        // Without the number.
        #expect(SystemStatsBridge.graphicsShare([:]) == nil)
        // Each interface once.
        let network = await stats.network()
        // By name.
        #expect(Set(network.map(\.name)).count == network.count)
    }

    /// USB entries become devices; built-in ones and nameless ones are skipped.
    @Test func usbDevices() {
        // A drive, with its link's own speed.
        let drive = USBDevice.parse(
            ["USB Product Name": "Fast Drive ", "USB Vendor Name": "Maker", "UsbLinkSpeed": 10_000_000_000], id: 7)
        // Trimmed and converted.
        #expect(drive == USBDevice(id: 7, name: "Fast Drive", vendor: "Maker", megabits: 10_000))
        // An older entry with a speed code and no name of its own.
        #expect(
            USBDevice.parse(["USB Vendor Name": "Maker", "Device Speed": 2], id: 8)
                == USBDevice(id: 8, name: "Maker", vendor: "Maker", megabits: 480))
        // Wired in.
        #expect(USBDevice.parse(["USB Product Name": "Hub", "Built-In": true], id: 9) == nil)
        // Nothing to show.
        #expect(USBDevice.parse([:], id: 10) == nil)
    }

    /// IPv4 and IPv6 sockets of one program on one port are one entry.
    @Test func listeningPorts() async {
        // A server on both, and one that's only local.
        let merged = ListeningPort.merged([
            ListeningPort(port: 8080, processID: 20, name: "node", path: "/bin/node"),
            ListeningPort(port: 8080, processID: 20, name: "node", path: "/bin/node", isExposed: true),
            ListeningPort(port: 3000, processID: 30, name: "ruby"),
        ])
        // Two entries, by port; reachable if either socket is.
        #expect(merged.map(\.id) == ["30:3000", "20:8080"] && merged.map(\.isExposed) == [false, true])
        // A program that's gone, or another one with the same number, is never touched.
        #expect(
            await !ListeningPortsBridge().stop(
                ListeningPort(port: 1, processID: getpid(), name: "other", path: "/not/this/test"), force: false))
    }

    /// The test's own listening socket is found, with the right port and reach.
    @Test func findsOwnListener() async throws {
        // A socket.
        let socket = socket(AF_INET, SOCK_STREAM, 0)
        // Closed afterwards.
        defer { close(socket) }
        // On this Mac only, any free port.
        var address = sockaddr_in()
        // IPv4.
        address.sin_family = sa_family_t(AF_INET)
        // 127.0.0.1.
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        // Its size.
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        // Bound, listening, and the port read back.
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            // As the general kind.
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                // All three.
                bind(socket, $0, size) == 0 && listen(socket, 1) == 0 && getsockname(socket, $0, &size) == 0
            }
        }
        // All worked.
        try #require(bound)
        // High byte first.
        let port = Int(address.sin_port.byteSwapped)
        // Found, as this test's, and not reachable from outside.
        let found = await ListeningPortsBridge().listeners().first { $0.port == port }
        // This process.
        #expect(found?.processID == getpid() && found?.isExposed == false)
    }

    /// Wi-Fi's bars follow the signal.
    @Test func wifiBars() {
        /// Bars at a signal strength.
        /// - Parameter signal: In dBm.
        func bars(_ signal: Int) -> Int { WiFiDetails(signal: signal, noise: -90, rate: 1).bars }
        // From strong to nothing.
        #expect([-40, -60, -70, -80, -95].map(bars) == [4, 3, 2, 1, 0])
        // Signal over noise.
        #expect(WiFiDetails(signal: -50, noise: -90, rate: 1).margin == 40)
    }

    /// A program's output comes back whole, line by line as it's printed, with its status.
    @Test func systemTool() async {
        // The lines heard.
        let (lines, heard) = AsyncStream<String>.makeStream()
        // Two lines and a status.
        let result = await SystemTool.run("/bin/sh", ["-c", "echo one; echo two; exit 3"]) { heard.yield($0) }
        // Everything, and how it ended.
        #expect(result == SystemTool.Result(status: 3, output: "one\ntwo\n"))
        // No more lines.
        heard.finish()
        // Each on its own.
        #expect(await lines.reduce(into: []) { $0.append($1) } == ["one", "two"])
        // More than a pipe holds doesn't stall it.
        #expect(await SystemTool.run("/usr/bin/seq", ["20000"])?.output.count == 108_894)
        // A missing program.
        #expect(await SystemTool.run("/not/there", []) == nil)
    }
}

/// The lid: reading it changes nothing, and its stream ends cleanly.
struct LidTests {
    /// The real lid can be asked on any Mac; the one in memory says what it's told.
    @Test func reads() async {
        // Closed, open or not there: any answer is fine, as long as asking works.
        _ = await LidBridge.shared.isClosed()
        // A watcher that's dropped at once.
        _ = LidBridge.shared.changes()
        // One in memory.
        let lid = MemoryLid()
        // Open.
        #expect(await lid.isClosed() == false)
        // Its announcements.
        var changes = lid.changes().makeAsyncIterator()
        // Closed.
        await lid.set(isClosed: true)
        // Announced.
        #expect(await changes.next() != nil)
        // Closed.
        #expect(await lid.isClosed() == true)
    }
}
