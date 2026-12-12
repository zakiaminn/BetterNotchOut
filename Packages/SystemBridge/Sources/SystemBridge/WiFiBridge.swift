// CoreWLAN describes the Wi-Fi connection.
import CoreWLAN
// Foundation provides text.
import Foundation
// Security reads saved passwords, which makes macOS ask first.
import Security

/// The Wi-Fi connection as it is now.
public struct WiFiDetails: Equatable, Sendable {
    /// The network's name, or nil without permission to know it (Location).
    public var name: String?
    /// Signal strength in dBm; closer to 0 is stronger.
    public var signal: Int
    /// Background noise in dBm; lower is better.
    public var noise: Int
    /// The band, like "5 GHz", or nil when unknown.
    public var band: String?
    /// The channel's number.
    public var channel: Int?
    /// The channel's width in megahertz.
    public var width: Int?
    /// The link's speed in megabits a second.
    public var rate: Double
    /// The Wi-Fi generation, like "Wi-Fi 6", or nil when unknown.
    public var generation: String?

    /// Creates details.
    /// - Parameters:
    ///   - name: The network's name.
    ///   - signal: Signal strength.
    ///   - noise: Background noise.
    ///   - band: The band.
    ///   - channel: The channel's number.
    ///   - width: The channel's width.
    ///   - rate: The link's speed.
    ///   - generation: The Wi-Fi generation.
    public init(
        name: String? = nil, signal: Int, noise: Int, band: String? = nil, channel: Int? = nil, width: Int? = nil,
        rate: Double, generation: String? = nil
    ) {
        // Kept.
        self.name = name
        // Kept.
        self.signal = signal
        // Kept.
        self.noise = noise
        // Kept.
        self.band = band
        // Kept.
        self.channel = channel
        // Kept.
        self.width = width
        // Kept.
        self.rate = rate
        // Kept.
        self.generation = generation
    }

    /// How far the signal is above the noise, in decibels.
    public var margin: Int {
        // The difference.
        signal - noise
    }

    /// Bars out of 4, the way people read a signal.
    public var bars: Int {
        // Strong, good, fair, weak, hardly there.
        switch signal {
        // Next to the router.
        case -55...0: 4
        // Good for everything.
        case -67..<(-55): 3
        // Fine for pages and mail.
        case -75..<(-67): 2
        // Drops out.
        case -85..<(-75): 1
        // Not usable.
        default: 0
        }
    }
}

/// Why a saved password couldn't be read.
public enum WiFiPasswordError: Error, Equatable, Sendable {
    /// No password is saved for that network (an open one, or one from iCloud that isn't here).
    case notFound
    /// The user said no, or macOS did.
    case refused
}

/// Reads the Wi-Fi connection.
public protocol WiFiReading: Sendable {
    /// The connection, or nil while Wi-Fi is off or not connected.
    func details() async -> WiFiDetails?
    /// A saved network's password. macOS asks for an administrator's name and password first.
    /// - Parameter network: The network's name.
    func password(for network: String) async throws -> String
}

/// Wi-Fi through CoreWLAN, and saved passwords through the system's keychain. Public API.
public actor WiFiBridge: WiFiReading {
    /// The shared instance.
    public static let shared = WiFiBridge()
    /// What macOS files Wi-Fi passwords under.
    static let keychainService = "AirPort"

    /// Creates a reader.
    public init() {}

    /// The connection, or nil while Wi-Fi is off or not connected.
    public func details() -> WiFiDetails? {
        // The Mac's Wi-Fi, switched on.
        guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else { return nil }
        // The channel; there's none while not connected.
        guard let channel = interface.wlanChannel(), interface.rssiValue() != 0 else { return nil }
        // Together.
        return WiFiDetails(
            name: interface.ssid(), signal: interface.rssiValue(), noise: interface.noiseMeasurement(),
            band: Self.band(channel.channelBand), channel: channel.channelNumber,
            width: Self.width(channel.channelWidth), rate: interface.transmitRate(),
            generation: Self.generation(interface.activePHYMode()))
    }

    /// A band's name.
    /// - Parameter band: The band.
    private static func band(_ band: CWChannelBand) -> String? {
        // The three there are.
        switch band {
        // The oldest.
        case .band2GHz: "2.4 GHz"
        // The usual.
        case .band5GHz: "5 GHz"
        // The newest.
        case .band6GHz: "6 GHz"
        // Not said.
        default: nil
        }
    }

    /// A channel's width in megahertz.
    /// - Parameter width: The width.
    private static func width(_ width: CWChannelWidth) -> Int? {
        // The four there are.
        switch width {
        // Narrow.
        case .width20MHz: 20
        // Two together.
        case .width40MHz: 40
        // Four.
        case .width80MHz: 80
        // Eight.
        case .width160MHz: 160
        // Not said.
        default: nil
        }
    }

    /// A Wi-Fi standard's everyday name.
    /// - Parameter mode: The standard.
    private static func generation(_ mode: CWPHYMode) -> String? {
        // By the standard's number, which newer systems add to.
        switch mode.rawValue {
        // 802.11n.
        case CWPHYMode.mode11n.rawValue: "Wi-Fi 4"
        // 802.11ac.
        case CWPHYMode.mode11ac.rawValue: "Wi-Fi 5"
        // 802.11ax.
        case CWPHYMode.mode11ax.rawValue: "Wi-Fi 6"
        // 802.11be, which the oldest supported system has no name for.
        case 7: "Wi-Fi 7"
        // Older ones have no everyday name.
        default: nil
        }
    }

    /// A saved network's password.
    /// - Parameter network: The network's name.
    public func password(for network: String) async throws -> String {
        // macOS's own prompt blocks until it's answered, so it waits on a thread of its own.
        try await withCheckedThrowingContinuation { continuation in
            // In the background.
            DispatchQueue.global(qos: .userInitiated).async {
                // What to look for.
                let query: [CFString: Any] = [
                    kSecClass: kSecClassGenericPassword, kSecAttrService: Self.keychainService,
                    kSecAttrAccount: network, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne,
                ]
                // The answer.
                var item: CFTypeRef?
                // Asked; this is where the prompt shows.
                let status = SecItemCopyMatching(query as CFDictionary, &item)
                // Found and allowed.
                if status == errSecSuccess, let data = item as? Data {
                    // As text.
                    continuation.resume(returning: String(decoding: data, as: UTF8.self))
                } else {
                    // Missing, or refused.
                    continuation.resume(
                        throwing: status == errSecItemNotFound ? WiFiPasswordError.notFound : .refused)
                }
            }
        }
    }
}

/// Wi-Fi held in memory, for tests.
public actor MemoryWiFi: WiFiReading {
    /// The connection.
    public private(set) var current: WiFiDetails?
    /// Saved passwords by network.
    private let passwords: [String: String]
    /// The networks whose password was asked for, in order.
    public private(set) var asked: [String] = []

    /// Creates a connection.
    /// - Parameters:
    ///   - details: The connection.
    ///   - passwords: Saved passwords by network.
    public init(_ details: WiFiDetails?, passwords: [String: String] = [:]) {
        // Kept.
        current = details
        // Kept.
        self.passwords = passwords
    }

    /// Changes the connection.
    /// - Parameter details: The connection now.
    public func set(_ details: WiFiDetails?) {
        // Kept.
        current = details
    }

    /// The connection.
    public func details() -> WiFiDetails? {
        // As given.
        current
    }

    /// A saved password.
    /// - Parameter network: The network.
    public func password(for network: String) throws -> String {
        // Remembered.
        asked.append(network)
        // Saved or not.
        guard let password = passwords[network] else { throw WiFiPasswordError.notFound }
        // Found.
        return password
    }
}
