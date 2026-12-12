// ApplicationServices provides the Accessibility API.
import ApplicationServices
// CoreGraphics provides frames.
import CoreGraphics

/// Text selected in another app.
public struct SelectedText: Equatable, Sendable {
    /// The text.
    public let text: String
    /// Where it is, in global points with the origin at the top left of the main display; nil when
    /// the app doesn't say.
    public let frame: CGRect?

    /// Describes a selection.
    /// - Parameters:
    ///   - text: The text.
    ///   - frame: Where it is, if known.
    public init(text: String, frame: CGRect?) {
        // Kept.
        self.text = text
        // Kept.
        self.frame = frame
    }
}

/// Reads what's selected in another app. Needs Accessibility.
public protocol SelectionReading: Sendable {
    /// The selected text of an app, or nil when nothing is, or when it's in a password field.
    /// - Parameter processID: The app.
    func selection(of processID: pid_t) async -> SelectedText?
}

/// Reads the selection through the Accessibility API, without touching the clipboard.
///
/// An actor, so no call ever runs on the main thread, and each app gets half a second to answer.
public actor SelectionBridge: SelectionReading {
    /// The shared instance.
    public static let shared = SelectionBridge()

    /// Creates the bridge.
    public init() {}

    /// The selected text of an app, or nil when nothing is, or when it's in a password field.
    /// - Parameter processID: The app.
    public func selection(of processID: pid_t) -> SelectedText? {
        // Every call below would fail.
        guard AXIsProcessTrusted() else { return nil }
        // The app.
        let app = AXUIElementCreateApplication(processID)
        // A hung app costs half a second at most.
        AXUIElementSetMessagingTimeout(app, AccessibilityBridge.messagingTimeout)
        // What has the keyboard.
        guard let value = copy(app, "AXFocusedUIElement"), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        // Checked just above.
        let element = unsafeDowncast(value, to: AXUIElement.self)
        // Never out of a password field.
        guard copy(element, "AXSubrole") as? String != "AXSecureTextField" else { return nil }
        // Most apps say it directly; web pages describe it with markers.
        return plainSelection(in: element) ?? markedSelection(in: element)
    }

    /// The selection of an ordinary text view.
    /// - Parameter element: The focused element.
    private func plainSelection(in element: AXUIElement) -> SelectedText? {
        // Something selected.
        guard let text = copy(element, "AXSelectedText") as? String, !text.isEmpty else { return nil }
        // Where, if the app says.
        let range = copy(element, "AXSelectedTextRange")
        // The range's frame.
        return SelectedText(text: text, frame: range.flatMap { frame(of: $0, in: element, "AXBoundsForRange") })
    }

    /// The selection of a web page, which counts in markers rather than characters.
    /// - Parameter element: The focused element.
    private func markedSelection(in element: AXUIElement) -> SelectedText? {
        // The selection's markers, and their text.
        guard let range = copy(element, "AXSelectedTextMarkerRange"),
            let text = copy(element, "AXStringForTextMarkerRange", for: range) as? String, !text.isEmpty
        else { return nil }
        // With their frame.
        return SelectedText(text: text, frame: frame(of: range, in: element, "AXBoundsForTextMarkerRange"))
    }

    /// Where a range of text is.
    /// - Parameters:
    ///   - range: The range, as the app described it.
    ///   - element: The text's element.
    ///   - attribute: The attribute that answers.
    private func frame(of range: CFTypeRef, in element: AXUIElement, _ attribute: String) -> CGRect? {
        // The app's answer.
        guard let value = copy(element, attribute, for: range), CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        // Unwrapped.
        var frame = CGRect.zero
        // Some apps answer with an empty frame, which says nothing.
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &frame), frame.height > 0 else {
            return nil
        }
        // In global top-left points.
        return frame
    }

    /// Reads an attribute.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    private func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        // Filled in by the call.
        var value: CFTypeRef?
        // Ask.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        // The answer.
        return value
    }

    /// Reads an attribute that depends on something, such as a range.
    /// - Parameters:
    ///   - element: The element to ask.
    ///   - attribute: The attribute's name.
    ///   - parameter: What it depends on.
    private func copy(_ element: AXUIElement, _ attribute: String, for parameter: CFTypeRef) -> CFTypeRef? {
        // Filled in by the call.
        var value: CFTypeRef?
        // Ask.
        guard
            AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &value) == .success
        else { return nil }
        // The answer.
        return value
    }
}

/// A selection from memory, for tests.
public actor MemorySelection: SelectionReading {
    /// What's selected.
    private var current: SelectedText?
    /// The apps asked, in order.
    public private(set) var asked: [pid_t] = []

    /// Creates a selection.
    /// - Parameter selection: What's selected.
    public init(_ selection: SelectedText? = nil) {
        // Kept.
        current = selection
    }

    /// Selects something else.
    /// - Parameter selection: What's selected.
    public func select(_ selection: SelectedText?) {
        // Replaced.
        current = selection
    }

    /// What's selected, whichever app is asked.
    /// - Parameter processID: The app.
    public func selection(of processID: pid_t) -> SelectedText? {
        // Recorded.
        asked.append(processID)
        // As set.
        return current
    }
}
