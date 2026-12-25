// AppKit knows which window is under a point.
import AppKit
// CoreGraphics provides mouse events and the displays.
import CoreGraphics

/// How a click on the lock screen went.
public enum LockScreenClick: String, Equatable, Sendable {
    /// It was sent.
    case clicked = "clicked"
    /// No place was found where a click would reach nothing but the empty lock screen.
    case noFreePlace = "no free place on the lock screen"
    /// The user is holding a mouse button down.
    case buttonHeld = "a mouse button is held down"
    /// It wasn't wanted any more when the moment came.
    case notWanted = "not wanted any more"
    /// macOS doesn't let the app click.
    case notAllowed = "macOS doesn't allow it"
}

/// Clicks on an empty part of the lock screen, which is how its password field gets the keyboard back.
@MainActor
public protocol LockScreenClicking: Sendable {
    /// Clicks once, or not at all.
    /// - Parameter isWanted: Asked right before the click; "no" means there's none.
    /// - Returns: How it went.
    func click(ifStill isWanted: @MainActor () -> Bool) async -> LockScreenClick
}

/// Clicks the real lock screen with a synthetic mouse event.
///
/// Where a click goes is decided twice. The place is chosen away from everything macOS draws there: the
/// clock and the password field in the middle, the menus at the top, and the notifications, which come in
/// from the other side. Then the window server says which window a click there would reach, and unless
/// that's `loginwindow`'s own, there is none: banners, players, this app's widgets and other apps' windows
/// never get it.
public struct LockScreenPointer: LockScreenClicking {
    /// The places to try, as shares of the main display from its top left corner. They're left of the middle,
    /// and right of it for languages that are read from the right, where macOS swaps the sides.
    nonisolated static let spots = [CGPoint(x: 0.12, y: 0.8), CGPoint(x: 0.12, y: 0.6), CGPoint(x: 0.12, y: 0.45)]
    /// How long the button is held. A hand takes about this long, and the lock screen shows that it was pressed.
    static let hold: Duration = .milliseconds(80)
    /// Until the events have arrived and the pointer may go back.
    static let arrival: Duration = .milliseconds(20)

    /// Creates it.
    public init() {}

    /// Clicks once, or not at all.
    public func click(ifStill isWanted: @MainActor () -> Bool) async -> LockScreenClick {
        // Never asks.
        guard CGPreflightPostEventAccess() else { return .notAllowed }
        // A click in the middle of the user's own would end it.
        guard
            ![.left, .right, .center].contains(where: { CGEventSource.buttonState(.combinedSessionState, button: $0) })
        else { return .buttonHeld }
        // The lock screen's password field is on the main display, whichever one the pointer is on.
        let display = CGDisplayBounds(CGMainDisplayID())
        // Which side is empty depends on the user's language.
        let isMirrored =
            Locale.Language(identifier: Locale.preferredLanguages.first ?? "en").characterDirection == .rightToLeft
        // The first place where nothing but the lock screen is hit.
        let places = Self.places(on: display, isMirrored: isMirrored)
        // None, and then there's no click.
        guard let place = places.first(where: { Self.hitsLockScreen(at: $0, displayHeight: display.height) }) else {
            // Said.
            return .noFreePlace
        }
        // Buttons and keys that are held down don't get mixed in.
        let source = CGEventSource(stateID: .privateState)
        // Both events first, so a press never stays without its release.
        guard let press = Self.event(.leftMouseDown, at: place, source: source),
            let release = Self.event(.leftMouseUp, at: place, source: source)
        else { return .notAllowed }
        // Where the pointer is now.
        let pointer = CGEvent(source: nil)?.location
        // Looking took a moment.
        guard isWanted() else { return .notWanted }
        // Down.
        press.post(tap: .cghidEventTap)
        // As a hand would. If this is cut short, the button still goes up.
        try? await Task.sleep(for: Self.hold)
        // Up.
        release.post(tap: .cghidEventTap)
        // Both arrive.
        try? await Task.sleep(for: Self.arrival)
        // The pointer back where it was.
        if let pointer { CGWarpMouseCursorPosition(pointer) }
        // Sent. Whether it helped shows in the login session.
        return .clicked
    }

    /// The places to try on a display. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - display: The display's frame, measured from the main display's top left corner.
    ///   - isMirrored: Whether left and right are swapped.
    nonisolated static func places(on display: CGRect, isMirrored: Bool) -> [CGPoint] {
        // Each of them.
        spots.map { spot in
            // From the left or from the right.
            let share = isMirrored ? 1 - spot.x : spot.x
            // In points.
            return CGPoint(
                x: (display.minX + display.width * share).rounded(),
                y: (display.minY + display.height * spot.y).rounded())
        }
    }

    /// Whether a click at a place would reach the lock screen's own window and no other.
    ///
    /// AppKit asks the window server by the same rules that count for a real click: windows that let clicks
    /// through are skipped, and other apps' windows are seen too.
    /// - Parameters:
    ///   - place: The place, measured from the main display's top left corner.
    ///   - displayHeight: The main display's height; AppKit measures from the bottom.
    private static func hitsLockScreen(at place: CGPoint, displayHeight: CGFloat) -> Bool {
        // The window that would be hit.
        let number = NSWindow.windowNumber(
            at: CGPoint(x: place.x, y: displayHeight - place.y), belowWindowWithWindowNumber: 0)
        // None.
        guard let id = CGWindowID(exactly: number), id > 0 else { return false }
        // What the window server knows about it.
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]]
        // Whose it is.
        guard let owner = list?.first?[kCGWindowOwnerPID as String] as? pid_t else { return false }
        // The kernel says which program that is.
        return LoginSessionBridge.path(of: owner) == LoginSessionBridge.loginWindowPath
    }

    /// Makes one half of a plain click.
    /// - Parameters:
    ///   - type: Down or up.
    ///   - place: Where.
    ///   - source: Where events come from.
    private static func event(_ type: CGEventType, at place: CGPoint, source: CGEventSource?) -> CGEvent? {
        // The left button.
        let event = CGEvent(
            mouseEventSource: source, mouseType: type, mouseCursorPosition: place, mouseButton: .left)
        // No Control, which would make it a right click.
        event?.flags = []
        // A single click.
        event?.setIntegerValueField(.mouseEventClickState, value: 1)
        // Ready to be sent.
        return event
    }
}

/// Counts the clicks that would have been sent, for tests.
@MainActor
public final class MemoryLockScreenPointer: LockScreenClicking {
    /// How each click goes.
    public var answer = LockScreenClick.clicked
    /// Runs when a click is sent, so a test can bring the password field back.
    public var onClick: @MainActor () -> Void = {}
    /// How many were sent.
    public private(set) var clicks = 0

    /// Creates it.
    public init() {}

    /// Remembers a click.
    public func click(ifStill isWanted: @MainActor () -> Bool) async -> LockScreenClick {
        // As the real one asks.
        guard isWanted() else { return .notWanted }
        // It can't, for a reason of the test's.
        guard answer == .clicked else { return answer }
        // Counted.
        clicks += 1
        // The test may react.
        onClick()
        // Sent.
        return .clicked
    }
}
