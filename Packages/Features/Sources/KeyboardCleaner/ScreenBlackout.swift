// AppKit provides windows and screens.
import AppKit
// NotchKit provides Duration.timeInterval.
import NotchKit
// SwiftUI provides the blackout's content.
import SwiftUI

/// Shows and hides the black screens (tests pass a fake, so no window flashes during tests).
@MainActor
protocol BlackoutPresenting: AnyObject {
    /// Covers every screen in black, with a countdown and an Unlock button.
    /// - Parameters:
    ///   - lock: The lock, for the countdown.
    ///   - unlock: What the Unlock button does.
    func show(lock: KeyboardLock, unlock: @escaping @MainActor () -> Void)
    /// Removes the black screens.
    func hide()
}

/// Black windows above everything on every screen, for wiping the screen (TIME-13).
@MainActor
final class ScreenBlackout: BlackoutPresenting {
    /// One window per screen, while shown.
    private var windows: [NSWindow] = []

    /// Creates it with nothing shown.
    init() {}

    /// Covers every screen in black, with a countdown and an Unlock button.
    /// - Parameters:
    ///   - lock: The lock, for the countdown.
    ///   - unlock: What the Unlock button does.
    func show(lock: KeyboardLock, unlock: @escaping @MainActor () -> Void) {
        // Already shown: nothing to do.
        guard windows.isEmpty else { return }
        // One window per screen.
        windows = NSScreen.screens.map { screen in
            // A borderless window the size of the screen.
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            // Above everything, the menu bar and Dock included.
            window.level = .screenSaver
            // On every Space and over full-screen apps.
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            // Black.
            window.backgroundColor = .black
            // Opaque.
            window.isOpaque = true
            // Not kept after close (we keep our own reference).
            window.isReleasedWhenClosed = false
            // The countdown and button.
            window.contentView = NSHostingView(rootView: BlackoutView(lock: lock, unlock: unlock))
            // Exactly the screen.
            window.setFrame(screen.frame, display: false)
            // Show it.
            window.orderFrontRegardless()
            // Keep it.
            return window
        }
    }

    /// Removes the black screens.
    func hide() {
        // Close each.
        for window in windows { window.close() }
        // Forget them.
        windows = []
    }
}

/// What a black screen shows: a countdown, how to unlock, and an Unlock button.
struct BlackoutView: View {
    /// The lock, for the countdown.
    let lock: KeyboardLock
    /// What the button does.
    let unlock: @MainActor () -> Void

    /// Centered on black.
    var body: some View {
        // Stacked in the middle.
        VStack(spacing: 14) {
            // A quiet symbol.
            Image(systemName: "sparkles").font(.system(size: 34, weight: .light))
            // What's going on.
            Text("Keyboard and screen locked for cleaning", bundle: .module).font(.title3)
            // The countdown, once a second.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                // Whole seconds left, rounded up.
                Text("Unlocks in \(Self.seconds(lock.remaining())) s", bundle: .module)
                    // Even digits.
                    .monospacedDigit()
            }
            // Dimmer.
            .foregroundStyle(.secondary)
            // The way out by keyboard.
            Text("Press ⌃⌥⌘⎋ to unlock now", bundle: .module).font(.caption).foregroundStyle(.secondary)
            // The way out by mouse.
            Button(String(localized: "Unlock", bundle: .module), action: unlock)
                // A clear button.
                .buttonStyle(.bordered)
                // Normal size.
                .controlSize(.large)
        }
        // Grey on black, easy to wipe around.
        .foregroundStyle(Color(white: 0.55))
        // Fill the screen.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Black behind.
        .background(Color.black)
        // Dark controls.
        .environment(\.colorScheme, .dark)
    }

    /// Whole seconds in a duration, rounded up.
    /// - Parameter duration: The duration.
    static func seconds(_ duration: Duration) -> Int {
        // Round up, so the last second shows as 1, not 0.
        Int(duration.timeInterval.rounded(.up))
    }
}
