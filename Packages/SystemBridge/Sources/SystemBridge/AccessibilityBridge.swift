// ApplicationServices provides the Accessibility (AX) C API.
import ApplicationServices

/// The one place the app talks to the Accessibility API.
///
/// PRD rule: Accessibility calls never run synchronously on the main thread, because one slow
/// app can block an AX call for seconds. Being an actor puts every call on a background executor,
/// and `messagingTimeout` caps how long any element call may wait.
public actor AccessibilityBridge {
    /// The shared instance used by the permissions center and, later, AX-based features.
    public static let shared = AccessibilityBridge()

    /// The longest any AX element call may block, in seconds.
    public static let messagingTimeout: Float = 0.5

    /// The options-dictionary key that asks macOS to show its "allow Accessibility" prompt.
    ///
    /// Spelled out instead of using `kAXTrustedCheckOptionPrompt`, a global C variable that
    /// Swift 6 strict concurrency treats as unsafe shared state.
    private static let promptOptionKey = "AXTrustedCheckOptionPrompt"

    /// Creates the bridge and applies the global AX messaging timeout.
    public init() {
        // The system-wide element's timeout becomes the default for every element we create.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.messagingTimeout)
    }

    /// Returns true when the user has allowed this app under Privacy & Security → Accessibility.
    public func isProcessTrusted() -> Bool {
        // A quick check against the TCC database; no prompt is shown.
        AXIsProcessTrusted()
    }

    /// Shows macOS's own Accessibility prompt if the app isn't trusted yet.
    /// - Returns: Whether the app is trusted right now (the prompt itself doesn't change it).
    public func requestTrust() -> Bool {
        // Build the options dictionary that turns the prompt on.
        let options = [Self.promptOptionKey: true] as CFDictionary
        // Ask macOS; it shows the prompt only when the app isn't trusted.
        return AXIsProcessTrustedWithOptions(options)
    }

    /// The frames of an app's menu bar titles (Apple menu, app menu, File, Edit…), in global
    /// coordinates with the origin at the top-left of the main display (BEH-02).
    ///
    /// Each element call is capped by `messagingTimeout`, so a hung app costs at most a few
    /// seconds of this actor's time and never the main thread's.
    /// - Parameter pid: The app's process ID.
    /// - Returns: One frame per title, or an empty list when the app can't be asked.
    public func menuBarItemFrames(pid: pid_t) -> [CGRect] {
        // Without Accessibility access every call would fail.
        guard AXIsProcessTrusted() else { return [] }
        // The app's root element.
        let app = AXUIElementCreateApplication(pid)
        // Cap how long this app may keep us waiting.
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)
        // Its menu bar.
        guard let menuBar = element(app, Self.menuBarAttribute) else { return [] }
        // The menu bar's titles.
        var children: CFTypeRef?
        // Ask for them.
        guard AXUIElementCopyAttributeValue(menuBar, Self.childrenAttribute as CFString, &children) == .success,
            let items = children as? [AXUIElement]
        else { return [] }
        // Each title's position and size.
        return items.compactMap { item in
            // Its top-left corner.
            guard let origin = point(item, Self.positionAttribute), let size = size(item, Self.sizeAttribute) else {
                // Skip titles that don't answer.
                return nil
            }
            // Its frame.
            return CGRect(origin: origin, size: size)
        }
    }

    /// The menu-bar attribute name (`kAXMenuBarAttribute`), spelled out to avoid a global C variable.
    private static let menuBarAttribute = "AXMenuBar"
    /// The children attribute name (`kAXChildrenAttribute`).
    private static let childrenAttribute = "AXChildren"
    /// The position attribute name (`kAXPositionAttribute`).
    private static let positionAttribute = "AXPosition"
    /// The size attribute name (`kAXSizeAttribute`).
    private static let sizeAttribute = "AXSize"

    /// Reads an attribute that holds another element.
    /// - Parameters:
    ///   - parent: The element to ask.
    ///   - attribute: The attribute's name.
    private func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        // The raw value.
        var value: CFTypeRef?
        // Ask for it.
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success, let value,
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        // The type ID check above makes this cast safe.
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    /// Reads a point attribute.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    private func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        // The wrapped value.
        guard let value = axValue(element, attribute, type: .cgPoint) else { return nil }
        // Unwrap it.
        var point = CGPoint.zero
        // Copy the point out.
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    /// Reads a size attribute.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    private func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        // The wrapped value.
        guard let value = axValue(element, attribute, type: .cgSize) else { return nil }
        // Unwrap it.
        var size = CGSize.zero
        // Copy the size out.
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    /// Reads an attribute holding an `AXValue` of a given kind.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    ///   - type: The kind of value expected.
    private func axValue(_ element: AXUIElement, _ attribute: String, type: AXValueType) -> AXValue? {
        // The raw value.
        var raw: CFTypeRef?
        // Ask for it, and check it's an AXValue.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success, let raw,
            CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        // The type ID check above makes this cast safe.
        let value = unsafeDowncast(raw, to: AXValue.self)
        // Only the expected kind.
        return AXValueGetType(value) == type ? value : nil
    }
}
