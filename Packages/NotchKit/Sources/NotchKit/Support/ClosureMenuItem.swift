// AppKit provides NSMenuItem.
import AppKit

/// A menu item that runs a closure, so menus don't need target objects.
@MainActor
public final class ClosureMenuItem: NSMenuItem {
    /// What a click does.
    private let handler: @MainActor () -> Void

    /// Creates an item.
    /// - Parameters:
    ///   - title: Its title.
    ///   - isOn: Whether it has a checkmark.
    ///   - handler: What a click does.
    public init(title: String, isOn: Bool = false, handler: @escaping @MainActor () -> Void) {
        // Keep the handler.
        self.handler = handler
        // A plain item.
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        // It targets itself.
        target = self
        // The checkmark.
        state = isOn ? .on : .off
    }

    /// Not used: menus are built in code.
    /// - Parameter coder: Unused.
    public required init(coder: NSCoder) {
        // Never decoded; an inert item.
        handler = {}
        // Decode the rest.
        super.init(coder: coder)
    }

    /// Runs the handler.
    @objc private func run() {
        // Menu actions arrive on the main actor.
        handler()
    }
}
