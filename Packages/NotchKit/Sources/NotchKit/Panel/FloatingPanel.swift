// AppKit provides NSPanel and NSScreen.
import AppKit
// SwiftUI provides NSHostingView.
import SwiftUI

/// Where a floating window first appears, before the user moves it.
public enum FloatingPanelPlacement: Sendable {
    /// Bottom right of the main screen, above the Dock.
    case bottomTrailing
    /// Centered near the bottom of the main screen, above the Dock.
    case bottomCenter
}

/// A small window that floats above other apps' windows, on every Space and over full-screen apps,
/// that the user drags anywhere by its background (MUS-05, MUS-06). It never takes focus from the
/// app the user is in, remembers where it was left, and follows the capture privacy setting
/// (BEH-05) unless it's always kept out of captures.
///
/// Own it through `ResourceLedger.own(_:)`, so a feature's stop closes it.
@MainActor
public final class FloatingPanel {
    /// The window.
    public let window: NSPanel
    /// The settings, for capture privacy.
    private let settings: SettingsStore
    /// Left out of captures whatever the setting says.
    private let alwaysHiddenFromCaptures: Bool
    /// The capture privacy subscription.
    private var privacySubscription: ChangeSubscription?

    /// Makes the window; it stays hidden until `show()`.
    /// - Parameters:
    ///   - id: A stable name; the window's position is saved under it.
    ///   - size: The content's size in points.
    ///   - placement: Where it first appears.
    ///   - settings: The settings store, for capture privacy.
    ///   - alwaysHiddenFromCaptures: Keep it out of screenshots, recordings and screen sharing
    ///     whatever the setting says.
    ///   - content: The SwiftUI content; it draws its own background.
    public init(
        id: String, size: CGSize, placement: FloatingPanelPlacement, settings: SettingsStore,
        alwaysHiddenFromCaptures: Bool = false, content: AnyView
    ) {
        // A borderless panel that doesn't activate the app when clicked.
        let panel = FloatingNSPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        // Above normal windows.
        panel.level = .floating
        // On every Space, and beside full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Content draws its own rounded background.
        panel.backgroundColor = .clear
        // So the corners stay see-through.
        panel.isOpaque = false
        // A soft shadow under the content's shape.
        panel.hasShadow = true
        // Dragging the background moves it.
        panel.isMovableByWindowBackground = true
        // Stays up while other apps are in front.
        panel.hidesOnDeactivate = false
        // Only takes key when a control needs typing.
        panel.becomesKeyOnlyIfNeeded = true
        // Closing hides; the owner decides when it's gone for good.
        panel.isReleasedWhenClosed = false
        // Not in the Window menu.
        panel.isExcludedFromWindowsMenu = true
        // The SwiftUI content.
        panel.contentView = NSHostingView(rootView: content)
        // Keep it.
        window = panel
        // Keep the store.
        self.settings = settings
        // Keep the choice.
        self.alwaysHiddenFromCaptures = alwaysHiddenFromCaptures
        // Where it was left last time, or the default place.
        if !panel.setFrameUsingName(Self.autosaveName(id)) {
            // The default place.
            panel.setFrameOrigin(Self.defaultOrigin(for: size, placement: placement))
        }
        // Save where the user leaves it.
        panel.setFrameAutosaveName(Self.autosaveName(id))
        // Apply the privacy setting now.
        applyCapturePrivacy()
        // And whenever it changes.
        privacySubscription = settings.onChange(of: BehaviorSettings.capturePrivacy) { [weak self] _ in
            // Apply it again.
            self?.applyCapturePrivacy()
        }
    }

    /// Whether it's on screen.
    public var isVisible: Bool {
        // The window's own flag.
        window.isVisible
    }

    /// Puts it on screen without taking focus; brings it back if it was left off every screen.
    public func show() {
        // Already there.
        guard !window.isVisible else { return }
        // A screen was unplugged since: move it onto the main one.
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
            // The default place.
            window.setFrameOrigin(Self.defaultOrigin(for: window.frame.size, placement: .bottomTrailing))
        }
        // In front, without activating the app.
        window.orderFrontRegardless()
    }

    /// Takes it off screen.
    public func hide() {
        // Off screen.
        window.orderOut(nil)
    }

    /// Closes the window for good and stops following the settings.
    public func close() {
        // No more privacy updates.
        privacySubscription?.cancel()
        // Forget the subscription.
        privacySubscription = nil
        // Off screen.
        window.orderOut(nil)
        // Let AppKit tear it down.
        window.close()
    }

    /// Lets clicks fall through to the windows below, or not.
    /// - Parameter clickThrough: Whether it ignores the mouse.
    public func setClickThrough(_ clickThrough: Bool) {
        // The window's own switch.
        window.ignoresMouseEvents = clickThrough
    }

    /// Sets whether captures include the window.
    private func applyCapturePrivacy() {
        // Hidden when the owner says so, or when the user hides the island from captures.
        let hidden = alwaysHiddenFromCaptures || settings[BehaviorSettings.capturePrivacy] != .visible
        // Only write real changes.
        let sharing: NSWindow.SharingType = hidden ? .none : .readOnly
        // Apply.
        if window.sharingType != sharing { window.sharingType = sharing }
    }

    /// The name the window's frame is saved under.
    /// - Parameter id: The window's ID.
    static func autosaveName(_ id: String) -> String {
        // Prefixed so it can't collide with AppKit's own names.
        "BNOFloating.\(id)"
    }

    /// Where a window first appears on the main screen.
    /// - Parameters:
    ///   - size: The window's size.
    ///   - placement: Where it goes.
    static func defaultOrigin(for size: CGSize, placement: FloatingPanelPlacement) -> CGPoint {
        // The usable part of the main screen (below the menu bar, above the Dock).
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Pick by placement.
        return origin(for: size, placement: placement, in: visible)
    }

    /// Where a window of `size` goes in a screen's visible frame.
    /// - Parameters:
    ///   - size: The window's size.
    ///   - placement: Where it goes.
    ///   - visible: The screen's visible frame.
    static func origin(for size: CGSize, placement: FloatingPanelPlacement, in visible: CGRect) -> CGPoint {
        // A margin from the edges.
        let margin: CGFloat = 24
        // Pick by placement.
        switch placement {
        // Bottom right.
        case .bottomTrailing:
            // Inside the right and bottom edges.
            return CGPoint(x: visible.maxX - size.width - margin, y: visible.minY + margin)
        // Bottom center, a little higher so it reads like subtitles.
        case .bottomCenter:
            // Centered, above the bottom edge.
            return CGPoint(x: visible.midX - size.width / 2, y: visible.minY + margin * 3)
        }
    }
}

/// A panel that may become key only when a control inside needs it (none do today), and never
/// becomes the main window.
private final class FloatingNSPanel: NSPanel {
    /// Lets text fields work if a floating window ever has one.
    override var canBecomeKey: Bool {
        // Allowed; `becomesKeyOnlyIfNeeded` keeps it from taking focus on clicks.
        true
    }

    /// Never the main window: the user's app stays main.
    override var canBecomeMain: Bool {
        // Never.
        false
    }
}

extension ResourceLedger {
    /// Tracks a floating window; releasing closes it.
    /// - Parameter panel: The window.
    /// - Returns: The token that releases it.
    @discardableResult
    public func own(_ panel: FloatingPanel) -> Token {
        // Closing is the release.
        track(.window) {
            // Close it and stop its settings subscription.
            panel.close()
        }
    }
}
