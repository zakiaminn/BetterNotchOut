// CoreBluetooth knows whether Bluetooth may be used.
import CoreBluetooth
// Foundation provides the app's declarations.
import Foundation
// IOBluetooth lists paired devices and connects them.
import IOBluetooth

/// Bluetooth mice, trackpads and keyboards.
@MainActor
protocol BluetoothInputs: AnyObject {
    /// Asks for Bluetooth if macOS wants that, so the question comes while somebody's there.
    func prepare()
    /// Disconnects every connected mouse, trackpad and keyboard.
    /// - Returns: The addresses of the ones that were connected.
    func disconnectAll() -> [String]
    /// Connects some again.
    /// - Parameter addresses: Their addresses.
    func reconnect(_ addresses: [String])
}

/// The real ones, through IOBluetooth, which wants to be used on the main thread.
@MainActor
final class MacBluetoothInputs: NSObject, BluetoothInputs {
    /// Whether Bluetooth may be used, or asked for. macOS ends any process that touches it without
    /// saying why in its Info.plist (a test runner, for one).
    private var isUsable: Bool {
        // Declared, and not refused.
        Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil
            && ![.denied, .restricted].contains(CBManager.authorization)
    }

    /// Asks for Bluetooth if macOS wants that.
    func prepare() {
        // Looking at the paired devices is enough.
        if isUsable { _ = IOBluetoothDevice.pairedDevices() }
    }

    /// Disconnects every connected mouse, trackpad and keyboard.
    /// - Returns: The addresses of the ones that were connected.
    func disconnectAll() -> [String] {
        // Never touch Bluetooth when it can't be used.
        guard isUsable else { return [] }
        // Every paired device.
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        // Only connected ones that move the pointer or type.
        return devices.filter {
            $0.isConnected() && Self.isInput(major: $0.deviceClassMajor, minor: $0.deviceClassMinor)
        }
        .compactMap { device in
            // Gone; it can be connected again by its address.
            device.closeConnection() == kIOReturnSuccess ? device.addressString : nil
        }
    }

    /// Connects some again.
    /// - Parameter addresses: Their addresses.
    func reconnect(_ addresses: [String]) {
        // Never touch Bluetooth when it can't be used.
        guard isUsable else { return }
        // Each one, without waiting for it.
        for address in addresses { IOBluetoothDevice(addressString: address)?.openConnection(self) }
    }

    /// Told how a connection went. Required by `openConnection(_:)`; there's nothing to do about it.
    /// - Parameters:
    ///   - device: The device.
    ///   - status: How it went.
    @objc(connectionComplete:status:)
    func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {}

    /// Whether a Bluetooth device class is a mouse, a trackpad or a keyboard.
    /// - Parameters:
    ///   - major: The major class; 5 is everything one puts beside a computer.
    ///   - minor: The minor class; its upper two bits say keyboard and pointer.
    nonisolated static func isInput(major: BluetoothDeviceClassMajor, minor: BluetoothDeviceClassMinor) -> Bool {
        // Not game controllers or remotes, which have neither bit.
        major == 5 && minor & 0x30 != 0
    }
}
