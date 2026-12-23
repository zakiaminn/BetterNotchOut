// AppKit provides the app's windows.
import AppKit
// NotchKit converts between the coordinate systems.
import NotchKit

/// One of the app's own windows with a title bar, such as Settings.
///
/// The Accessibility API is for other apps: asking it about ourselves would make us wait for our own
/// answer. AppKit knows our windows anyway.
struct OwnWindow {
    /// Where it is, in global top-left points.
    let frame: CGRect
    /// Whether its size can change.
    let isResizable: Bool
    /// Puts it somewhere else, in the same points.
    let move: @MainActor (CGRect) -> Void

    /// The ones on this desktop, without the island, panels and sheets.
    @MainActor static func open() -> [OwnWindow] {
        // Those with a title bar, as people move them.
        NSApp.windows.filter(isMovedByHand).map { window in
            // Described.
            OwnWindow(
                frame: ScreenMap.flip(window.frame, primaryHeight: ScreenMap.primaryHeight),
                isResizable: window.styleMask.contains(.resizable),
                move: { target in
                    // The least height its content needs, which AppKit only keeps while someone drags.
                    let least = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize))
                        .height
                    // The top edge counts; a short window keeps its least height and reaches lower.
                    let frame = CGRect(
                        x: target.minX, y: target.minY, width: target.width,
                        height: max(target.height, least, window.minSize.height))
                    // Back to AppKit's points.
                    window.setFrame(ScreenMap.flip(frame, primaryHeight: ScreenMap.primaryHeight), display: true)
                })
        }
    }

    /// Whether a window is one people move around, and is on this desktop now.
    /// - Parameter window: The window.
    @MainActor private static func isMovedByHand(_ window: NSWindow) -> Bool {
        // A normal window with a title bar; open panels and alerts are panels.
        window.styleMask.contains(.titled) && !(window is NSPanel) && window.sheetParent == nil
            // Showing here, not in the Dock and not in full screen.
            && window.isVisible && window.isOnActiveSpace && !window.isMiniaturized
            && !window.styleMask.contains(.fullScreen)
    }
}
