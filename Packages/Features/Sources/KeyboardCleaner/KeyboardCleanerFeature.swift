// NotchKit provides the Feature protocol, header buttons, live activities and the shared event tap.
import NotchKit
// SwiftUI provides the countdown's views.
import SwiftUI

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
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// Swallowing keys needs an active tap, which needs Accessibility.
    static var requiredPermissions: Set<Permission> {
        // The filtering tap needs it.
        [.accessibility]
    }
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Keyboard Cleaner", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Locks the keyboard for a minute so you can wipe it; hold to black out the screen too.",
            bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .once(buttonID)
    /// On by default: it does nothing until the user asks for it.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }
    /// The ID of the header button.
    static let buttonID = "cleanKeyboard"
    /// The ID of the lock shown beside the notch.
    static let statusID = "keyboardCleaner.locked"
    /// The ID of the countdown activity.
    static let activityID = "keyboardCleaner.countdown"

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
                id: Self.buttonID, title: String(localized: "Clean Keyboard", bundle: .texts),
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
            // The countdown in the closed island (above status items, which hide under activities).
            context.showActivity(Self.lockActivity(lock: lock))
            // The lock beside the notch, once.
            if statusToken == nil {
                // A small lock on the trailing side.
                statusToken = context.showStatus(
                    IslandStatusItem(
                        id: Self.statusID, systemImage: "lock.fill", side: .trailing,
                        accessibilityLabel: String(localized: "Keyboard locked for cleaning", bundle: .texts)))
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
            // The countdown goes.
            context.hideActivity(id: Self.activityID)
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

    /// The lock's countdown: a lock on the left, seconds left on the right; hovering offers Unlock.
    /// - Parameter lock: The lock.
    static func lockActivity(lock: KeyboardLock) -> LiveActivity {
        // Above a running timer, since the keyboard is out of action.
        LiveActivity(
            id: activityID, priority: ActivityPriority(rawValue: 850), wingWidth: 44,
            expandedSize: CGSize(width: 240, height: 56),
            leading: {
                // A lock.
                Image(systemName: "lock.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
            },
            trailing: {
                // Seconds left.
                LockCountdown(lock: lock)
            },
            minimal: {
                // Just the lock.
                Image(systemName: "lock.fill").foregroundStyle(.orange)
            },
            expanded: {
                // A way out by mouse.
                AnyView(LockHoverView(lock: lock))
            })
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

/// Whole seconds until the keyboard unlocks, once a second while shown.
struct LockCountdown: View {
    /// The lock.
    let lock: KeyboardLock

    /// The seconds.
    var body: some View {
        // Once a second.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            // Seconds left, rounded up.
            Text("\(BlackoutView.seconds(lock.remaining()))")
                // Even digits.
                .monospacedDigit()
                // Small and bold.
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                // White on the island.
                .foregroundStyle(.white)
        }
    }
}

/// The hover view: what's locked, how long, and an Unlock button.
struct LockHoverView: View {
    /// The lock.
    let lock: KeyboardLock

    /// Words and a button.
    var body: some View {
        // In a row.
        HStack(spacing: 10) {
            // A lock.
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            // What's going on.
            VStack(alignment: .leading, spacing: 2) {
                // The title.
                Text("Keyboard locked", bundle: .texts).font(.system(size: 12, weight: .semibold))
                // The countdown.
                LockCountdown(lock: lock)
            }
            // Push the button right.
            Spacer(minLength: 8)
            // Unlock.
            Button(String(localized: "Unlock", bundle: .texts)) { lock.unlock() }
                // Small.
                .controlSize(.small)
        }
        // White text.
        .foregroundStyle(.white)
        // Padding.
        .padding(.horizontal, 14)
    }
}
