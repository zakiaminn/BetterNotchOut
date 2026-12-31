// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context and registries.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the lock screen's test doubles.
import SystemBridge

/// Everything a feature test looks at, behind one fresh context.
@MainActor
struct FeatureHarness {
    /// Private settings.
    let settings: SettingsStore
    /// The tab bar.
    let tabs = TabRegistry()
    /// Home.
    let cards = HomeCardRegistry()
    /// The commands.
    let commands = CommandRegistry()
    /// The login session the lock state reads.
    let session = MemoryLoginSession()
    /// The windows above the lock screen.
    let lockSpace = MemoryLockSpace()
    /// The lock state; tests send it events.
    let screenLock: ScreenLock
    /// What features let the widgets show.
    let glances = GlanceCenter()
    /// The buttons in the island's header.
    let buttons = HeaderButtonRegistry()
    /// The little icons beside the notch.
    let status = StatusRegistry()
    /// The popups shown.
    let popups = PopupRecorder()
    /// The activities on the island.
    let activities: ActivityCenter
    /// The feature's services.
    let context: FeatureContext

    /// Makes fresh services for a feature.
    /// - Parameters:
    ///   - id: The feature.
    ///   - permissions: What's granted; nothing unless a test says so.
    ///   - settleLength: How long windows wait after a lock before they go above the lock screen.
    init(_ id: FeatureID, permissions: PermissionsCenter? = nil, settleLength: Duration = .zero) {
        // Settings of its own, in memory only.
        settings = SettingsStore(defaults: MemoryDefaults())
        // Its popups are recorded.
        activities = popups.center()
        // Nothing real is heard or shown.
        screenLock = ScreenLock(
            session: session, space: lockSpace, listensToSystem: false, checkInterval: .milliseconds(5),
            settleLength: settleLength, returnLength: .milliseconds(5))
        // Everything wired together.
        context = FeatureContext(
            featureID: id, settings: settings, permissions: permissions ?? PermissionsCenter(), tabs: tabs,
            buttons: buttons, status: status, activities: activities, homeCards: cards, commands: commands,
            screenLock: screenLock, glances: glances)
    }

    /// The titles of the popups shown, oldest first.
    var said: [String] {
        // Only the words.
        popups.popups.map(\.title)
    }

    /// Waits until something becomes true, for work that runs in the background.
    /// - Parameter condition: What to wait for.
    /// - Returns: Whether it did within a generous time.
    func eventually(_ condition: @MainActor () async -> Bool) async -> Bool {
        // Slow machines get several seconds.
        for _ in 0..<1000 {
            // There.
            if await condition() { return true }
            // A little later.
            try? await Task.sleep(for: .milliseconds(10))
        }
        // Never.
        return false
    }
}
