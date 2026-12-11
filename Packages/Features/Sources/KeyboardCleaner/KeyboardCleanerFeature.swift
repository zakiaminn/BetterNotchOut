// NotchKit provides the Feature protocol, header buttons and the shared event tap.
import NotchKit

/// Keyboard Cleaner's settings (TIME-13). Keys start with `keyboardCleaner.`.
enum KeyboardCleanerSettings {
    /// How long a lock lasts, in seconds.
    static let seconds = SettingKey<Int>("keyboardCleaner.seconds", default: 60)
    /// The shortest and longest lock allowed.
    static let range = 10...300
}

/// Locks the keyboard for a minute so it can be wiped (TIME-13). A click on the header button
/// locks the keyboard; holding it blacks out every screen as well. Escape with ⌃⌥⌘, the Unlock
/// button or the time running out ends it.
///
/// While locked, the shared event tap filters keyboard events (it needs Accessibility); when
/// unlocked the feature holds no tap at all.
@MainActor
final class KeyboardCleanerFeature: Feature {
    /// Stable key; also names its settings (`keyboardCleaner.*`).
    static let id: FeatureID = "keyboardCleaner"
    /// Swallowing keys needs an active tap, which needs Accessibility.
    static var requiredPermissions: Set<Permission> {
        // The filtering tap needs it.
        [.accessibility]
    }
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Keyboard Cleaner", bundle: .module)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Locks the keyboard for a minute so you can wipe it; hold to black out the screen too.",
            bundle: .module)
    }
    /// On by default: it only adds a header button the user can pick.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }
    /// The ID of the header button.
    static let buttonID = "cleanKeyboard"
    /// The ID of the lock shown beside the notch.
    static let statusID = "keyboardCleaner.locked"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The lock's state.
    let lock = KeyboardLock()
    /// Shows the black screens.
    private let blackout: any BlackoutPresenting
    /// The event tap to filter through.
    private let tapCenter: EventTapCenter
    /// The tap subscription, while locked.
    private var tapToken: ResourceLedger.Token?
    /// The lock beside the notch, while locked.
    private var statusToken: ResourceLedger.Token?
    /// The black screens, while shown.
    private var blackoutToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // Real windows and the shared tap.
        self.init(context: context, blackout: ScreenBlackout(), tapCenter: .shared)
    }

    /// Creates the feature with its blackout and tap (tests pass fakes).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - blackout: Shows the black screens.
    ///   - tapCenter: The event tap to filter through.
    init(context: FeatureContext, blackout: any BlackoutPresenting, tapCenter: EventTapCenter) {
        // Keep the context.
        self.context = context
        // Keep the blackout.
        self.blackout = blackout
        // Keep the tap.
        self.tapCenter = tapCenter
    }

    /// Adds the header button.
    func start() async throws {
        // Follow the lock.
        lock.onChange = { [weak self] in self?.lockChanged() }
        // The header button.
        context.addHeaderButton(
            IslandHeaderButton(
                id: Self.buttonID, title: String(localized: "Clean Keyboard", bundle: .module),
                systemImage: "keyboard", activeSystemImage: "keyboard.fill",
                isActive: { [lock] _ in lock.isLocked },
                holdAction: { [weak self] _ in
                    // Lock and black out the screens.
                    self?.startCleaning(blackout: true)
                },
                action: { [weak self] _ in
                    // Unlock when locked, lock otherwise.
                    self?.toggle()
                }))
        // Note the start.
        context.logger.info("keyboard cleaner feature started")
    }

    /// Unlocks and releases everything.
    func stop() async {
        // Unlock (releases the tap, status and windows through lockChanged).
        lock.unlock()
        // No more callbacks.
        lock.onChange = nil
        // Whatever is left (the header button).
        context.resources.releaseAll()
        // Forget the tokens.
        tapToken = nil
        // The status.
        statusToken = nil
        // The windows.
        blackoutToken = nil
        // Note the stop.
        context.logger.info("keyboard cleaner feature stopped")
    }

    /// Unlocks when locked, otherwise locks the keyboard only.
    func toggle() {
        // Locked: unlock.
        if lock.isLocked {
            // Unlock now.
            lock.unlock()
        } else {
            // Lock without the blackout.
            startCleaning(blackout: false)
        }
    }

    /// Locks the keyboard for the set time, blacking out the screens if asked.
    /// - Parameter blackout: Whether to black out the screens too.
    func startCleaning(blackout: Bool) {
        // The set length, kept within range.
        let seconds = min(
            KeyboardCleanerSettings.range.upperBound,
            max(KeyboardCleanerSettings.range.lowerBound, context.settings[KeyboardCleanerSettings.seconds]))
        // Lock.
        lock.lock(for: .seconds(seconds), blackout: blackout)
    }

    /// Makes the tap, status and windows match the lock.
    private func lockChanged() {
        // Locked: filter keys, show the lock and maybe the black screens.
        if lock.isLocked {
            // The tap, once.
            if tapToken == nil { installFilter() }
            // The tap couldn't be installed: nothing is locked, so say so and unlock.
            if let failure = tapCenter.failure {
                // Log why.
                context.logger.error("keyboard lock failed: \(String(describing: failure), privacy: .public)")
                // Unlock (this calls back into lockChanged).
                lock.unlock()
                // Done.
                return
            }
            // The lock beside the notch, once.
            if statusToken == nil {
                // A small lock on the trailing side.
                statusToken = context.showStatus(
                    IslandStatusItem(
                        id: Self.statusID, systemImage: "lock.fill", side: .trailing,
                        accessibilityLabel: String(localized: "Keyboard locked for cleaning", bundle: .module)))
            }
            // The black screens, once, when asked.
            if lock.blackout && blackoutToken == nil {
                // Show them with a way out.
                blackout.show(lock: lock) { [weak self] in self?.lock.unlock() }
                // Track them so stop() can't leave them up.
                blackoutToken = context.resources.track(.window) { [blackout] in blackout.hide() }
            }
            // Note it.
            context.logger.info("keyboard locked (blackout: \(self.lock.blackout, privacy: .public))")
        } else {
            // Release each piece that's up.
            for token in [tapToken, statusToken, blackoutToken].compactMap({ $0 }) {
                // Release it.
                context.resources.release(token)
            }
            // Forget the tap.
            tapToken = nil
            // The status.
            statusToken = nil
            // The windows.
            blackoutToken = nil
            // Note it.
            context.logger.info("keyboard unlocked")
        }
    }

    /// Subscribes to keyboard events in filter mode: everything is swallowed, and ⌃⌥⌘⎋ unlocks.
    private func installFilter() {
        // The lock, for the unlock shortcut (MainActor-isolated, so it's safe to send).
        let lock = lock
        // Filter every keyboard event.
        tapToken = context.listen(to: KeyboardLockFilter.mask, mode: .filter, center: tapCenter) { event in
            // The way out by keyboard.
            if KeyboardLockFilter.isUnlockShortcut(event) {
                // Unlock on the main actor.
                Task { @MainActor in lock.unlock() }
            }
            // Nothing reaches apps while locked, the shortcut included.
            return .swallow
        }
    }
}
