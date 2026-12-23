// AppKit draws the menu bar item.
import AppKit
// NotchKit provides menu items that run code.
import NotchKit

/// The tightest limit in the menu bar, with all of them in its menu.
@MainActor
final class LimitMenuBarItem: NSObject, NSMenuDelegate {
    /// What to show.
    private let model: AIUsageModel
    /// Opens the tab.
    private let open: @MainActor () -> Void
    /// The item, while it's shown.
    private var item: NSStatusItem?

    /// Creates it; nothing shows until `show()`.
    /// - Parameters:
    ///   - model: What to show.
    ///   - open: Opens the tab.
    init(model: AIUsageModel, open: @escaping @MainActor () -> Void) {
        // Kept.
        self.model = model
        // Kept.
        self.open = open
    }

    /// Shows or updates the item.
    func show() {
        // The tightest limit.
        guard let limit = model.limits.first else { return remove() }
        // Made once.
        let item = self.item ?? make()
        // Kept.
        self.item = item
        // What it says.
        let title = Self.title(for: limit)
        // Drawing costs something, so only when it changed.
        guard item.button?.title != title else { return }
        // The new text.
        item.button?.title = title
        // For VoiceOver and the pointer.
        item.button?.toolTip = "\(limit.name): \(title)"
        // Spoken with its name.
        item.button?.setAccessibilityLabel("\(limit.name): \(title)")
    }

    /// Takes the item out of the menu bar.
    func remove() {
        // Gone.
        if let item { NSStatusBar.system.removeStatusItem(item) }
        // Forgotten.
        item = nil
    }

    /// Makes the item.
    private func make() -> NSStatusItem {
        // As wide as its text.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Where the user puts it is remembered.
        item.autosaveName = "BetterNotchOut.aiLimits"
        // A gauge.
        item.button?.image = NSImage(
            systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: nil)
        // Before the text.
        item.button?.imagePosition = .imageLeading
        // Digits that don't jump.
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .medium)
        // The menu.
        let menu = NSMenu()
        // Filled when it opens.
        menu.delegate = self
        // Information can't be clicked.
        menu.autoenablesItems = false
        // On the item.
        item.menu = menu
        // Done.
        return item
    }

    /// What the item says about a limit: "82%", or "$3.20" of credit.
    /// - Parameter limit: The limit.
    static func title(for limit: UsageLimit) -> String {
        // An amount or a share.
        limit.left ?? UsageText.percent(limit.used)
    }

    /// Fills the menu as it opens.
    /// - Parameter menu: The menu.
    func menuNeedsUpdate(_ menu: NSMenu) {
        // From nothing.
        menu.removeAllItems()
        // Every limit.
        for limit in model.limits {
            // Its name and state.
            let item = NSMenuItem(title: Self.line(for: limit, now: Date()), action: nil, keyEquivalent: "")
            // Only to read.
            item.isEnabled = false
            // Added.
            menu.addItem(item)
        }
        // Apart from the limits.
        menu.addItem(.separator())
        // The way to the tab.
        menu.addItem(ClosureMenuItem(title: String(localized: "Open AI Usage", bundle: .module)) { [open] in open() })
    }

    /// A limit's line in the menu.
    /// - Parameters:
    ///   - limit: The limit.
    ///   - now: The current time.
    static func line(for limit: UsageLimit, now: Date) -> String {
        // The name and the number.
        let start = "\(limit.name): \(title(for: limit))"
        // When it starts again, if that's known.
        guard let resets = limit.resets, limit.used > 0 else { return start }
        // With the time.
        return start + " – " + String(localized: "resets \(UsageLimit.time(resets, now: now))", bundle: .module)
    }
}
