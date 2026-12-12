// Observation provides the @Observable macro.
import Observation

/// Whether a macOS Focus is on, as the Focus Modes feature last read it.
///
/// Reading the Focus database needs Full Disk Access, so only Focus Modes does it. It publishes
/// what it sees here, and other features (HUD sounds) stay quiet while a Focus is on. `isOn` is
/// nil while nobody knows: Focus Modes is off, or can't read the database.
@MainActor
@Observable
public final class SystemFocus {
    /// The one the app shares.
    public static let shared = SystemFocus()

    /// True while a Focus is on, false while none is, nil when unknown.
    public var isOn: Bool?

    /// Creates a state; the app uses `shared`, tests make their own.
    public init() {}

    /// Whether to stay quiet: only when a Focus is known to be on.
    public var wantsQuiet: Bool {
        // Unknown counts as not on.
        isOn == true
    }
}
