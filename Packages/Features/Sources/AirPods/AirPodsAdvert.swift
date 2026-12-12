// Foundation provides Data.
import Foundation

/// What AirPods (and Beats) announce over Bluetooth LE while their case is open or they're out:
/// Apple's "proximity pairing" message, read the way public open-source decoders do.
///
/// Layout of the manufacturer data, after Apple's company ID (0x004C, little-endian):
/// type 0x07, length, a prefix byte, the model (2 bytes), a status byte, the buds' batteries (one
/// nibble each), the charging flags and case battery (one nibble each), and a lid counter. A
/// battery nibble of 0–10 means 0–100 %; 15 means unknown. Bit 0x20 of the status says which
/// bud is reported first.
struct AirPodsAdvert: Equatable, Sendable {
    /// The model code, e.g. 0x0E20 for AirPods Pro.
    let model: UInt16
    /// The left bud's battery (0–100), or nil when unknown.
    let left: Int?
    /// The right bud's battery, or nil when unknown.
    let right: Int?
    /// The case's battery, or nil when unknown (or no case).
    let caseLevel: Int?
    /// Whether the left bud is charging.
    let leftCharging: Bool
    /// Whether the right bud is charging.
    let rightCharging: Bool
    /// Whether the case is charging.
    let caseCharging: Bool
    /// Counts lid openings; a change means the case was opened again.
    let lidCounter: UInt8

    /// Apple's Bluetooth company ID.
    static let appleCompanyID: UInt16 = 0x004C
    /// The proximity pairing message type.
    static let proximityPairingType: UInt8 = 0x07

    /// Reads an advert from manufacturer data (company ID first), or nil when it isn't one.
    /// - Parameter data: The advertisement's manufacturer data.
    init?(manufacturerData data: Data) {
        // Copy into an array so indexes start at 0.
        let bytes = [UInt8](data)
        // Company ID, type, length, prefix, model (2), status, batteries, charging, lid: 11 bytes.
        guard bytes.count >= 11 else { return nil }
        // Apple's company ID, little-endian.
        guard UInt16(bytes[0]) | UInt16(bytes[1]) << 8 == Self.appleCompanyID else { return nil }
        // Proximity pairing only.
        guard bytes[2] == Self.proximityPairingType else { return nil }
        // The model, big-endian.
        model = UInt16(bytes[5]) << 8 | UInt16(bytes[6])
        // The status byte.
        let status = bytes[7]
        // Whether the left bud comes first.
        let flipped = status & 0x20 == 0
        // The buds' battery nibbles.
        let high = Int(bytes[8] >> 4)
        // The low nibble.
        let low = Int(bytes[8] & 0x0F)
        // Left and right, in the order the status gives.
        left = Self.level(flipped ? high : low)
        // The other bud.
        right = Self.level(flipped ? low : high)
        // The charging flags.
        let charging = bytes[9] >> 4
        // The case's nibble.
        caseLevel = Self.level(Int(bytes[9] & 0x0F))
        // Left charging.
        leftCharging = charging & (flipped ? 0b0010 : 0b0001) != 0
        // Right charging.
        rightCharging = charging & (flipped ? 0b0001 : 0b0010) != 0
        // Case charging.
        caseCharging = charging & 0b0100 != 0
        // The lid counter.
        lidCounter = bytes[10]
    }

    /// Creates an advert by hand (tests).
    /// - Parameters:
    ///   - model: The model code.
    ///   - left: Left battery.
    ///   - right: Right battery.
    ///   - caseLevel: Case battery.
    ///   - lidCounter: The lid counter.
    init(model: UInt16, left: Int?, right: Int?, caseLevel: Int?, lidCounter: UInt8 = 0) {
        // Each field.
        self.model = model
        // Left.
        self.left = left
        // Right.
        self.right = right
        // Case.
        self.caseLevel = caseLevel
        // Not charging.
        leftCharging = false
        // Not charging.
        rightCharging = false
        // Not charging.
        caseCharging = false
        // Lid.
        self.lidCounter = lidCounter
    }

    /// A battery nibble as a percentage, or nil when unknown.
    /// - Parameter nibble: 0–10, or 15 for unknown.
    static func level(_ nibble: Int) -> Int? {
        // 0–10 map to tens of percent; anything else is unknown.
        (0...10).contains(nibble) ? nibble * 10 : nil
    }

    /// The model's name.
    var name: String {
        // Known codes, else a generic name.
        Self.names[model] ?? "AirPods"
    }

    /// An SF Symbol for the model.
    var symbol: String {
        // Pick by family.
        switch model {
        // AirPods Max.
        case 0x0A20, 0x1F20: "airpodsmax"
        // AirPods Pro.
        case 0x0E20, 0x1420, 0x2420: "airpodspro"
        // Third generation and later.
        case 0x1320, 0x1920, 0x1B20: "airpods.gen3"
        // Beats.
        case 0x0320...0x0C20 where model != 0x0A20: "beats.headphones"
        // Everything else.
        default: "airpods"
        }
    }

    /// Model codes as public decoders list them.
    static let names: [UInt16: String] = [
        0x0220: "AirPods", 0x0F20: "AirPods (2nd generation)", 0x1320: "AirPods (3rd generation)",
        0x1920: "AirPods 4", 0x1B20: "AirPods 4", 0x0E20: "AirPods Pro", 0x1420: "AirPods Pro (2nd generation)",
        0x2420: "AirPods Pro (2nd generation)", 0x0A20: "AirPods Max", 0x1F20: "AirPods Max",
        0x0320: "Powerbeats3", 0x0520: "BeatsX", 0x0620: "Beats Solo3", 0x0920: "Beats Studio3",
        0x0B20: "Powerbeats Pro", 0x0C20: "Beats Solo Pro",
    ]

    /// A one-line summary: "L 80% · R 70% · Case 50%", skipping unknown parts.
    var summary: String {
        // The known parts.
        var parts: [String] = []
        // Left.
        if let left { parts.append("L \(left)%") }
        // Right.
        if let right { parts.append("R \(right)%") }
        // Case.
        if let caseLevel { parts.append(String(localized: "Case \(caseLevel)%", bundle: .module)) }
        // Joined.
        return parts.joined(separator: " · ")
    }
}
