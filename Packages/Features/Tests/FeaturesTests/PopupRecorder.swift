// NotchKit provides IslandPopup and ActivityCenter.
import NotchKit

/// Collects the popups a feature shows, for tests.
@MainActor
final class PopupRecorder {
    /// Every popup, oldest first.
    var popups: [IslandPopup] = []

    /// An activity center that hands its popups to this recorder.
    func center() -> ActivityCenter {
        // A fresh center.
        let center = ActivityCenter()
        // Record each popup.
        center.popupHandler = { [weak self] popup in self?.popups.append(popup) }
        // It stands in for an island on screen, so levels and cards are seen, wherever the pointer is.
        center.islandReach.update([.init(frame: .zero, showsLevels: true, cardIslands: [1])])
        // Ready.
        return center
    }
}
