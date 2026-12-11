// AppKit provides NSWindow's sharing types.
import AppKit
// SwiftUI provides AnyView.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Tests for floating windows (MUS-05, MUS-06): where they first appear, capture privacy, and
/// closing through the ledger.
@MainActor
@Suite("Floating panels")
struct FloatingPanelTests {
    /// Default places sit inside the screen's usable area.
    @Test func placement() {
        // A 1512 × 945 screen with a 37 pt menu bar.
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 945)
        // A player-sized window.
        let size = CGSize(width: 360, height: 84)
        // Bottom right, 24 pt in.
        #expect(FloatingPanel.origin(for: size, placement: .bottomTrailing, in: visible) == CGPoint(x: 1128, y: 24))
        // Bottom center, higher up.
        #expect(FloatingPanel.origin(for: size, placement: .bottomCenter, in: visible) == CGPoint(x: 576, y: 72))
    }

    /// Captures follow the setting unless the window always hides; the ledger closes it.
    @Test func privacyAndCleanup() throws {
        // A throwaway settings store.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // A window that follows the setting.
        let follower = FloatingPanel(
            id: "test.follower.\(UUID().uuidString)", size: CGSize(width: 100, height: 40),
            placement: .bottomTrailing, settings: settings, content: AnyView(Color.black))
        // A window that always hides.
        let hider = FloatingPanel(
            id: "test.hider.\(UUID().uuidString)", size: CGSize(width: 100, height: 40), placement: .bottomCenter,
            settings: settings, alwaysHiddenFromCaptures: true, content: AnyView(Color.black))
        // Captured by default.
        #expect(follower.window.sharingType == .readOnly)
        // Never captured.
        #expect(hider.window.sharingType == .none)
        // Hide the island from captures.
        settings[BehaviorSettings.capturePrivacy] = .hiddenFromCaptures
        // The follower follows.
        #expect(follower.window.sharingType == .none)
        // A ledger owning both.
        let ledger = ResourceLedger()
        // Owned.
        ledger.own(follower)
        // Both.
        ledger.own(hider)
        // On screen.
        follower.show()
        // Shown.
        #expect(follower.isVisible)
        // Two windows tracked.
        #expect(ledger.count(of: .window) == 2)
        // Release everything.
        ledger.releaseAll()
        // Off screen.
        #expect(!follower.isVisible)
        // Nothing tracked.
        #expect(ledger.count(of: .window) == 0)
        // Back to visible: the closed window no longer follows.
        settings[BehaviorSettings.capturePrivacy] = .visible
        // Still hidden from captures.
        #expect(follower.window.sharingType == .none)
    }
}
