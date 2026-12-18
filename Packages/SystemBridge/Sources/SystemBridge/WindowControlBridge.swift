import ApplicationServices
import CoreGraphics
import Foundation
import os

/// Another app's window, as the window features see it.
public struct ControlledWindow: Sendable, Equatable, Identifiable {
    /// The bridge's number for it, valid until the bridge forgets it.
    public let id: Int
    /// The app that owns it.
    public let processID: pid_t
    /// Its title; may be empty.
    public var title: String
    /// Where it is, in global points with the origin at the top left of the main display.
    public var frame: CGRect
    /// Whether its size can be changed.
    public var isResizable: Bool
    /// Whether it's in the Dock.
    public var isMinimized: Bool
    /// Whether it fills its own full-screen Space (those are left alone).
    public var isFullScreen: Bool
    /// The window server's number, when it's on screen and could be matched.
    public var windowNumber: CGWindowID?

    /// Creates a description.
    /// - Parameters:
    ///   - id: The bridge's number.
    ///   - processID: The owner.
    ///   - title: The title.
    ///   - frame: The frame in global top-left points.
    ///   - isResizable: Whether its size can change.
    ///   - isMinimized: Whether it's in the Dock.
    ///   - isFullScreen: Whether it's in a full-screen Space.
    ///   - windowNumber: The window server's number, if known.
    public init(
        id: Int, processID: pid_t, title: String = "", frame: CGRect, isResizable: Bool = true,
        isMinimized: Bool = false, isFullScreen: Bool = false, windowNumber: CGWindowID? = nil
    ) {
        // The number.
        self.id = id
        // The owner.
        self.processID = processID
        // The title.
        self.title = title
        // The frame.
        self.frame = frame
        // Resizable or not.
        self.isResizable = isResizable
        // In the Dock or not.
        self.isMinimized = isMinimized
        // Full screen or not.
        self.isFullScreen = isFullScreen
        // The window server's number.
        self.windowNumber = windowNumber
    }
}

/// Finds, moves, resizes and raises other apps' windows. Everything needs Accessibility.
public protocol WindowControlling: Sendable {
    /// The focused window of an app, or its main one.
    /// - Parameter processID: The app.
    func focusedWindow(of processID: pid_t) async -> ControlledWindow?
    /// The frontmost window under a point, other than ours.
    /// - Parameter point: The point in global top-left points.
    func window(at point: CGPoint) async -> ControlledWindow?
    /// The windows of some apps on this desktop: front to back, then those in the Dock.
    /// - Parameter processIDs: The apps.
    func windows(of processIDs: [pid_t]) async -> [ControlledWindow]
    /// Where a window is now.
    /// - Parameter id: The window.
    func frame(of id: Int) async -> CGRect?
    /// Moves and resizes a window; apps may refuse sizes below their minimum.
    /// - Parameters:
    ///   - frame: The frame wanted.
    ///   - id: The window.
    /// - Returns: The frame it ended up with.
    @discardableResult func setFrame(_ frame: CGRect, of id: Int) async -> CGRect?
    /// Moves a window without resizing it.
    /// - Parameters:
    ///   - origin: Its new top-left corner.
    ///   - id: The window.
    func move(_ id: Int, to origin: CGPoint) async
    /// Brings a window to the front (out of the Dock if needed) and activates its app.
    /// - Parameter id: The window.
    @discardableResult func focus(_ id: Int) async -> Bool
    /// Whether a window has a close button. Games and players that fill the screen without using
    /// macOS's full screen don't.
    /// - Parameter id: The window.
    func hasCloseButton(_ id: Int) async -> Bool
}

/// Other apps' windows through the Accessibility API.
///
/// An actor, so no call ever runs on the main thread, and each app gets half a second to answer:
/// one hung app can't freeze the island. Elements stay inside; callers hold numbers.
public actor WindowControlBridge: WindowControlling {
    /// The shared instance.
    public static let shared = WindowControlBridge()

    /// How far an Accessibility frame and a window-server frame may differ and still match.
    static let frameTolerance: CGFloat = 2
    /// How many windows are remembered before the oldest are forgotten.
    static let memoryLimit = 256

    /// Known windows by number.
    private var elements: [Int: AXUIElement] = [:]
    /// Each window's owner.
    private var owners: [Int: pid_t] = [:]
    /// The next number.
    private var nextID = 1

    /// Creates the bridge.
    public init() {}

    /// The focused window of an app, or its main one.
    /// - Parameter processID: The app.
    public func focusedWindow(of processID: pid_t) -> ControlledWindow? {
        // Not allowed.
        guard AXIsProcessTrusted() else { return nil }
        // The app.
        let app = application(processID)
        // Its focused window, or the main one.
        guard let window = element(app, "AXFocusedWindow") ?? element(app, "AXMainWindow") else { return nil }
        // Described.
        return describe(window, processID: processID)
    }

    /// The frontmost window under a point: the window server says whose it is, and that app is
    /// asked for the window with the same frame.
    /// - Parameter point: The point in global top-left points.
    public func window(at point: CGPoint) -> ControlledWindow? {
        // Not allowed.
        guard AXIsProcessTrusted() else { return nil }
        // The frontmost normal window containing the point.
        guard let hit = Self.onScreenWindows().first(where: { $0.frame.contains(point) }) else { return nil }
        // The app's windows.
        let candidates = axWindows(of: hit.processID)
        // The one in the same place.
        guard let match = candidates.first(where: { Self.matches(frame($0) ?? .null, hit.frame) }) else { return nil }
        // Described, with its number.
        var window = describe(match, processID: hit.processID)
        // Known.
        window?.windowNumber = hit.number
        // Found.
        return window
    }

    /// The windows of some apps on this desktop: front to back, then those in the Dock.
    /// - Parameter processIDs: The apps.
    public func windows(of processIDs: [pid_t]) -> [ControlledWindow] {
        // Not allowed.
        guard AXIsProcessTrusted() else { return [] }
        // What's on screen, front to back.
        var onScreen = Self.onScreenWindows()
        // Windows with their place in the stack.
        var found: [(order: Int, window: ControlledWindow)] = []
        // App by app.
        for processID in processIDs {
            // Its windows.
            for element in axWindows(of: processID) {
                // Standard windows and dialogs only; palettes and popovers aren't worth switching to.
                guard Self.switchableSubroles.contains(string(element, "AXSubrole") ?? "AXStandardWindow"),
                    var window = describe(element, processID: processID)
                else { continue }
                // The matching window on screen, used once so stacked windows don't share a number.
                if let index = onScreen.firstIndex(where: {
                    $0.processID == processID && Self.matches($0.frame, window.frame)
                }) {
                    // Its number.
                    window.windowNumber = onScreen[index].number
                    // In stack order.
                    found.append((onScreen[index].order, window))
                    // Taken.
                    onScreen.remove(at: index)
                } else if window.isMinimized {
                    // Last.
                    found.append((.max, window))
                }
            }
        }
        // Front to back; the Dock's keep their order.
        return found.enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element.window)
    }

    /// Where a window is now.
    /// - Parameter id: The window.
    public func frame(of id: Int) -> CGRect? {
        // Asked again.
        elements[id].flatMap { frame($0) }
    }

    /// Moves and resizes a window.
    /// - Parameters:
    ///   - frame: The frame wanted.
    ///   - id: The window.
    /// - Returns: The frame it ended up with.
    @discardableResult
    public func setFrame(_ frame: CGRect, of id: Int) -> CGRect? {
        // Forgotten.
        guard let window = elements[id], let owner = owners[id] else { return nil }
        // Some apps animate every change while "enhanced" accessibility is on, which loses resizes.
        let app = application(owner)
        // Whether it's on.
        let enhanced = bool(app, "AXEnhancedUserInterface") == true
        // Off for a moment.
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        // Size first: a window that is too big for the new place would be pushed back.
        set(window, size: frame.size)
        // Then the place.
        set(window, origin: frame.origin)
        // And the size again, since another display may allow more.
        set(window, size: frame.size)
        // Back on.
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        // What the app made of it.
        return self.frame(window)
    }

    /// Moves a window without resizing it.
    /// - Parameters:
    ///   - id: The window.
    ///   - origin: Its new top-left corner.
    public func move(_ id: Int, to origin: CGPoint) {
        // One call.
        if let window = elements[id] { set(window, origin: origin) }
    }

    /// Brings a window to the front and activates its app.
    /// - Parameter id: The window.
    @discardableResult
    public func focus(_ id: Int) -> Bool {
        // Forgotten.
        guard let window = elements[id], let owner = owners[id] else { return false }
        // Out of the Dock.
        if bool(window, "AXMinimized") == true {
            // Back on the desktop.
            AXUIElementSetAttributeValue(window, "AXMinimized" as CFString, kCFBooleanFalse)
        }
        // The app's main window.
        AXUIElementSetAttributeValue(window, "AXMain" as CFString, kCFBooleanTrue)
        // Above its others.
        let raised = AXUIElementPerformAction(window, "AXRaise" as CFString) == .success
        // The app in front; unlike activating it, this doesn't depend on which app is active.
        let fronted = AXUIElementSetAttributeValue(application(owner), "AXFrontmost" as CFString, kCFBooleanTrue)
        // Either helped.
        return raised || fronted == .success
    }

    /// Whether a window has a close button.
    /// - Parameter id: The window.
    public func hasCloseButton(_ id: Int) -> Bool {
        // Asked again.
        elements[id].flatMap { element($0, "AXCloseButton") } != nil
    }

    // MARK: Reading

    /// The window subroles worth switching to.
    private static let switchableSubroles: Set<String> = ["AXStandardWindow", "AXDialog"]

    /// An app's root element, with a short timeout.
    /// - Parameter processID: The app.
    private func application(_ processID: pid_t) -> AXUIElement {
        // The element.
        let app = AXUIElementCreateApplication(processID)
        // One slow app can't hold the others up.
        AXUIElementSetMessagingTimeout(app, AccessibilityBridge.messagingTimeout)
        // Ready.
        return app
    }

    /// An app's windows on this desktop and in the Dock.
    /// - Parameter processID: The app.
    private func axWindows(of processID: pid_t) -> [AXUIElement] {
        // The raw value.
        var value: CFTypeRef?
        // Ask for it.
        guard AXUIElementCopyAttributeValue(application(processID), "AXWindows" as CFString, &value) == .success else {
            // No answer.
            return []
        }
        // As elements.
        return value as? [AXUIElement] ?? []
    }

    /// Describes a window and remembers it.
    /// - Parameters:
    ///   - window: The window.
    ///   - processID: Its owner.
    private func describe(_ window: AXUIElement, processID: pid_t) -> ControlledWindow? {
        // Without a frame it isn't a window we can use.
        guard let frame = frame(window) else { return nil }
        // Whether its size can be set.
        var settable = DarwinBoolean(false)
        // Asked.
        AXUIElementIsAttributeSettable(window, "AXSize" as CFString, &settable)
        // Put together.
        return ControlledWindow(
            id: remember(window, processID: processID), processID: processID, title: string(window, "AXTitle") ?? "",
            frame: frame, isResizable: settable.boolValue, isMinimized: bool(window, "AXMinimized") == true,
            isFullScreen: bool(window, "AXFullScreen") == true)
    }

    /// The number for a window, the same one each time.
    /// - Parameters:
    ///   - window: The window.
    ///   - processID: Its owner.
    private func remember(_ window: AXUIElement, processID: pid_t) -> Int {
        // Known already.
        if let known = elements.first(where: { CFEqual($0.value, window) })?.key { return known }
        // Make room by forgetting the oldest.
        if elements.count >= Self.memoryLimit, let oldest = elements.keys.min() {
            // The element.
            elements[oldest] = nil
            // Its owner.
            owners[oldest] = nil
        }
        // A new number.
        let id = nextID
        // The next one.
        nextID += 1
        // Kept.
        elements[id] = window
        // With its owner.
        owners[id] = processID
        // Its number.
        return id
    }

    /// Where a window is, or nil if it doesn't say.
    /// - Parameter window: The window.
    private func frame(_ window: AXUIElement) -> CGRect? {
        // Both values.
        guard let position = axValue(window, "AXPosition"), let size = axValue(window, "AXSize") else { return nil }
        // Unwrapped.
        var frame = CGRect.zero
        // Both must be what they say.
        guard AXValueGetValue(position, .cgPoint, &frame.origin), AXValueGetValue(size, .cgSize, &frame.size) else {
            // Something else.
            return nil
        }
        // The frame.
        return frame
    }

    /// Sets a window's place.
    /// - Parameters:
    ///   - window: The window.
    ///   - origin: Its top-left corner.
    private func set(_ window: AXUIElement, origin: CGPoint) {
        // A copy to point at.
        var point = origin
        // Wrapped and sent.
        if let value = AXValueCreate(.cgPoint, &point) {
            // The app may refuse.
            AXUIElementSetAttributeValue(window, "AXPosition" as CFString, value)
        }
    }

    /// Sets a window's size.
    /// - Parameters:
    ///   - window: The window.
    ///   - size: Its size.
    private func set(_ window: AXUIElement, size: CGSize) {
        // A copy to point at.
        var size = size
        // Wrapped and sent.
        if let value = AXValueCreate(.cgSize, &size) {
            // The app may refuse.
            AXUIElementSetAttributeValue(window, "AXSize" as CFString, value)
        }
    }

    /// Reads an attribute that holds another element.
    /// - Parameters:
    ///   - parent: The element to ask.
    ///   - attribute: The attribute's name.
    private func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        // The raw value.
        var value: CFTypeRef?
        // Asked, and checked to be an element.
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success, let value,
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        // Safe after the check.
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    /// Reads an attribute that holds a point or a size.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    private func axValue(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        // The raw value.
        var value: CFTypeRef?
        // Asked, and checked to be a wrapped value.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value,
            CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        // Safe after the check.
        return unsafeDowncast(value, to: AXValue.self)
    }

    /// Reads a text attribute.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        // The raw value.
        var value: CFTypeRef?
        // Asked.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        // As text.
        return value as? String
    }

    /// Reads a yes-or-no attribute.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    private func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        // The raw value.
        var value: CFTypeRef?
        // Asked.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        // As a boolean.
        return value as? Bool
    }

    // MARK: The window server

    /// A normal window on screen, as the window server lists it.
    struct ScreenWindow: Equatable {
        /// Its number.
        let number: CGWindowID
        /// Its owner.
        let processID: pid_t
        /// Its frame in global top-left points.
        let frame: CGRect
        /// Its place in the stack, front first.
        let order: Int
    }

    /// Normal windows on screen, front to back, without ours.
    static func onScreenWindows() -> [ScreenWindow] {
        // The list, without the desktop.
        let list =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        // Parsed.
        return parse(list, ownProcess: getpid())
    }

    /// Reads the window server's list. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - list: The list.
    ///   - ownProcess: Our process, whose windows don't count.
    static func parse(_ list: [[String: Any]], ownProcess: pid_t) -> [ScreenWindow] {
        // Each entry with its place.
        list.enumerated().compactMap { order, info in
            // Normal windows of other apps.
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                let processID = info[kCGWindowOwnerPID as String] as? pid_t, processID != ownProcess,
                let number = info[kCGWindowNumber as String] as? CGWindowID,
                let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                // Not an invisible helper window.
                ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0, frame.width >= 40, frame.height >= 40
            else { return nil }
            // Kept.
            return ScreenWindow(number: number, processID: processID, frame: frame, order: order)
        }
    }

    /// Whether two frames are the same window's.
    /// - Parameters:
    ///   - first: One frame.
    ///   - second: The other.
    static func matches(_ first: CGRect, _ second: CGRect) -> Bool {
        // Each edge close enough; a null frame matches nothing.
        !first.isNull && !second.isNull && abs(first.minX - second.minX) <= frameTolerance
            && abs(first.minY - second.minY) <= frameTolerance && abs(first.width - second.width) <= frameTolerance
            && abs(first.height - second.height) <= frameTolerance
    }
}

/// Windows that exist only in a test.
public final class MemoryWindowController: WindowControlling {
    /// What the double holds.
    private struct State {
        /// The windows, front to back.
        var windows: [ControlledWindow]
        /// The smallest size each window accepts.
        var minimums: [Int: CGSize] = [:]
        /// Windows brought to the front, oldest first.
        var focused: [Int] = []
        /// How many moves and resizes were asked for.
        var changes = 0
        /// Windows without a title bar.
        var borderless: Set<Int> = []
    }

    /// The state, guarded by a lock.
    private let state: OSAllocatedUnfairLock<State>

    /// Creates the double.
    /// - Parameters:
    ///   - windows: The windows, front to back.
    ///   - minimums: The smallest size some windows accept.
    ///   - borderless: The windows without a title bar.
    public init(windows: [ControlledWindow] = [], minimums: [Int: CGSize] = [:], borderless: Set<Int> = []) {
        // Kept.
        state = OSAllocatedUnfairLock(
            initialState: State(windows: windows, minimums: minimums, borderless: borderless))
    }

    /// Whether a window has a close button.
    /// - Parameter id: The window.
    public func hasCloseButton(_ id: Int) async -> Bool {
        // Unless the test says otherwise.
        state.withLock { !$0.borderless.contains(id) }
    }

    /// The windows as they are now, front to back.
    public var windows: [ControlledWindow] {
        // Read or replaced safely.
        get { state.withLock { $0.windows } }
        // Replaced.
        set { state.withLock { $0.windows = newValue } }
    }

    /// Windows brought to the front, oldest first.
    public var focused: [Int] {
        // Read safely.
        state.withLock { $0.focused }
    }

    /// How many moves and resizes were asked for.
    public var changes: Int {
        // Read safely.
        state.withLock { $0.changes }
    }

    /// The app's frontmost window.
    /// - Parameter processID: The app.
    public func focusedWindow(of processID: pid_t) async -> ControlledWindow? {
        // The first one.
        windows.first { $0.processID == processID && !$0.isMinimized }
    }

    /// The frontmost window containing a point.
    /// - Parameter point: The point.
    public func window(at point: CGPoint) async -> ControlledWindow? {
        // The first one.
        windows.first { !$0.isMinimized && $0.frame.contains(point) }
    }

    /// The apps' windows, those in the Dock last.
    /// - Parameter processIDs: The apps.
    public func windows(of processIDs: [pid_t]) async -> [ControlledWindow] {
        // Theirs.
        let theirs = windows.filter { processIDs.contains($0.processID) }
        // The Dock's last.
        return theirs.filter { !$0.isMinimized } + theirs.filter(\.isMinimized)
    }

    /// Where a window is.
    /// - Parameter id: The window.
    public func frame(of id: Int) async -> CGRect? {
        // Looked up.
        windows.first { $0.id == id }?.frame
    }

    /// Moves and resizes a window, never below its minimum.
    /// - Parameters:
    ///   - frame: The frame wanted.
    ///   - id: The window.
    @discardableResult
    public func setFrame(_ frame: CGRect, of id: Int) async -> CGRect? {
        // Changed under the lock.
        state.withLock { state in
            // Unknown.
            guard let index = state.windows.firstIndex(where: { $0.id == id }) else { return nil }
            // Its minimum.
            let minimum = state.minimums[id] ?? .zero
            // The size it accepts.
            let size = CGSize(width: max(frame.width, minimum.width), height: max(frame.height, minimum.height))
            // Placed; a fixed-size window keeps its size.
            state.windows[index].frame = CGRect(
                origin: frame.origin, size: state.windows[index].isResizable ? size : state.windows[index].frame.size)
            // Counted.
            state.changes += 1
            // Where it ended up.
            return state.windows[index].frame
        }
    }

    /// Moves a window.
    /// - Parameters:
    ///   - id: The window.
    ///   - origin: Its new corner.
    public func move(_ id: Int, to origin: CGPoint) async {
        // Changed under the lock.
        state.withLock { state in
            // Unknown.
            guard let index = state.windows.firstIndex(where: { $0.id == id }) else { return }
            // Moved.
            state.windows[index].frame.origin = origin
            // Counted.
            state.changes += 1
        }
    }

    /// Brings a window to the front.
    /// - Parameter id: The window.
    @discardableResult
    public func focus(_ id: Int) async -> Bool {
        // Changed under the lock.
        state.withLock { state in
            // Unknown.
            guard let index = state.windows.firstIndex(where: { $0.id == id }) else { return false }
            // Out of the Dock.
            state.windows[index].isMinimized = false
            // To the front.
            state.windows.insert(state.windows.remove(at: index), at: 0)
            // Noted.
            state.focused.append(id)
            // Done.
            return true
        }
    }
}
