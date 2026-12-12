// Foundation provides numbers.
import Foundation
// NotchKit provides the settings.
import NotchKit
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The features under test.
@testable import DiskSpace
// Open Ports.
@testable import Ports
// USB Devices.
@testable import USBDevices
// Wi-Fi.
@testable import WiFi

/// What's connected to the Mac: disks, USB devices, Wi-Fi and open ports.
@MainActor
struct ConnectionTests {
    /// The disk the Mac started from.
    static let boot = DiskVolume(path: "/", name: "Mac", total: 1000, free: 250, isBoot: true, isEjectable: false)
    /// An external disk.
    static let stick = DiskVolume(
        path: "/Volumes/Stick", name: "Stick", total: 100, free: 90, isBoot: false, isEjectable: true)

    /// Disks are listed, and only externals can be ejected, also from the palette.
    @Test func disks() async throws {
        // A fresh context.
        let harness = FeatureHarness(DiskSpaceFeature.id)
        // The feature.
        let feature = DiskSpaceFeature(context: harness.context, disks: MemoryVolumes([Self.boot, Self.stick]))
        // Started.
        try await feature.start()
        // Both are there.
        #expect(feature.model.volumes == [Self.boot, Self.stick])
        // Three quarters full.
        #expect(Self.boot.usedShare == 0.75)
        // One command, for the external one.
        #expect(await harness.commands.commands().map(\.title) == ["Eject Stick"])
        // Ejected.
        feature.eject(Self.stick)
        // Gone, and said so.
        #expect(await harness.eventually { harness.said == ["Stick can be unplugged"] })
        // Only the boot disk is left.
        #expect(feature.model.volumes == [Self.boot])
        // The boot disk refuses, and says so.
        feature.eject(Self.boot)
        // Still there.
        #expect(await harness.eventually { harness.said.last == "Mac is in use" })
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty && harness.cards.cards.isEmpty)
    }

    /// The Mac's own boot disk is found and makes sense.
    @Test func realDisks() async {
        // Only read.
        let volumes = await SystemVolumes().volumes()
        // The boot disk comes first.
        #expect(volumes.first?.isBoot == true && volumes.first?.isEjectable == false)
        // Never more free than there is.
        #expect(volumes.allSatisfy { $0.free <= $0.total })
    }

    /// Plugging and unplugging is said once, in one popup however many devices a hub brings.
    @Test func usbAnnouncements() {
        // A drive.
        let drive = USBDevice(id: 1, name: "Drive", vendor: "Maker", megabits: 10_000)
        // A mouse with an odd speed.
        let mouse = USBDevice(id: 2, name: "Mouse", vendor: nil, megabits: 1.5)
        // Something that doesn't say.
        let thing = USBDevice(id: 3, name: "Thing", vendor: nil, megabits: nil)
        // One new.
        #expect(USBDevicesFeature.announcement(from: [], to: [drive]) == "Drive connected at 10 Gbps")
        // A slow one.
        #expect(USBDevicesFeature.announcement(from: [drive], to: [drive, mouse]) == "Mouse connected at 1.5 Mbps")
        // Without a speed.
        #expect(USBDevicesFeature.announcement(from: [], to: [thing]) == "Thing connected")
        // Two at once.
        #expect(USBDevicesFeature.announcement(from: [], to: [drive, mouse]) == "2 USB devices connected")
        // One gone.
        #expect(USBDevicesFeature.announcement(from: [drive], to: []) == "Drive disconnected")
        // All gone.
        #expect(USBDevicesFeature.announcement(from: [drive, mouse], to: []) == "2 USB devices disconnected")
        // The same devices.
        #expect(USBDevicesFeature.announcement(from: [drive], to: [drive]) == nil)
    }

    /// What's there at the start isn't announced; what comes later is, unless that's off.
    @Test func usbFeature() async throws {
        // One device.
        let reader = MemoryUSBDevices([USBDevice(id: 1, name: "Drive", vendor: nil, megabits: nil)])
        // A fresh context.
        let harness = FeatureHarness(USBDevicesFeature.id)
        // The feature.
        let feature = USBDevicesFeature(context: harness.context, reader: reader)
        // Started.
        try await feature.start()
        // Listed quietly.
        #expect(feature.model.devices.count == 1 && harness.said.isEmpty)
        // Unplugged: macOS tells, the feature says.
        await reader.set([])
        // Said.
        #expect(await harness.eventually { harness.said == ["Drive disconnected"] })
        // Quiet from now on.
        harness.settings[USBDevicesSettings.announces] = false
        // Back.
        await reader.set([USBDevice(id: 2, name: "Drive", vendor: nil, megabits: nil)])
        // Listed.
        #expect(await harness.eventually { feature.model.devices.map(\.id) == [2] })
        // Not said.
        #expect(harness.said.count == 1)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }

    /// A password shows only after macOS agreed, and never outlives the tab or the network.
    @Test func wifiPassword() async throws {
        // Home.
        let reader = MemoryWiFi(
            WiFiDetails(name: "Home", signal: -50, noise: -90, rate: 866), passwords: ["Home": "test-only"])
        // A fresh context.
        let harness = FeatureHarness(WiFiFeature.id)
        // The feature.
        let feature = WiFiFeature(context: harness.context, reader: reader)
        // Started: nothing is read.
        try await feature.start()
        // Not yet.
        #expect(!feature.model.wasRead)
        // Nothing to ask about.
        feature.revealPassword()
        // Nobody was asked.
        #expect(feature.model.password == .hidden)
        // The tab opens.
        await feature.update()
        // The user asks.
        feature.revealPassword()
        // macOS's prompt takes the island away: the answer still counts.
        feature.tabClosed()
        // There it is.
        #expect(await harness.eventually { feature.model.password == .shown("test-only") })
        // Asked for exactly this network.
        #expect(await reader.asked == ["Home"])
        // The tab closes.
        feature.tabClosed()
        // Gone.
        #expect(feature.model.password == .hidden)
        // Another network.
        await reader.set(WiFiDetails(name: "Cafe", signal: -70, noise: -90, rate: 100))
        // Read.
        await feature.update()
        // Not saved.
        feature.revealPassword()
        // Says so.
        #expect(await harness.eventually { feature.model.password == .failed(.notFound) })
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty && feature.model.password == .hidden)
    }

    /// The channel line leaves out what isn't known.
    @Test func wifiChannel() {
        // Everything.
        #expect(
            WiFiTab.channel(WiFiDetails(signal: 0, noise: 0, band: "5 GHz", channel: 44, width: 80, rate: 0))
                == "5 GHz · 44 · 80 MHz")
        // Nothing.
        #expect(WiFiTab.channel(WiFiDetails(signal: 0, noise: 0, rate: 0)) == "–")
    }

    /// macOS's services are hidden, a program is asked first, and made to stop on the second click.
    @Test func ports() async throws {
        // A polite server, a stubborn one and a part of macOS.
        let reader = MemoryListeningPorts(
            [
                ListeningPort(port: 3000, processID: 10, name: "node", path: "/opt/node"),
                ListeningPort(port: 8080, processID: 11, name: "java", path: "/opt/java"),
                ListeningPort(port: 7000, processID: 12, name: "ControlCenter", path: "/System/Library/x"),
            ], stubborn: [11])
        // A fresh context.
        let harness = FeatureHarness(PortsFeature.id)
        // The feature, in a hurry.
        let feature = PortsFeature(context: harness.context, reader: reader, patience: .milliseconds(1))
        // Started.
        try await feature.start()
        // One command each, without macOS's.
        #expect(await harness.commands.commands().map(\.title) == ["Stop node on port 3000", "Stop java on port 8080"])
        // Stops the polite one.
        feature.stop(feature.model.listeners[0])
        // Gone.
        #expect(await harness.eventually { feature.model.listeners.map(\.processID) == [11] })
        // The stubborn one stays.
        feature.stop(feature.model.listeners[0])
        // Noticed.
        #expect(await harness.eventually { feature.model.stubborn == [11] })
        // The second click makes it.
        feature.stop(feature.model.listeners[0])
        // Gone.
        #expect(await harness.eventually { feature.model.listeners.isEmpty })
        // Asked, asked, made.
        #expect(
            await reader.stops == [
                .init(processID: 10, force: false), .init(processID: 11, force: false),
                .init(processID: 11, force: true),
            ])
        // macOS's own, if wanted.
        harness.settings[PortsSettings.showsSystem] = true
        // Read.
        await feature.update()
        // Listed.
        #expect(feature.model.listeners.map(\.processID) == [12])
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }
}
