// CoreGraphics provides displays and their modes.
import CoreGraphics
// Foundation provides rounding.
import Foundation

/// One display and the refresh rates it offers at its current resolution.
public struct DisplayModes: Equatable, Sendable, Identifiable {
    /// The display.
    public let id: CGDirectDisplayID
    /// Whether it's the Mac's own screen.
    public let isBuiltIn: Bool
    /// Refresh rates in hertz, lowest first. Empty when the display doesn't say.
    public let rates: [Double]
    /// The rate it runs at, or nil when the display doesn't say.
    public let currentRate: Double?

    /// Describes a display.
    /// - Parameters:
    ///   - id: The display.
    ///   - isBuiltIn: Whether it's the Mac's own screen.
    ///   - rates: Its refresh rates.
    ///   - currentRate: The one it runs at.
    public init(id: CGDirectDisplayID, isBuiltIn: Bool, rates: [Double], currentRate: Double?) {
        // Kept.
        self.id = id
        // Kept.
        self.isBuiltIn = isBuiltIn
        // Kept.
        self.rates = rates
        // Kept.
        self.currentRate = currentRate
    }
}

/// A display mode without its Core Graphics object, so choosing one can be tested.
public struct DisplayModeInfo: Equatable, Sendable {
    /// Width in points.
    public let width: Int
    /// Height in points.
    public let height: Int
    /// Width in pixels.
    public let pixelWidth: Int
    /// Height in pixels.
    public let pixelHeight: Int
    /// Refresh rate in hertz; 0 when the display doesn't say.
    public let rate: Double
    /// Whether macOS offers it for the desktop.
    public let isUsable: Bool

    /// Describes a mode.
    /// - Parameters:
    ///   - width: Width in points.
    ///   - height: Height in points.
    ///   - pixelWidth: Width in pixels.
    ///   - pixelHeight: Height in pixels.
    ///   - rate: Refresh rate in hertz.
    ///   - isUsable: Whether macOS offers it for the desktop.
    public init(width: Int, height: Int, pixelWidth: Int, pixelHeight: Int, rate: Double, isUsable: Bool = true) {
        // Kept.
        self.width = width
        // Kept.
        self.height = height
        // Kept.
        self.pixelWidth = pixelWidth
        // Kept.
        self.pixelHeight = pixelHeight
        // Kept.
        self.rate = rate
        // Kept.
        self.isUsable = isUsable
    }

    /// Whether another mode looks exactly the same apart from its refresh rate.
    /// - Parameter other: The other mode.
    public func hasSameSize(as other: DisplayModeInfo) -> Bool {
        // Points and pixels, so sharpness doesn't change either.
        width == other.width && height == other.height && pixelWidth == other.pixelWidth
            && pixelHeight == other.pixelHeight
    }

    /// The refresh rates on offer without changing the size, each once, lowest first.
    /// - Parameters:
    ///   - modes: Every mode of the display.
    ///   - current: The mode it's in.
    public static func rates(in modes: [DisplayModeInfo], matching current: DisplayModeInfo) -> [Double] {
        // Same size, usable, and a rate that's known.
        let rates = modes.filter { $0.isUsable && $0.rate > 0 && $0.hasSameSize(as: current) }.map(\.rate)
        // Each once: 59.94 and 60 stay apart, rounding noise doesn't.
        return rates.sorted().reduce(into: []) { list, rate in
            // New enough.
            if list.last.map({ rate - $0 > 0.01 }) ?? true { list.append(rate) }
        }
    }
}

/// Lists displays and changes their refresh rate.
public protocol DisplayModeControlling: Sendable {
    /// Every display that's on, the Mac's own first.
    func displays() async -> [DisplayModes]
    /// Changes a display's refresh rate and nothing else.
    /// - Parameters:
    ///   - rate: One of the display's `rates`.
    ///   - display: The display.
    /// - Returns: Whether it changed.
    func setRate(_ rate: Double, of display: CGDirectDisplayID) async -> Bool
}

/// Display modes through Core Graphics. Public API.
public actor DisplayModesBridge: DisplayModeControlling {
    /// The shared instance.
    public static let shared = DisplayModesBridge()

    /// Creates a controller.
    public init() {}

    /// Every display that's on, the Mac's own first.
    public func displays() -> [DisplayModes] {
        // Room for more than any Mac drives.
        var identifiers = [CGDirectDisplayID](repeating: 0, count: 16)
        // How many there are.
        var count: UInt32 = 0
        // Listed.
        guard CGGetActiveDisplayList(UInt32(identifiers.count), &identifiers, &count) == .success else { return [] }
        // Each one.
        return identifiers.prefix(Int(count)).map { display in
            // Its modes, reduced to what matters.
            let modes = Self.modes(of: display).map(Self.describe)
            // The one it's in.
            let current = CGDisplayCopyDisplayMode(display).map(Self.describe)
            // Together.
            return DisplayModes(
                id: display, isBuiltIn: CGDisplayIsBuiltin(display) != 0,
                rates: current.map { DisplayModeInfo.rates(in: modes, matching: $0) } ?? [],
                currentRate: current.flatMap { $0.rate > 0 ? $0.rate : nil })
        }
        // The Mac's own first.
        .sorted { ($0.isBuiltIn ? 0 : 1, $0.id) < ($1.isBuiltIn ? 0 : 1, $1.id) }
    }

    /// Changes a display's refresh rate and nothing else.
    /// - Parameters:
    ///   - rate: One of the display's rates.
    ///   - display: The display.
    public func setRate(_ rate: Double, of display: CGDirectDisplayID) -> Bool {
        // The mode it's in.
        guard let current = CGDisplayCopyDisplayMode(display).map(Self.describe) else { return false }
        // The same size at the wanted rate.
        let wanted = Self.modes(of: display).first { mode in
            // Reduced.
            let info = Self.describe(mode)
            // Same size, usable, right rate.
            return info.isUsable && info.hasSameSize(as: current) && abs(info.rate - rate) < 0.01
        }
        // Not on offer.
        guard let wanted else { return false }
        // One change.
        var configuration: CGDisplayConfigRef?
        // Begun.
        guard CGBeginDisplayConfiguration(&configuration) == .success else { return false }
        // Asked for.
        guard CGConfigureDisplayWithDisplayMode(configuration, display, wanted, nil) == .success else {
            // Nothing changed.
            CGCancelDisplayConfiguration(configuration)
            // Refused.
            return false
        }
        // Kept after quitting, like a choice in System Settings.
        return CGCompleteDisplayConfiguration(configuration, .permanently) == .success
    }

    /// Every mode of a display, with the Retina ones that share a size with a plain one.
    /// - Parameter display: The display.
    private static func modes(of display: CGDirectDisplayID) -> [CGDisplayMode] {
        // Without this option macOS leaves out near-duplicates, which the rates are.
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        // Listed.
        return CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
    }

    /// Reduces a mode to what matters.
    /// - Parameter mode: The mode.
    private static func describe(_ mode: CGDisplayMode) -> DisplayModeInfo {
        // Its numbers.
        DisplayModeInfo(
            width: mode.width, height: mode.height, pixelWidth: mode.pixelWidth, pixelHeight: mode.pixelHeight,
            rate: mode.refreshRate, isUsable: mode.isUsableForDesktopGUI())
    }
}

/// Displays held in memory, for tests.
public actor MemoryDisplayModes: DisplayModeControlling {
    /// The displays.
    public private(set) var current: [DisplayModes]

    /// Creates displays.
    /// - Parameter displays: The displays.
    public init(_ displays: [DisplayModes]) {
        // Kept.
        current = displays
    }

    /// The displays.
    public func displays() -> [DisplayModes] {
        // As given.
        current
    }

    /// Changes a display's rate if it offers it.
    /// - Parameters:
    ///   - rate: The rate.
    ///   - display: The display.
    public func setRate(_ rate: Double, of display: CGDirectDisplayID) -> Bool {
        // Only a known display and a rate it offers.
        guard let index = current.firstIndex(where: { $0.id == display }), current[index].rates.contains(rate)
        else { return false }
        // As it was.
        let old = current[index]
        // With the new rate.
        current[index] = DisplayModes(id: old.id, isBuiltIn: old.isBuiltIn, rates: old.rates, currentRate: rate)
        // Done.
        return true
    }
}
