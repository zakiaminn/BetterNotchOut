// SwiftUI provides the row view.
import SwiftUI
// SystemBridge says why the lock screen can't be reached.
import SystemBridge

/// Says whether this macOS lets the app show anything on the lock screen. Every feature that needs it
/// has this row, so a new macOS that changes things gets a sentence instead of a blank screen.
public struct LockSpaceStatusRow: View {
    /// The way onto the lock screen.
    let screenLock: ScreenLock
    /// The answer, once it's known.
    @State private var availability: BridgeAvailability?

    /// Creates the row.
    /// - Parameter screenLock: The way onto the lock screen.
    public init(screenLock: ScreenLock) {
        // Kept.
        self.screenLock = screenLock
    }

    /// One line with a symbol.
    public var body: some View {
        // The symbol and the words.
        Label {
            // What it means.
            Text(verbatim: Self.text(for: availability))
        } icon: {
            // Fine, or not.
            Image(systemName: availability?.isAvailable == false ? "exclamationmark.triangle" : "checkmark.circle")
        }
        // Quieter than a setting.
        .foregroundStyle(.secondary)
        // Asked when somebody looks.
        .task { availability = await screenLock.spaceAvailability() }
    }

    /// What an answer means for the user.
    /// - Parameter availability: The answer, or nil while it isn't known.
    public static func text(for availability: BridgeAvailability?) -> String {
        // Each reason.
        switch availability {
        // Works, as far as can be told without locking.
        case .available, nil:
            String(localized: "The lock screen can show the island and its widgets on this Mac.", bundle: .module)
        // Turned off by hand.
        case .killed:
            String(localized: "Showing things on the lock screen is turned off for BetterNotchOut.", bundle: .module)
        // Changed by Apple.
        default:
            String(localized: "The lock screen isn't available to apps on this version of macOS.", bundle: .module)
        }
    }
}
