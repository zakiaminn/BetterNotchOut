// CoreGraphics provides display IDs.
import CoreGraphics
// SystemBridge reads the displays' presets.
import SystemBridge

/// Why no display gets any brighter.
enum BrightnessLimit: Equatable, Sendable {
    /// No display here can show more than plain white.
    case noDisplay
    /// The display's preset ends at plain white, and it has another one that doesn't.
    case preset(current: DisplayPreset, brighter: DisplayPreset)
    /// macOS allows nothing right now and doesn't say why.
    case macOS
}

/// What a look at the screens found.
struct ScreenFinding: Equatable, Sendable {
    /// The screens that can be brightened, with what they allow right now.
    let screens: [BrightScreen]
    /// Why there are none; nil when there are some.
    let limit: BrightnessLimit?

    /// Sorts the screens out.
    ///
    /// A preset that ends at plain white still gives a screen room while it's turned down, up to the brightness
    /// its own slider reaches, and none at all at full brightness. So such a screen doesn't count.
    /// - Parameters:
    ///   - screens: The screens with room above white, as far as macOS says.
    ///   - presets: The presets of those that have any.
    init(screens: [BrightScreen], presets: [CGDirectDisplayID: DisplayPresets]) {
        // Without the ones whose preset ends at white.
        self.screens = screens.filter { presets[$0.id]?.current.goesPastWhite != false }
        // The first display that only needs another preset, always the same one.
        let held = presets.sorted { $0.key < $1.key }.map(\.value).first {
            // Held back now, but not with the other one.
            !$0.current.goesPastWhite && $0.brighter != nil
        }
        // Something can be brightened.
        if !self.screens.isEmpty {
            // Nothing in the way.
            limit = nil
        } else if let held, let brighter = held.brighter {
            // The user can change that.
            limit = .preset(current: held.current, brighter: brighter)
        } else {
            // Nobody can.
            limit = .noDisplay
        }
    }
}

/// Looks at the screens and their presets. Reading the presets takes macOS a moment, so they're only read again
/// when the most a screen can do has changed, which is what another preset does. AppKit tells of that change only
/// once something bright is on the screen; whoever can't wait for it asks for a fresh look.
@MainActor
final class ScreenSurvey {
    /// Asks the screens.
    private let range: any BrightRange
    /// Reads the presets.
    private let reader: any DisplayPresetReading
    /// The most each screen could do when the presets were read; nil before that.
    private var ceilings: [CGDirectDisplayID: Double]?
    /// The presets then.
    private var presets: [CGDirectDisplayID: DisplayPresets] = [:]

    /// Creates a survey; nothing is read yet.
    /// - Parameters:
    ///   - range: Asks the screens.
    ///   - reader: Reads the presets.
    init(range: any BrightRange, reader: any DisplayPresetReading) {
        // Kept.
        self.range = range
        // Kept.
        self.reader = reader
    }

    /// Looks at the screens.
    /// - Parameter fresh: Reads the presets in any case.
    func look(fresh: Bool = false) async -> ScreenFinding {
        // The most each one can do.
        let now = Dictionary(range.screens().map { ($0.id, $0.ceiling) }, uniquingKeysWith: { first, _ in first })
        // Not known yet, or not the same any more.
        if fresh || now != ceilings {
            // Read.
            presets = await reader.presets()
            // For the next look.
            ceilings = now
        }
        // The screens as they are now, since reading took a moment.
        return ScreenFinding(screens: range.screens(), presets: presets)
    }
}
