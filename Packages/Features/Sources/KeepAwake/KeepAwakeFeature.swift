// AppKit provides NSStatusBar.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit

/// Keep Awake (TIME-07): a header button, a cup beside the notch while on, an optional menu bar
/// toggle, lengths and "until" times from a hold menu, and a "still on" reminder.
@MainActor
final class KeepAwakeFeature: Feature {
    /// Stable key; also names its settings (`keepAwake.*`).
    static let id: FeatureID = "keepAwake"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Keep Awake", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Stops your Mac from sleeping for a while, or until you turn it off.", bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .onOff("keepAwake")
    /// On for new installs: nothing is held until the user asks.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// The ID of the status item beside the notch.
    static let statusID = "keepAwake.on"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Holds the Mac awake.
    let controller: KeepAwakeController
    /// The menu bar toggle, while shown.
    private var statusItem: KeepAwakeStatusItem?
    /// The ledger token that removes the menu bar toggle.
    private var statusItemToken: ResourceLedger.Token?
    /// The ledger token for the cup beside the notch.
    private var notchStatusToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // Real IOKit assertions.
        self.init(context: context, controller: KeepAwakeController())
    }

    /// Creates the feature with its controller (tests pass one with a counting holder).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - controller: Holds the Mac awake.
    init(context: FeatureContext, controller: KeepAwakeController) {
        // Keep the context.
        self.context = context
        // Keep the controller.
        self.controller = controller
    }

    /// Adds the header button and follows settings.
    func start() async throws {
        // The settings store.
        let settings = context.settings
        // Display choice.
        controller.displayOn = settings[KeepAwakeSettings.displayOn]
        // Reminder interval.
        controller.reminderHours = settings[KeepAwakeSettings.reminderHours]
        // Update the island and menu bar when it turns on or off.
        controller.onChange = { [weak self] in
            // Re-derive the indicators.
            self?.stateChanged()
        }
        // The "still on" reminder.
        controller.onReminder = { [weak self] in
            // Show it.
            self?.remindStillOn()
        }
        // The header button (CORE-08): click toggles, hold picks a length.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "keepAwake", title: String(localized: "Keep Awake", bundle: .texts),
                systemImage: "cup.and.saucer", activeSystemImage: "cup.and.saucer.fill",
                isActive: { [controller] _ in controller.isOn },
                holdAction: { [controller] _ in
                    // The durations menu at the pointer (screen coordinates, since no view is given).
                    KeepAwakeMenu.make(for: controller).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                },
                action: { [weak self] _ in
                    // Toggle with the default length.
                    self?.toggle()
                }))
        // Follow the display choice (applies the next time it turns on).
        context.onSettingChange(KeepAwakeSettings.displayOn) { [weak self] on in self?.controller.displayOn = on }
        // Follow the reminder interval.
        context.onSettingChange(KeepAwakeSettings.reminderHours) { [weak self] hours in
            // Store it.
            self?.controller.reminderHours = hours
        }
        // Show or hide the menu bar toggle.
        context.onSettingChange(KeepAwakeSettings.menuBarItem) { [weak self] _ in self?.updateMenuBarItem() }
        // Show or hide the cup beside the notch.
        context.onSettingChange(KeepAwakeSettings.showsStatus) { [weak self] _ in self?.stateChanged() }
        // The menu bar toggle, if wanted.
        updateMenuBarItem()
        // Note the start.
        context.logger.info("keep awake feature started")
    }

    /// Releases the assertion and everything start() acquired.
    func stop() async {
        // Let the Mac sleep: the feature off means Keep Awake off.
        controller.turnOff()
        // Drop the callbacks.
        controller.onChange = nil
        // And the reminder.
        controller.onReminder = nil
        // Menu bar item, status, button and observers, newest first.
        context.resources.releaseAll()
        // Forget the menu bar item.
        statusItem = nil
        // And the tokens.
        statusItemToken = nil
        // Including the notch status.
        notchStatusToken = nil
        // Note the stop.
        context.logger.info("keep awake feature stopped")
    }

    /// Turns it off, or on for the default length.
    func toggle() {
        // The default length.
        controller.toggle(defaultSpan())
    }

    /// What a click turns on.
    private func defaultSpan() -> AwakeSpan {
        // Minutes, 0 meaning no end.
        let minutes = context.settings[KeepAwakeSettings.defaultMinutes]
        // Until off, or for that long.
        return minutes > 0 ? .duration(.seconds(minutes * 60)) : .indefinitely
    }

    /// Updates the cup beside the notch and the menu bar icon.
    private func stateChanged() {
        // The menu bar icon.
        statusItem?.refresh()
        // Whether the cup should show.
        let wantsCup = controller.isOn && context.settings[KeepAwakeSettings.showsStatus]
        // Post or remove it.
        if wantsCup && notchStatusToken == nil {
            // A cup on the leading side.
            notchStatusToken = context.showStatus(
                IslandStatusItem(
                    id: Self.statusID, systemImage: "cup.and.saucer.fill", side: .leading,
                    accessibilityLabel: String(localized: "Keep Awake is on", bundle: .texts)))
        } else if !wantsCup, let token = notchStatusToken {
            // Take it down.
            context.resources.release(token)
            // Forget the token.
            notchStatusToken = nil
        }
    }

    /// Adds or removes the menu bar toggle to match the setting.
    private func updateMenuBarItem() {
        // Whether it's wanted.
        let wanted = context.settings[KeepAwakeSettings.menuBarItem]
        // Add it.
        if wanted && statusItem == nil {
            // The item.
            let item = KeepAwakeStatusItem(controller: controller) { [weak self] in
                // The default length, or no end.
                self?.defaultSpan() ?? .indefinitely
            }
            // Keep it.
            statusItem = item
            // Removing it is the release.
            statusItemToken = context.resources.track(.window) { [weak self] in
                // Out of the menu bar.
                item.remove()
                // Forget it.
                self?.statusItem = nil
            }
        } else if !wanted, let token = statusItemToken {
            // Remove it.
            context.resources.release(token)
            // Forget the token.
            statusItemToken = nil
        }
    }

    /// Tells the user Keep Awake is still on, with a popup on the island.
    func remindStillOn() {
        // A cup and a few words.
        context.showPopup(
            IslandPopup(
                systemImage: "cup.and.saucer.fill",
                title: String(localized: "Keep Awake is still on", bundle: .texts), duration: 4, alert: .other))
        // Logged too.
        context.logger.info("keep awake still on")
    }
}
