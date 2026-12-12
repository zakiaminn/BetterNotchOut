// CoreFoundation provides the property values.
import CoreFoundation
// Foundation provides the clock and defaults.
import Foundation
// IOKit reaches the sensor.
import IOKit
// The HID side of IOKit delivers its reports.
import IOKit.hid
// The lock guarding the test double.
import os

/// How the chassis moves at one moment, in g (gravity included).
public struct MotionSample: Equatable, Sendable {
    /// When, in seconds since the Mac started.
    public let time: TimeInterval
    /// Across the chassis.
    public let x: Double
    /// Along it.
    public let y: Double
    /// Through it.
    public let z: Double

    /// Creates a sample.
    /// - Parameters:
    ///   - time: When.
    ///   - x: Across.
    ///   - y: Along.
    ///   - z: Through.
    public init(time: TimeInterval, x: Double, y: Double, z: Double) {
        // Kept.
        self.time = time
        // Kept.
        self.x = x
        // Kept.
        self.y = y
        // Kept.
        self.z = z
    }
}

/// Whether the chassis' motion can be felt.
public enum MotionAvailability: Equatable, Sendable {
    /// The sensor can be read.
    case available
    /// There's a sensor, but macOS keeps it for itself.
    case restricted
    /// This Mac has none (desktops, Intel Macs).
    case missing
    /// The kill switch is on.
    case killed
}

/// Feels knocks on the chassis.
public protocol MotionSensing: Sendable {
    /// Whether the sensor can be read on this Mac right now.
    func availability() async -> MotionAvailability
    /// Starts delivering samples.
    /// - Parameter handler: Receives each sample on a private thread.
    /// - Returns: Whether the sensor started.
    @discardableResult func start(_ handler: @escaping @Sendable (MotionSample) -> Void) async -> Bool
    /// Stops the sensor.
    func stop() async
}

/// Turns the sensor's reports into samples for the handler.
private final class MotionReceiver {
    /// The length of the reports with an acceleration in them.
    static let reportLength = 22
    /// Where its three 32-bit numbers start.
    static let firstValue = 6
    /// What one g is in the sensor's numbers.
    static let unitsPerG = 65_536.0

    /// Receives each sample.
    let handler: @Sendable (MotionSample) -> Void
    /// Where the system writes each report.
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: MotionReceiver.bufferSize)
    /// The buffer's size, more than any report.
    static let bufferSize = 256

    /// Creates a receiver.
    /// - Parameter handler: Receives each sample.
    init(handler: @escaping @Sendable (MotionSample) -> Void) {
        // Kept.
        self.handler = handler
    }

    /// Frees the buffer.
    deinit {
        // Nothing writes to it any more.
        buffer.deallocate()
    }

    /// Reads a report.
    /// - Parameters:
    ///   - bytes: The report.
    ///   - count: Its length.
    ///   - time: When it came.
    static func sample(from bytes: UnsafeRawPointer, count: Int, at time: TimeInterval) -> MotionSample? {
        // Other reports say other things.
        guard count >= reportLength else { return nil }
        // One of the three numbers.
        let value = { (index: Int) in
            // Not aligned in the report.
            Double(bytes.loadUnaligned(fromByteOffset: firstValue + index * 4, as: Int32.self)) / unitsPerG
        }
        // In g.
        return MotionSample(time: time, x: value(0), y: value(1), z: value(2))
    }
}

/// The accelerometer in Apple silicon laptops, through IOHID.
///
/// The sensor isn't documented, so this follows the private bridges' template: an actor, a kill
/// switch, and a reason when it can't be used. Recent versions of macOS mark the sensor as
/// restricted: it can be opened, but only Apple's own processes get its reports. That's checked
/// first, so the app can say so instead of waiting for knocks it will never feel.
public actor MotionBridge: MotionSensing {
    /// The shared instance.
    public static let shared = MotionBridge()
    /// The bridge's kill switch (`SystemBridge.Motion.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "Motion")

    /// The sensor's driver class.
    private static let driverClass = "AppleSPUHIDDriver"
    /// The vendor page its usage is on.
    private static let usagePage = 0xFF00
    /// The accelerometer's usage.
    private static let usage = 3
    /// The time between reports, in microseconds: often enough for a knock, which rings for about
    /// ten milliseconds.
    private static let reportInterval = 5_000

    /// The defaults the kill switch reads; tests inject a private suite.
    private let defaults: UserDefaults
    /// The open sensor, while started.
    private var device: IOHIDDevice?
    /// Where its reports arrive.
    private let queue = DispatchQueue(label: "motion", qos: .userInteractive)

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The suite, or the app's defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Looks the sensor up in the system's list of devices, without opening it.
    public func availability() -> MotionAvailability {
        // Switched off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Its driver.
        guard let driver = Self.findDriver() else { return .missing }
        // Released when done.
        defer { IOObjectRelease(driver) }
        // Whether macOS keeps it for itself.
        let restricted = IORegistryEntryCreateCFProperty(
            driver, "motionRestrictedService" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        // Anything but a clear yes is worth a try.
        return (restricted as? Bool) == true ? .restricted : .available
    }

    /// Opens the sensor and delivers its samples.
    /// - Parameter handler: Receives each sample on a private thread.
    /// - Returns: Whether the sensor started.
    @discardableResult
    public func start(_ handler: @escaping @Sendable (MotionSample) -> Void) -> Bool {
        // Not twice.
        guard device == nil else { return true }
        // Usable.
        guard availability() == .available, let service = Self.findDevice() else { return false }
        // Released when done; the device keeps its own hold.
        defer { IOObjectRelease(service) }
        // Opened for reading; others may read it too.
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service),
            IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
        else { return false }
        // Kept alive by the registration until the sensor is cancelled.
        let receiver = Unmanaged.passRetained(MotionReceiver(handler: handler))
        // Each report.
        IOHIDDeviceRegisterInputReportCallback(
            device, receiver.takeUnretainedValue().buffer, MotionReceiver.bufferSize,
            { context, _, _, _, _, report, length in
                // The receiver.
                guard let context else { return }
                // Still alive: it's released only after the last report.
                let receiver = Unmanaged<MotionReceiver>.fromOpaque(context).takeUnretainedValue()
                // Read.
                let sample = MotionReceiver.sample(
                    from: report, count: length, at: ProcessInfo.processInfo.systemUptime)
                // Handed over.
                if let sample { receiver.handler(sample) }
            }, receiver.toOpaque())
        // On a thread of its own.
        IOHIDDeviceSetDispatchQueue(device, queue)
        // After the last report.
        IOHIDDeviceSetCancelHandler(device) {
            // Nothing uses it any more.
            receiver.release()
        }
        // Reports may come.
        IOHIDDeviceActivate(device)
        // Switched on.
        Self.setReporting(true)
        // Kept.
        self.device = device
        // Started.
        return true
    }

    /// Stops the sensor.
    public func stop() {
        // Started.
        guard let device else { return }
        // Gone.
        self.device = nil
        // Switched off, so it doesn't run for nobody.
        Self.setReporting(false)
        // No more reports; the receiver is freed after the last one.
        IOHIDDeviceCancel(device)
    }

    /// Switches the sensor's reports on or off.
    /// - Parameter isOn: Which.
    private static func setReporting(_ isOn: Bool) {
        // Its driver.
        guard let driver = findDriver() else { return }
        // Released when done.
        defer { IOObjectRelease(driver) }
        // What it listens to.
        let values = [
            "SensorPropertyReportingState": isOn ? 1 : 0, "SensorPropertyPowerState": isOn ? 1 : 0,
            "ReportInterval": isOn ? reportInterval : 0,
        ]
        // Each one.
        for (name, value) in values { IORegistryEntrySetCFProperty(driver, name as CFString, value as CFNumber) }
    }

    /// The accelerometer's driver, to be released by the caller.
    private static func findDriver() -> io_service_t? {
        // By its class.
        find(driverClass)
    }

    /// The accelerometer as a HID device, to be released by the caller.
    private static func findDevice() -> io_service_t? {
        // By its class.
        find("AppleSPUHIDDevice")
    }

    /// The service of a class that is the accelerometer.
    /// - Parameter className: The class.
    private static func find(_ className: String) -> io_service_t? {
        // Every service of the class.
        var iterator: io_iterator_t = 0
        // Listed.
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS
        else { return nil }
        // Released when done.
        defer { IOObjectRelease(iterator) }
        // Each one.
        while case let service = IOIteratorNext(iterator), service != 0 {
            // A number in its description.
            let number = { (name: String) in
                IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? Int
            }
            // The one.
            if number("PrimaryUsagePage") == usagePage, number("PrimaryUsage") == usage { return service }
            // Another sensor.
            IOObjectRelease(service)
        }
        // None.
        return nil
    }

    /// Reads a report; for tests.
    /// - Parameters:
    ///   - report: The report's bytes.
    ///   - time: When it came.
    static func sample(from report: [UInt8], at time: TimeInterval) -> MotionSample? {
        // As the callback does.
        report.withUnsafeBytes { bytes in
            // Never empty.
            bytes.baseAddress.flatMap { MotionReceiver.sample(from: $0, count: bytes.count, at: time) }
        }
    }
}

/// A sensor fed by a test.
public final class MemoryMotionSensor: MotionSensing {
    /// The handler while started.
    private let handler = OSAllocatedUnfairLock<(@Sendable (MotionSample) -> Void)?>(initialState: nil)
    /// What availability reports.
    private let available: MotionAvailability

    /// Creates the double.
    /// - Parameter availability: What availability reports.
    public init(availability: MotionAvailability = .available) {
        // The answer.
        self.available = availability
    }

    /// The fixed answer.
    public func availability() async -> MotionAvailability {
        // As set.
        available
    }

    /// Keeps the handler.
    /// - Parameter handler: The handler.
    @discardableResult
    public func start(_ handler: @escaping @Sendable (MotionSample) -> Void) async -> Bool {
        // Only a usable one.
        guard available == .available else { return false }
        // Kept.
        self.handler.withLock { $0 = handler }
        // Started.
        return true
    }

    /// Drops the handler.
    public func stop() async {
        // Gone.
        handler.withLock { $0 = nil }
    }

    /// Whether started.
    public var isStarted: Bool {
        // With a handler.
        handler.withLock { $0 != nil }
    }

    /// Sends one sample.
    /// - Parameter sample: The sample.
    public func send(_ sample: MotionSample) {
        // To whoever listens.
        handler.withLock { $0 }?(sample)
    }
}
