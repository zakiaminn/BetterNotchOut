// AppKit provides NSMenu, NSStatusItem and NSEvent.
import AppKit
// Foundation provides DateFormatter.
import Foundation

/// Builds the Keep Awake menu: durations, "until" times and Turn Off (TIME-07, "hold to set a
/// timer"). Used by the header button's hold menu and the menu bar item.
@MainActor
enum KeepAwakeMenu {
    /// The menu for a controller's current state.
    /// - Parameters:
    ///   - controller: What the items act on.
    ///   - now: The wall clock's now.
    static func make(for controller: KeepAwakeController, now: Date = Date()) -> NSMenu {
        // A fresh menu.
        let menu = NSMenu()
        // Formats lengths like "30 min" and "2 hr".
        let lengthFormatter = DateComponentsFormatter()
        // Short unit names.
        lengthFormatter.unitsStyle = .short
        // Hours and minutes only.
        lengthFormatter.allowedUnits = [.hour, .minute]
        // Formats times like "5:00 PM".
        let timeFormatter = DateFormatter()
        // Time only.
        timeFormatter.dateStyle = .none
        // Short time.
        timeFormatter.timeStyle = .short
        // A heading saying the state.
        let heading = NSMenuItem(
            title: headingTitle(for: controller, formatter: timeFormatter), action: nil, keyEquivalent: "")
        // Not clickable.
        heading.isEnabled = false
        // First line.
        menu.addItem(heading)
        // Then a separator.
        menu.addItem(.separator())
        // One item per length.
        for minutes in AwakeSpan.menuMinutes {
            // "For 30 min".
            let title = String(
                localized: "For \(lengthFormatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes)")",
                bundle: .module)
            // Turns it on for that long.
            menu.addItem(ClosureMenuItem(title: title) { controller.turnOn(.duration(.seconds(minutes * 60))) })
        }
        // Until turned off.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Until Turned Off", bundle: .module)) {
                // No end.
                controller.turnOn(.indefinitely)
            })
        // A submenu of times.
        let untilItem = NSMenuItem(title: String(localized: "Until", bundle: .module), action: nil, keyEquivalent: "")
        // Its menu.
        let untilMenu = NSMenu()
        // The next eight whole hours.
        for date in AwakeSpan.nextWholeHours(after: now, count: 8) {
            // "5:00 PM".
            untilMenu.addItem(
                ClosureMenuItem(title: timeFormatter.string(from: date)) { controller.turnOn(.until(date)) })
        }
        // Attach the submenu.
        untilItem.submenu = untilMenu
        // Add it.
        menu.addItem(untilItem)
        // Turn Off, while on.
        if controller.isOn {
            // A separator before it.
            menu.addItem(.separator())
            // Turns it off.
            menu.addItem(
                ClosureMenuItem(title: String(localized: "Turn Off", bundle: .module)) { controller.turnOff() })
        }
        // The finished menu.
        return menu
    }

    /// "Keep Awake: Off", "Keep Awake: On", or "Keep Awake: On until 5:00 PM".
    /// - Parameters:
    ///   - controller: The controller.
    ///   - formatter: Formats the end time.
    static func headingTitle(for controller: KeepAwakeController, formatter: DateFormatter) -> String {
        // Off.
        guard controller.isOn else { return String(localized: "Keep Awake: Off", bundle: .module) }
        // On with an end.
        if let end = controller.endsAt {
            // With the time.
            return String(localized: "Keep Awake: On until \(formatter.string(from: end))", bundle: .module)
        }
        // On with no end.
        return String(localized: "Keep Awake: On", bundle: .module)
    }
}

/// A menu item that runs a closure, so menus don't need target objects.
@MainActor
final class ClosureMenuItem: NSMenuItem {
    /// What a click does.
    private let handler: @MainActor () -> Void

    /// Creates an item.
    /// - Parameters:
    ///   - title: Its title.
    ///   - handler: What a click does.
    init(title: String, handler: @escaping @MainActor () -> Void) {
        // Keep the handler.
        self.handler = handler
        // A plain item.
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        // It targets itself.
        target = self
    }

    /// Not used: menus are built in code.
    /// - Parameter coder: Unused.
    required init(coder: NSCoder) {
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

/// The optional menu bar toggle (TIME-07): click to turn Keep Awake on or off, hold for the
/// durations menu.
@MainActor
final class KeepAwakeStatusItem: NSObject {
    /// The status item.
    private let item: NSStatusItem
    /// What it acts on.
    private let controller: KeepAwakeController
    /// What a click turns on.
    private let defaultSpan: @MainActor () -> AwakeSpan
    /// Shows the menu if the button is still held after a moment.
    private var holdTask: Task<Void, Never>?
    /// Set when the hold showed the menu, so the release doesn't toggle.
    private var heldOpen = false

    /// Adds the item to the menu bar.
    /// - Parameters:
    ///   - controller: What it acts on.
    ///   - defaultSpan: What a click turns on.
    init(controller: KeepAwakeController, defaultSpan: @escaping @MainActor () -> AwakeSpan) {
        // A square item.
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // Keep the controller.
        self.controller = controller
        // Keep the default.
        self.defaultSpan = defaultSpan
        // Set up NSObject.
        super.init()
        // Act on presses and releases, so a hold can be told from a click.
        item.button?.sendAction(on: [.leftMouseDown, .leftMouseUp, .rightMouseUp])
        // Target this object.
        item.button?.target = self
        // The handler.
        item.button?.action = #selector(pressed)
        // Show the current state.
        refresh()
    }

    /// Updates the icon and tooltip.
    func refresh() {
        // A cup, filled while on.
        let symbol = controller.isOn ? "cup.and.saucer.fill" : "cup.and.saucer"
        // The icon, described for VoiceOver.
        item.button?.image = NSImage(
            systemSymbolName: symbol, accessibilityDescription: String(localized: "Keep Awake", bundle: .module))
        // The state as a tooltip.
        item.button?.toolTip = KeepAwakeMenu.headingTitle(for: controller, formatter: Self.timeFormatter)
    }

    /// Short times for the tooltip.
    private static let timeFormatter: DateFormatter = {
        // A formatter.
        let formatter = DateFormatter()
        // Time only.
        formatter.dateStyle = .none
        // Short.
        formatter.timeStyle = .short
        // Ready.
        return formatter
    }()

    /// Removes the item from the menu bar.
    func remove() {
        // No pending hold.
        holdTask?.cancel()
        // Take it out of the bar.
        NSStatusBar.system.removeStatusItem(item)
    }

    /// Handles a press or release.
    @objc private func pressed() {
        // The event that triggered it.
        let type = NSApp.currentEvent?.type
        // Each kind differently.
        switch type {
        case .leftMouseDown:
            // Start timing the hold.
            heldOpen = false
            // Show the menu if still held after a moment.
            holdTask = Task { @MainActor [weak self] in
                // The hold delay.
                try? await Task.sleep(for: .milliseconds(450))
                // Released first: it was a click.
                guard !Task.isCancelled else { return }
                // Show the menu.
                self?.showMenu()
            }
        case .rightMouseUp:
            // Right-click always shows the menu.
            showMenu()
        default:
            // A release: a click unless the hold already opened the menu.
            holdTask?.cancel()
            // Toggle on a plain click.
            if !heldOpen { controller.toggle(defaultSpan()) }
        }
    }

    /// Shows the durations menu under the item.
    private func showMenu() {
        // The release mustn't toggle.
        heldOpen = true
        // The menu.
        let menu = KeepAwakeMenu.make(for: controller)
        // Under the button.
        if let button = item.button {
            // Just below its bottom edge, whichever way its coordinates run.
            let y = button.isFlipped ? button.bounds.maxY + 4 : -4
            // Pop up there.
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
        }
    }
}
