// CoreBluetooth scans for the announcements.
import CoreBluetooth
// Foundation provides Data and NSObject.
import Foundation
// IOBluetooth lists paired devices and connects them.
import IOBluetooth

/// A paired Bluetooth audio device.
struct PairedHeadphones: Equatable, Sendable {
    /// Its Bluetooth address.
    let address: String
    /// Its name.
    let name: String
    /// Whether it's connected now.
    let isConnected: Bool
}

/// Whether this process may use Bluetooth without macOS ending it.
enum BluetoothAccess {
    /// Whether the app says why it uses Bluetooth. macOS ends any process that touches Bluetooth
    /// without this reason (a test runner, for one), so nothing here touches it otherwise.
    static var isDeclared: Bool {
        // The reason in Info.plist.
        Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil
    }

    /// Whether Bluetooth may be used, or asked for, now.
    static var isUsable: Bool {
        // Undeclared: never touch it.
        guard isDeclared else { return false }
        // Turned off in System Settings, or blocked by a profile.
        switch CBManager.authorization {
        // Refused.
        case .denied, .restricted: return false
        // Allowed, or not asked yet.
        default: return true
        }
    }
}

/// Lists paired headphones, connects them, and reports connections.
@MainActor
protocol HeadphonesPairing: AnyObject {
    /// Whether Bluetooth can be used (declared and not refused).
    var isAvailable: Bool { get }
    /// Paired AirPods and Beats.
    func paired() -> [PairedHeadphones]
    /// Connects one (only ever called from a click).
    /// - Parameter address: Its address.
    /// - Returns: Whether the connection started.
    func connect(_ address: String) -> Bool
    /// Calls `handler` with a device's name and whether it connected, until cancelled.
    /// - Parameter handler: Runs on the main actor.
    func watchConnections(_ handler: @escaping @MainActor (String, Bool) -> Void) -> () -> Void
}

/// Scans for AirPods announcements.
@MainActor
protocol AirPodsScanning: AnyObject {
    /// Starts scanning; adverts go to `handler` with their signal strength.
    /// - Parameter handler: Runs on the main actor for each Apple announcement.
    func start(_ handler: @escaping @MainActor (Data, Int) -> Void)
    /// Restarts the scan, so a case opened again is seen again.
    func restart()
    /// Stops scanning.
    func stop()
}

/// Whether a device name looks like AirPods or Beats.
/// - Parameter name: The name.
func isHeadphonesName(_ name: String) -> Bool {
    // Lower-cased for matching.
    let lower = name.lowercased()
    // The two families.
    return lower.contains("airpods") || lower.contains("beats")
}

/// Paired devices through IOBluetooth.
@MainActor
final class IOBluetoothPairing: HeadphonesPairing {
    /// Whether Bluetooth can be used.
    var isAvailable: Bool {
        // Declared and not refused.
        BluetoothAccess.isUsable
    }

    /// Paired AirPods and Beats.
    func paired() -> [PairedHeadphones] {
        // Never touch Bluetooth when it can't be used.
        guard isAvailable else { return [] }
        // Every paired device.
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        // Headphones only.
        return devices.compactMap { device in
            // Named ones.
            guard let name = device.name, isHeadphonesName(name), let address = device.addressString else { return nil }
            // Describe it.
            return PairedHeadphones(address: address, name: name, isConnected: device.isConnected())
        }
    }

    /// Connects one device.
    /// - Parameter address: Its address.
    /// - Returns: Whether the connection started.
    func connect(_ address: String) -> Bool {
        // Never touch Bluetooth when it can't be used.
        guard isAvailable else { return false }
        // Find it.
        guard let device = IOBluetoothDevice(addressString: address) else { return false }
        // Open a connection (macOS then routes audio to it).
        return device.openConnection() == kIOReturnSuccess
    }

    /// Reports connections and disconnections of headphones.
    /// - Parameter handler: Runs with the name and whether it connected.
    /// - Returns: Stops reporting.
    func watchConnections(_ handler: @escaping @MainActor (String, Bool) -> Void) -> () -> Void {
        // Never touch Bluetooth when it can't be used.
        guard isAvailable else { return {} }
        // The Objective-C target.
        let watcher = ConnectionWatcher(handler: handler)
        // Start.
        watcher.start()
        // Stopping unregisters.
        return { watcher.stop() }
    }
}

/// Receives IOBluetooth's connect and disconnect notifications.
@MainActor
final class ConnectionWatcher: NSObject {
    /// Called with a name and whether it connected.
    private let handler: @MainActor (String, Bool) -> Void
    /// The connect registration.
    private var connectNotification: IOBluetoothUserNotification?
    /// Per-device disconnect registrations.
    private var disconnectNotifications: [IOBluetoothUserNotification] = []

    /// Creates a watcher.
    /// - Parameter handler: Called with a name and whether it connected.
    init(handler: @escaping @MainActor (String, Bool) -> Void) {
        // Keep it.
        self.handler = handler
    }

    /// Registers for connections.
    func start() {
        // Every new connection.
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    /// Unregisters everything.
    func stop() {
        // Connections.
        connectNotification?.unregister()
        // Forget it.
        connectNotification = nil
        // Each disconnect.
        for notification in disconnectNotifications {
            // Unregister.
            notification.unregister()
        }
        // Forget them.
        disconnectNotifications = []
    }

    /// A device connected.
    /// - Parameters:
    ///   - notification: The registration.
    ///   - device: The device.
    @objc private func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        // Headphones only.
        guard let name = device.name, isHeadphonesName(name) else { return }
        // Follow its disconnection.
        if let disconnect = device.register(
            forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        {
            // Keep it.
            disconnectNotifications.append(disconnect)
        }
        // Say so.
        handler(name, true)
    }

    /// A device disconnected.
    /// - Parameters:
    ///   - notification: The registration.
    ///   - device: The device.
    @objc private func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        // That registration is done.
        notification.unregister()
        // Forget it.
        disconnectNotifications.removeAll { $0 === notification }
        // Say so.
        handler(device.name ?? "AirPods", false)
    }
}

/// Scans with CoreBluetooth, keeping only Apple manufacturer data.
@MainActor
final class CoreBluetoothScanner: NSObject, AirPodsScanning, CBCentralManagerDelegate {
    /// The manager, made on first start (that's when macOS asks for Bluetooth access).
    private var manager: CBCentralManager?
    /// Where adverts go.
    private var handler: (@MainActor (Data, Int) -> Void)?
    /// Whether scanning is wanted.
    private var wanted = false

    /// Starts scanning once Bluetooth is on.
    /// - Parameter handler: Runs for each Apple announcement.
    func start(_ handler: @escaping @MainActor (Data, Int) -> Void) {
        // Never touch Bluetooth when it can't be used.
        guard BluetoothAccess.isUsable else { return }
        // Keep the handler.
        self.handler = handler
        // Wanted.
        wanted = true
        // Make the manager on the main queue, without the "turn Bluetooth on" alert.
        if manager == nil {
            // Created.
            manager = CBCentralManager(
                delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
        // Scan if it's already on.
        scanIfReady()
    }

    /// Restarts the scan so repeated announcements are delivered again.
    func restart() {
        // Only while scanning.
        guard wanted, let manager, manager.isScanning else { return }
        // Stop.
        manager.stopScan()
        // And start again.
        scanIfReady()
    }

    /// Stops scanning.
    func stop() {
        // Not wanted.
        wanted = false
        // Stop.
        manager?.stopScan()
        // Forget the handler.
        handler = nil
    }

    /// Scans when Bluetooth is on and access is allowed.
    private func scanIfReady() {
        // Ready?
        guard wanted, let manager, manager.state == .poweredOn else { return }
        // Every service (the manufacturer data isn't tied to one); duplicates coalesced to save wakeups.
        manager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    /// Bluetooth turned on or off, or access changed.
    /// - Parameter central: The manager.
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // Delegate calls arrive on the main queue.
        MainActor.assumeIsolated {
            // Scan if ready now.
            scanIfReady()
        }
    }

    /// An announcement arrived.
    /// - Parameters:
    ///   - central: The manager.
    ///   - peripheral: Who sent it.
    ///   - advertisementData: What it said.
    ///   - signal: Its signal strength.
    nonisolated func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any],
        rssi signal: NSNumber
    ) {
        // Only Apple manufacturer data matters.
        guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
            data.count >= 3, data[data.startIndex] == 0x4C, data[data.startIndex + 1] == 0x00
        else { return }
        // The strength as a plain number.
        let strength = signal.intValue
        // Delegate calls arrive on the main queue.
        MainActor.assumeIsolated {
            // Hand it on.
            handler?(data, strength)
        }
    }
}
