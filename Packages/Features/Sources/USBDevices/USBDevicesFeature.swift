// NotchKit provides the feature protocol, cards and popups.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's view.
import SwiftUI
// SystemBridge provides the USB reader.
import SystemBridge

/// The USB Devices feature's settings.
enum USBDevicesSettings {
    /// Say when something is plugged in or unplugged.
    static let announces = SettingKey<Bool>("usbDevices.announces", default: true)
}

/// The devices, for the card.
@MainActor
@Observable
final class USBDevicesModel {
    /// Everything plugged in, by name.
    var devices: [USBDevice] = []
}

/// What's plugged into USB, who made it and how fast it's connected (SYS-08), with a popup when
/// something comes or goes.
@MainActor
final class USBDevicesFeature: Feature {
    /// Stable key; also names its settings (`usbDevices.*`).
    static let id: FeatureID = "usbDevices"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "USB Devices", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "See what's plugged into USB, who made it and how fast it's connected.", bundle: .texts)
    }
    /// How long to wait for a hub to finish announcing everything on it.
    static let settleTime: Duration = .milliseconds(700)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The reader.
    private let reader: any USBDeviceReading
    /// What the card shows.
    let model = USBDevicesModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The Mac's ports.
        self.init(context: context, reader: USBDeviceBridge())
    }

    /// Creates the feature with its reader (tests pass a double).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - reader: The reader.
    init(context: FeatureContext, reader: any USBDeviceReading) {
        // Kept.
        self.context = context
        // Kept.
        self.reader = reader
    }

    /// Adds the card and waits for devices to come and go.
    func start() async throws {
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "usbDevices.card", title: String(localized: "USB", bundle: .texts), systemImage: "cable.connector",
                order: 106, defaultSpan: .wide
            ) { [model] span in
                // The list.
                USBDevicesCard(model: model, span: span)
            })
        // What's there already; nothing to announce.
        model.devices = await reader.devices()
        // macOS tells when something changes; nothing runs in between.
        let changes = reader.changes()
        // Until the feature stops.
        context.resources.task { [weak self] in
            // Each change.
            for await _ in changes {
                // A hub brings several at once.
                try? await Task.sleep(for: Self.settleTime)
                // Stopped meanwhile.
                guard !Task.isCancelled else { return }
                // Read and announced.
                await self?.update()
            }
        }
        // Note the start.
        context.logger.info("usb devices started with \(self.model.devices.count) devices")
    }

    /// Removes the card and stops listening.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("usb devices stopped")
    }

    /// Reads the devices again and says what came or went.
    func update() async {
        // Before.
        let earlier = model.devices
        // Now.
        let devices = await reader.devices()
        // The same.
        guard devices != earlier else { return }
        // Shown.
        model.devices = devices
        // Quiet, if asked.
        guard context.settings[USBDevicesSettings.announces],
            let title = Self.announcement(from: earlier, to: devices)
        else { return }
        // Said.
        context.showPopup(
            IslandPopup(systemImage: "cable.connector", title: title, duration: 3, group: "usbDevices", alert: .devices)
        )
    }

    /// What to say about a change, or nil when only details changed.
    /// - Parameters:
    ///   - earlier: The devices before.
    ///   - now: The devices now.
    static func announcement(from earlier: [USBDevice], to now: [USBDevice]) -> String? {
        // New ones.
        let added = now.filter { device in !earlier.contains { $0.id == device.id } }
        // Gone ones.
        let removed = earlier.filter { device in !now.contains { $0.id == device.id } }
        // One new device: its name and speed.
        if added.count == 1, let device = added.first {
            // The speed, when known.
            guard let megabits = device.megabits else {
                // Only its name.
                return String(localized: "\(device.name) connected", bundle: .texts)
            }
            // Both.
            return String(localized: "\(device.name) connected at \(speed(megabits))", bundle: .texts)
        }
        // A hub or dock.
        if added.count > 1 { return String(localized: "\(added.count) USB devices connected", bundle: .texts) }
        // One gone.
        if removed.count == 1, let device = removed.first {
            // Its name.
            return String(localized: "\(device.name) disconnected", bundle: .texts)
        }
        // Several, or none.
        return removed.isEmpty ? nil : String(localized: "\(removed.count) USB devices disconnected", bundle: .texts)
    }

    /// A link speed: "480 Mbps" or "10 Gbps".
    /// - Parameter megabits: Megabits each second.
    static func speed(_ megabits: Double) -> String {
        // Thousands read better as gigabits.
        megabits >= 1000
            ? String(
                localized: "\((megabits / 1000).formatted(.number.precision(.fractionLength(0...1)))) Gbps",
                bundle: .texts)
            : String(
                localized: "\(megabits.formatted(.number.precision(.fractionLength(0...1)))) Mbps", bundle: .texts)
    }

    /// The page: the switch and the popup.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "cable.connector",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The popup.
                SettingsRow(
                    id: "announces", title: String(localized: "Say when something is plugged in", bundle: .texts),
                    section: String(localized: "Options", bundle: .texts),
                    keywords: ["popup", "connected", "unplugged", "notification"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: USBDevicesSettings.announces,
                        title: String(localized: "Say when something is plugged in", bundle: .texts),
                        detail: String(
                            localized: "Shows its name and speed on the island, and when it's unplugged.",
                            bundle: .texts))
                },
            ])
    }
}

/// The Home card: a row per device with its maker and speed.
struct USBDevicesCard: View {
    /// The devices.
    let model: USBDevicesModel
    /// The card's size.
    let span: HomeCardSpan
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The list, or a note when nothing is plugged in.
    var body: some View {
        // Nothing to show.
        if model.devices.isEmpty {
            // Say so.
            IslandNote(Text("Nothing is plugged into USB.", bundle: .texts))
        } else {
            // Under each other.
            VStack(alignment: .leading, spacing: 3) {
                // As many as fit.
                ForEach(model.devices.prefix(span.rows * 3)) { device in
                    // Name, maker, speed.
                    HStack(spacing: 6) {
                        // Its name.
                        Text(device.name)
                        // Its maker, unless the name says it.
                        if let vendor = device.vendor, !device.name.localizedCaseInsensitiveContains(vendor) {
                            // Dim.
                            Text(vendor).foregroundStyle(theme.secondary)
                        }
                        // Apart.
                        Spacer(minLength: 4)
                        // How fast.
                        if let megabits = device.megabits {
                            // Dim.
                            Text(USBDevicesFeature.speed(megabits)).foregroundStyle(theme.secondary)
                        }
                    }
                    // One line.
                    .lineLimit(1)
                    // Read as one line.
                    .accessibilityElement(children: .combine)
                }
            }
            // Small.
            .font(theme.font(.caption))
            // The island's text color.
            .foregroundStyle(theme.primary)
        }
    }
}
