/// One list of header buttons: which ones show, in what order, and which ones the user took off by hand (CORE-08).
///
/// There are two: the minimal layout has a list of its own. A feature that's started with its button puts it on
/// the list when it's turned on (`offer`), but never one that was taken off by hand.
@MainActor
struct HeaderButtonChoices {
    /// The settings.
    private let settings: SettingsStore
    /// The buttons that show, in order.
    private let shownKey: SettingKey<[String]>
    /// The ones taken off by hand.
    private let hiddenKey: SettingKey<[String]>

    /// The usual list.
    /// - Parameter settings: The settings.
    static func standard(in settings: SettingsStore) -> HeaderButtonChoices {
        // The Tabs page has it.
        HeaderButtonChoices(
            settings: settings, shownKey: TabSettings.headerButtons, hiddenKey: TabSettings.hiddenHeaderButtons)
    }

    /// The minimal layout's list.
    /// - Parameter settings: The settings.
    static func minimal(in settings: SettingsStore) -> HeaderButtonChoices {
        // The Appearance page has it.
        HeaderButtonChoices(
            settings: settings, shownKey: AppearanceSettings.minimalButtons,
            hiddenKey: AppearanceSettings.minimalHiddenButtons)
    }

    /// The list of the layout that's on the island now.
    /// - Parameter settings: The settings.
    static func current(in settings: SettingsStore) -> HeaderButtonChoices {
        // One or the other.
        settings[AppearanceSettings.minimalEnabled] ? minimal(in: settings) : standard(in: settings)
    }

    /// The lists that turning a feature on changes: always the usual one, and the minimal layout's only while it's
    /// in use, because otherwise that one has nothing but what the user picked.
    /// - Parameter settings: The settings.
    private static func followed(in settings: SettingsStore) -> [HeaderButtonChoices] {
        // One or both.
        [standard(in: settings)] + (settings[AppearanceSettings.minimalEnabled] ? [minimal(in: settings)] : [])
    }

    /// The buttons that show, in order, also those whose feature is off.
    private(set) var shown: [String] {
        // As stored.
        get { settings[shownKey] }
        // Kept.
        nonmutating set { settings[shownKey] = newValue }
    }

    /// Whether the user took a button off by hand.
    /// - Parameter id: The button.
    func isHiddenByHand(_ id: String) -> Bool {
        // Remembered.
        settings[hiddenKey].contains(id)
    }

    /// Puts a button on the island or takes it off, because the user said so.
    /// - Parameters:
    ///   - id: The button.
    ///   - isShown: On the island or not.
    func setShown(_ id: String, _ isShown: Bool) {
        // Without it, so it's never there twice.
        let others = shown.filter { $0 != id }
        // At the end, or not at all.
        if isShown != shown.contains(id) { shown = isShown ? others + [id] : others }
        // What else was taken off.
        let hidden = settings[hiddenKey].filter { $0 != id }
        // Remembered, or forgotten.
        settings[hiddenKey] = isShown ? hidden : hidden + [id]
    }

    /// Lets two buttons change places.
    /// - Parameters:
    ///   - first: One of them.
    ///   - second: The other.
    func swap(_ first: String, _ second: String) {
        // The list as it is.
        var list = shown
        // Both are on it.
        guard let from = list.firstIndex(of: first), let to = list.firstIndex(of: second) else { return }
        // Each where the other was.
        list.swapAt(from, to)
        // Kept.
        shown = list
    }

    /// Puts the button of a feature that was just turned on on the island, unless the user took it off before.
    /// - Parameters:
    ///   - id: The button.
    ///   - settings: The settings.
    static func offer(_ id: String, in settings: SettingsStore) {
        // Each list.
        for choices in followed(in: settings) where !choices.isHiddenByHand(id) && !choices.shown.contains(id) {
            // At the end, where the user finds what's new.
            choices.shown += [id]
        }
    }

    /// The lists that "Restore Defaults" on a page changes.
    /// - Parameters:
    ///   - page: The page.
    ///   - settings: The settings.
    private static func restored(on page: SettingsPage, in settings: SettingsStore) -> [HeaderButtonChoices] {
        // The Tabs page has one of them, and a feature's page has the switch for its button.
        page.id == CorePageID.tabs ? [standard(in: settings)] : followed(in: settings)
    }

    /// Whether "Restore Defaults" on a page would bring a button back.
    /// - Parameters:
    ///   - page: The page.
    ///   - settings: The settings.
    static func canBringBack(on page: SettingsPage, in settings: SettingsStore) -> Bool {
        // Any that was taken off, on any of the lists.
        restored(on: page, in: settings).contains { choices in
            // One of the page's.
            page.startButtons.contains { choices.isHiddenByHand($0) }
        }
    }

    /// Restores a page's settings, and leaves the buttons that features are started with on the island: whatever is
    /// turned on stays on. One that was taken off by hand comes back; one that never was there stays away.
    /// - Parameters:
    ///   - page: The page.
    ///   - settings: The settings.
    static func restoreDefaults(of page: SettingsPage, in settings: SettingsStore) {
        // What each list has or had.
        let known = restored(on: page, in: settings).map { choices in
            // In the list's order, then those taken off.
            (choices, (choices.shown + settings[choices.hiddenKey]).filter { page.startButtons.contains($0) })
        }
        // The page's settings.
        settings.restoreDefaults(page.settingPrefixes)
        // Each list.
        for (choices, buttons) in known {
            // On the island, whatever the restoring left.
            for id in buttons { choices.setShown(id, true) }
        }
    }
}
