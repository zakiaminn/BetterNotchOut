// ApplicationServices provides Accessibility and input events.
import ApplicationServices
// Foundation provides UserDefaults.
import Foundation

/// One icon on the right side of the menu bar.
public struct MenuBarIcon: Equatable, Sendable, Identifiable {
    /// The app's process ID and the icon's place among that app's icons.
    public let id: String
    /// The app that shows it.
    public let processID: pid_t
    /// What the icon calls itself, or "".
    public let title: String
    /// Where it is, in global points with the origin at the top left of the main display.
    public let frame: CGRect

    /// Describes an icon.
    /// - Parameters:
    ///   - processID: The app that shows it.
    ///   - index: Its place among that app's icons.
    ///   - title: What it calls itself.
    ///   - frame: Where it is.
    public init(processID: pid_t, index: Int, title: String, frame: CGRect) {
        // Unique while the app runs.
        id = "\(processID):\(index)"
        // Kept.
        self.processID = processID
        // Kept.
        self.title = title
        // Kept.
        self.frame = frame
    }
}

/// Finds, clicks and moves menu bar icons.
public protocol MenuBarIconControlling: Sendable {
    /// The icons of some apps, from left to right.
    /// - Parameter processes: The apps.
    func icons(of processes: [pid_t]) async -> [MenuBarIcon]
    /// Clicks an icon.
    /// - Parameter icon: The icon.
    /// - Returns: Whether its app took it.
    func press(_ icon: MenuBarIcon) async -> Bool
    /// Moves an icon the way a person does, by dragging it with ⌘ held.
    /// - Parameters:
    ///   - icon: The icon.
    ///   - x: Where it should land, in global points.
    /// - Returns: Whether the drag was made.
    func move(_ icon: MenuBarIcon, to x: CGFloat) async -> Bool
}

/// Menu bar icons through Accessibility, on an actor of its own so a slow app can't hold up the
/// app's main thread.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.MenuBarIcons.disabled -bool YES`.
public actor MenuBarIconsBridge: MenuBarIconControlling {
    /// The shared instance.
    public static let shared = MenuBarIconsBridge()
    /// The bridge's kill switch (`SystemBridge.MenuBarIcons.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "MenuBarIcons")
    /// Where an app keeps its icons.
    private static let extrasAttribute = "AXExtrasMenuBar"

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The elements behind the icons of the last list.
    private var elements: [String: AXUIElement] = [:]

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Whether the bridge may act: switched on, and allowed by macOS.
    private var isReady: Bool {
        // Both.
        !Self.killSwitch.isEngaged(in: defaults) && AXIsProcessTrusted()
    }

    /// The icons of some apps, from left to right.
    /// - Parameter processes: The apps.
    public func icons(of processes: [pid_t]) -> [MenuBarIcon] {
        // Not allowed.
        guard isReady else { return [] }
        // The last list's elements are out of date.
        elements = [:]
        // The icons.
        var icons: [MenuBarIcon] = []
        // Each app.
        for process in processes {
            // As an element.
            let app = AXUIElementCreateApplication(process)
            // A stuck app only costs half a second.
            AXUIElementSetMessagingTimeout(app, AccessibilityBridge.messagingTimeout)
            // Its icons; most apps have none.
            guard let bar = value(Self.extrasAttribute, of: app), CFGetTypeID(bar) == AXUIElementGetTypeID() else {
                continue
            }
            // The icons in it.
            let children = value("AXChildren", of: unsafeDowncast(bar, to: AXUIElement.self)) as? [AXUIElement] ?? []
            // Each one.
            for (index, element) in children.enumerated() {
                // Where it is; icons without a size aren't shown.
                guard let frame = frame(of: element), frame.width > 0 else { continue }
                // Its name, wherever the app put it.
                let title = ["AXTitle", "AXDescription", "AXHelp"].lazy
                    .compactMap { self.value($0, of: element) as? String }.first { !$0.isEmpty }
                // Together.
                let icon = MenuBarIcon(processID: process, index: index, title: title ?? "", frame: frame)
                // For clicking it later.
                elements[icon.id] = element
                // Kept.
                icons.append(icon)
            }
        }
        // From left to right.
        return icons.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Clicks an icon.
    /// - Parameter icon: The icon.
    public func press(_ icon: MenuBarIcon) -> Bool {
        // From the last list.
        guard isReady, let element = elements[icon.id] else { return false }
        // Pressed. An open menu keeps some apps from answering in time, which is still a click.
        let status = AXUIElementPerformAction(element, "AXPress" as CFString)
        // Taken.
        return status == .success || status == .cannotComplete
    }

    /// Moves an icon by dragging it with ⌘ held.
    /// - Parameters:
    ///   - icon: The icon.
    ///   - x: Where it should land.
    public func move(_ icon: MenuBarIcon, to x: CGFloat) async -> Bool {
        // Only with an icon that's on screen.
        guard isReady, icon.frame.minX >= 0, let source = CGEventSource(stateID: .hidSystemState),
            let pointer = CGEvent(source: nil)?.location
        else { return false }
        // From its middle.
        let start = CGPoint(x: icon.frame.midX, y: icon.frame.midY)
        // Along the menu bar.
        let end = CGPoint(x: x, y: icon.frame.midY)
        // Press first.
        var steps: [(type: CGEventType, point: CGPoint)] = [(.leftMouseDown, start)]
        // Then a few steps across.
        for step in 1...6 {
            // How far along.
            let share = CGFloat(step) / 6
            // There.
            steps.append((.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * share, y: end.y)))
        }
        // Then let go.
        steps.append((.leftMouseUp, end))
        // One after another.
        for step in steps {
            // The event.
            let event = CGEvent(
                mouseEventSource: source, mouseType: step.type, mouseCursorPosition: step.point, mouseButton: .left)
            // ⌘ is what makes the menu bar let go of an icon.
            event?.flags = .maskCommand
            // Sent.
            event?.post(tap: .cghidEventTap)
            // The menu bar needs a moment for each.
            try? await Task.sleep(for: .milliseconds(15))
        }
        // The pointer back where it was.
        CGWarpMouseCursorPosition(pointer)
        // Done.
        return true
    }

    /// One of an element's attributes, or nil.
    /// - Parameters:
    ///   - name: The attribute.
    ///   - element: The element.
    private func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        // The answer.
        var value: CFTypeRef?
        // Asked.
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    /// Where an element is, or nil.
    /// - Parameter element: The element.
    private func frame(of element: AXUIElement) -> CGRect? {
        // Its corner and size, wrapped.
        guard let position = value("AXPosition", of: element), let size = value("AXSize", of: element),
            CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        // Unwrapped.
        var frame = CGRect.zero
        // Both.
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &frame.origin),
            AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &frame.size)
        else { return nil }
        // Found.
        return frame
    }
}

/// Menu bar icons held in memory, for tests.
public actor MemoryMenuBarIcons: MenuBarIconControlling {
    /// The icons.
    public private(set) var current: [MenuBarIcon]
    /// The icons that were clicked, in order.
    public private(set) var pressed: [String] = []
    /// The icons that were moved, in order, and where to.
    public private(set) var moves: [String: CGFloat] = [:]

    /// Creates icons.
    /// - Parameter icons: The icons.
    public init(_ icons: [MenuBarIcon]) {
        // Kept.
        current = icons
    }

    /// The icons of some apps, from left to right.
    /// - Parameter processes: The apps.
    public func icons(of processes: [pid_t]) -> [MenuBarIcon] {
        // Only theirs.
        current.filter { processes.contains($0.processID) }.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Remembers a click.
    /// - Parameter icon: The icon.
    public func press(_ icon: MenuBarIcon) -> Bool {
        // Remembered.
        pressed.append(icon.id)
        // Taken.
        return true
    }

    /// Remembers a move.
    /// - Parameters:
    ///   - icon: The icon.
    ///   - x: Where to.
    public func move(_ icon: MenuBarIcon, to x: CGFloat) -> Bool {
        // Remembered.
        moves[icon.id] = x
        // Made.
        return true
    }
}
