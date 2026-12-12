// CoreGraphics provides the gamma tables.
import CoreGraphics
// Foundation provides UserDefaults.
import Foundation

/// Scales what a display shows, below 1 to dim past its darkest backlight and above 1 to use an
/// HDR display's extra range. Each owner (a feature) has its own factor; they multiply.
public protocol GammaControlling: Sendable {
    /// Scales a display's picture; 1 takes the owner's factor away.
    /// - Parameters:
    ///   - factor: From `GammaBridge.range`.
    ///   - owner: Whose factor it is, usually a feature's ID.
    ///   - display: The display.
    /// - Returns: Whether it changed.
    @discardableResult func setFactor(_ factor: Double, owner: String, of display: CGDirectDisplayID) async -> Bool
    /// Takes an owner's factors away from every display.
    /// - Parameter owner: Whose.
    func restore(owner: String) async
}

/// Gamma tables through Core Graphics.
///
/// macOS puts the user's own color profile back by itself when the app quits or crashes, so a
/// dimmed screen never outlives the app.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.Gamma.disabled -bool YES`.
public actor GammaBridge: GammaControlling {
    /// The shared instance; it does nothing outside a real app bundle, so tests can't dim the
    /// screen they're run on.
    public static let shared = GammaBridge(isAllowed: Bundle.main.bundlePath.hasSuffix(".app"))
    /// The bridge's kill switch (`SystemBridge.Gamma.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "Gamma")
    /// The factors taken: never darker than a tenth, never brighter than double.
    public static let range = 0.1...2.0
    /// Entries in a table; every display takes 256.
    static let tableSize = 256

    /// Whether anything may be changed.
    private let isAllowed: Bool
    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// Each changed display's own table, from before the first change.
    private var originals: [CGDirectDisplayID: GammaTable] = [:]
    /// Each owner's factor, by display.
    private var factors: [CGDirectDisplayID: [String: Double]] = [:]

    /// One display's table: how bright each color is shown for each step.
    struct GammaTable: Equatable, Sendable {
        /// Red.
        var red: [CGGammaValue]
        /// Green.
        var green: [CGGammaValue]
        /// Blue.
        var blue: [CGGammaValue]

        /// Every step multiplied by a factor.
        /// - Parameter factor: The factor.
        func scaled(by factor: Double) -> GammaTable {
            /// One color multiplied.
            /// - Parameter values: Its steps.
            func scale(_ values: [CGGammaValue]) -> [CGGammaValue] {
                // Never below black; above 1 only matters on HDR displays.
                values.map { max($0 * CGGammaValue(factor), 0) }
            }
            // All three alike, so colors keep their balance.
            return GammaTable(red: scale(red), green: scale(green), blue: scale(blue))
        }
    }

    /// Creates a bridge.
    /// - Parameters:
    ///   - isAllowed: Whether anything may be changed.
    ///   - defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(isAllowed: Bool, defaultsSuiteName: String? = nil) {
        // Kept.
        self.isAllowed = isAllowed
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Scales a display's picture; 1 takes the owner's factor away.
    /// - Parameters:
    ///   - factor: The factor.
    ///   - owner: Whose factor it is.
    ///   - display: The display.
    @discardableResult
    public func setFactor(_ factor: Double, owner: String, of display: CGDirectDisplayID) -> Bool {
        // Not from tests, and not when switched off.
        guard isAllowed, !Self.killSwitch.isEngaged(in: defaults), factor.isFinite else { return false }
        // Within range.
        let wanted = min(max(factor, Self.range.lowerBound), Self.range.upperBound)
        // Kept; 1 needs no keeping.
        factors[display, default: [:]][owner] = wanted == 1 ? nil : wanted
        // Shown.
        return apply(to: display)
    }

    /// Takes an owner's factors away from every display.
    /// - Parameter owner: Whose.
    public func restore(owner: String) {
        // Each display it changed.
        for display in factors.keys where factors[display]?[owner] != nil {
            // Gone.
            factors[display]?[owner] = nil
            // Shown without it.
            apply(to: display)
        }
    }

    /// Every owner's factor together, within range.
    /// - Parameter factors: The factors.
    static func combined(_ factors: [String: Double]) -> Double {
        // Multiplied.
        let product = factors.values.reduce(1, *)
        // Never too dark to read, never absurdly bright.
        return min(max(product, range.lowerBound), range.upperBound)
    }

    /// Shows a display with its factors.
    /// - Parameter display: The display.
    /// - Returns: Whether it changed.
    @discardableResult
    private func apply(to display: CGDirectDisplayID) -> Bool {
        // As it was before the first change.
        guard let original = originals[display] ?? Self.read(display) else { return false }
        // Kept.
        originals[display] = original
        // Every owner's together.
        let factor = Self.combined(factors[display] ?? [:])
        // Changed.
        let table = original.scaled(by: factor)
        // Shown.
        let status = CGSetDisplayTransferByTable(
            display, UInt32(table.red.count), table.red, table.green, table.blue)
        // Back to normal: read it fresh next time, since the color profile may change meanwhile.
        if factors[display]?.isEmpty ?? true { originals[display] = nil }
        // The answer.
        return status == .success
    }

    /// A display's table now.
    /// - Parameter display: The display.
    private static func read(_ display: CGDirectDisplayID) -> GammaTable? {
        // Room for each color.
        var table = GammaTable(
            red: .init(repeating: 0, count: tableSize), green: .init(repeating: 0, count: tableSize),
            blue: .init(repeating: 0, count: tableSize))
        // How many were filled in.
        var count: UInt32 = 0
        // Asked.
        guard
            CGGetDisplayTransferByTable(
                display, UInt32(tableSize), &table.red, &table.green, &table.blue, &count) == .success, count > 1
        else { return nil }
        // Only the filled ones.
        return GammaTable(
            red: Array(table.red.prefix(Int(count))), green: Array(table.green.prefix(Int(count))),
            blue: Array(table.blue.prefix(Int(count))))
    }
}

/// Gamma held in memory, for tests.
public actor MemoryGamma: GammaControlling {
    /// Each changed display's factors, by owner.
    public private(set) var factors: [CGDirectDisplayID: [String: Double]] = [:]
    /// Who put their displays back, in order.
    public private(set) var restored: [String] = []

    /// Creates unchanged displays.
    public init() {}

    /// Remembers a factor.
    /// - Parameters:
    ///   - factor: The factor.
    ///   - owner: Whose.
    ///   - display: The display.
    @discardableResult
    public func setFactor(_ factor: Double, owner: String, of display: CGDirectDisplayID) -> Bool {
        // 1 is unchanged.
        factors[display, default: [:]][owner] = factor == 1 ? nil : factor
        // Done.
        return true
    }

    /// Forgets an owner's factors.
    /// - Parameter owner: Whose.
    public func restore(owner: String) {
        // On every display.
        for display in factors.keys { factors[display]?[owner] = nil }
        // Remembered.
        restored.append(owner)
    }
}
