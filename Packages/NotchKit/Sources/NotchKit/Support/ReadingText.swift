// Foundation provides the formatters.
import Foundation

/// Hardware readings as short text, the same in every feature.
public enum ReadingText {
    /// A temperature in the unit the user's region uses: "61°".
    /// - Parameter celsius: The temperature in degrees Celsius.
    public static func temperature(_ celsius: Double) -> String {
        // Converted and rounded the way weather is.
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(
                .measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    /// An amount of memory, in powers of two: "9.4 GB".
    /// - Parameter bytes: The bytes.
    public static func memory(_ bytes: UInt64) -> String {
        // As Activity Monitor counts.
        Int64(clamping: bytes).formatted(.byteCount(style: .memory))
    }

    /// An amount of data or disk space, in powers of ten: "512 GB".
    /// - Parameter bytes: The bytes.
    public static func data(_ bytes: UInt64) -> String {
        // As Finder counts.
        Int64(clamping: bytes).formatted(.byteCount(style: .file))
    }

    /// A transfer speed: "1.2 MB/s".
    /// - Parameter bytesPerSecond: The bytes each second.
    public static func speed(_ bytesPerSecond: Double) -> String {
        // Never negative, never endless.
        let bytes = bytesPerSecond.isFinite ? max(bytesPerSecond, 0) : 0
        // Per second.
        return String(localized: "\(data(UInt64(bytes)))/s", bundle: .module)
    }

    /// A share as a whole percentage: "42%".
    /// - Parameter share: The share, 0…1.
    public static func percent(_ share: Double) -> String {
        // In the user's own style.
        share.formatted(.percent.precision(.fractionLength(0)))
    }

    /// A length of time: "2h 5m".
    /// - Parameter minutes: The minutes.
    public static func minutes(_ minutes: Int) -> String {
        // Hours and minutes, as short as the language allows.
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }
}
