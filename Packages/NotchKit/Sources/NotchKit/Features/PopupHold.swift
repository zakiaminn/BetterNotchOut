// Foundation provides UUID.
import Foundation

/// Keeps popups off the island for a while, as Quiet Popups does during a Focus (NOTI-10).
///
/// It's asked before anything is shown, so a feature can also know beforehand that its card would have to wait
/// (`FeatureContext.holdsPopups(_:)`), and take back one that's no longer news.
public struct PopupHold {
    /// Whether popups that matter this much have to wait right now.
    let holds: @MainActor (PopupImportance) -> Bool
    /// Takes one that has to wait.
    let keep: @MainActor (IslandPopup) -> Void
    /// Forgets one, if it has it.
    let drop: @MainActor (UUID) -> Void

    /// Creates a hold.
    /// - Parameters:
    ///   - holds: Whether popups that matter this much have to wait right now.
    ///   - keep: Takes one that has to wait.
    ///   - drop: Forgets one by its identity; most of the time it doesn't have it.
    public init(
        holds: @escaping @MainActor (PopupImportance) -> Bool, keep: @escaping @MainActor (IslandPopup) -> Void,
        drop: @escaping @MainActor (UUID) -> Void
    ) {
        // Kept.
        self.holds = holds
        // Kept.
        self.keep = keep
        // Kept.
        self.drop = drop
    }
}
