// AppKit provides modifier flags.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit

/// Pinned apps and actions in an island tab, and the same ones on a wheel around the pointer while
/// ⌃⌥L is held: point at one and let go (INP-06).
@MainActor
final class LauncherFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "launcher"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Launcher", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Pin apps and actions to a tab, or hold ⌃⌥L for a wheel: point and let go.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "launcher"
    /// Held to show the wheel.
    static let wheelShortcut = FeatureShortcut(id, "wheel", initial: ShortcutKeys(37, [.control, .option]))
    /// A press shorter than this, without moving, opens the tab instead.
    static let tapLength: Duration = .milliseconds(300)

    /// The feature's context.
    private let context: FeatureContext
    /// Shows the wheel.
    private let wheel: any WheelPresenting
    /// The current time, for telling a tap from a hold.
    private let now: @MainActor () -> ContinuousClock.Instant
    /// What the wheel and the tab show.
    let model = LauncherModel()
    /// The press that's showing the wheel.
    private var press: Press?
    /// Follows the pointer while the wheel is shown.
    private var following: Task<Void, Never>?

    /// One press of the shortcut.
    private struct Press {
        /// When it began.
        let start: ContinuousClock.Instant
        /// Where the pointer was.
        let origin: CGPoint
        /// The wheel's middle.
        let center: CGPoint
        /// Whether the pointer has moved since.
        var hasMoved = false
    }

    /// Creates the feature with a real wheel.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // A real panel and clock.
        self.init(context: context, wheel: WheelPanelPresenter(), now: { .now })
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - wheel: Shows the wheel.
    ///   - now: The current time.
    init(
        context: FeatureContext, wheel: any WheelPresenting, now: @escaping @MainActor () -> ContinuousClock.Instant
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.wheel = wheel
        // Kept.
        self.now = now
    }

    /// Adds the tab and the shortcut.
    func start() async throws {
        // Clicks in the tab.
        model.run = { [weak self] item in self?.run(item) }
        // What's pinned.
        model.items = LauncherItems.current(context.settings.value(LauncherSettings.items))
        // Changed on the Settings page.
        context.onSettingChange(LauncherSettings.items) { [weak self] text in
            // Shown at once.
            self?.model.items = LauncherItems.current(text)
        }
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Launcher", bundle: .texts), systemImage: "square.grid.3x3",
                order: 44, preferredHeight: 190
            ) { [model] in LauncherTabView(model: model) })
        // Held for the wheel.
        context.onShortcutHold(
            Self.wheelShortcut, pressed: { [weak self] in self?.pressed() },
            released: { [weak self] in self?.released() })
        // Noted.
        context.logger.info("launcher started")
    }

    /// Removes everything.
    func stop() async {
        // No wheel left behind.
        cancel()
        // The tab, shortcut and observers.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("launcher stopped")
    }

    // MARK: The wheel

    /// The shortcut went down: shows the wheel around the pointer.
    func pressed() {
        // A key repeat.
        guard press == nil else { return }
        // Nothing pinned.
        guard !model.wheel.isEmpty else { return context.openTab(Self.tabID) }
        // Around the pointer, on the screen.
        let origin = wheel.pointer
        // Its middle.
        let center = WheelGeometry.center(for: origin, in: wheel.screen)
        // Remembered.
        press = Press(start: now(), origin: origin, center: center)
        // None yet.
        model.selection = nil
        // Shown.
        wheel.show(model, at: center)
        // The modifiers to watch, in case the key going up is missed.
        let held = Self.wheelShortcut.heldModifiers
        // Only while it's shown.
        following = Task { [weak self] in
            // Until it's let go.
            while !Task.isCancelled {
                // As often as the screen draws.
                try? await Task.sleep(for: .milliseconds(16))
                // Gone in the meantime.
                guard !Task.isCancelled, let self, press != nil else { return }
                // Where it points.
                follow()
                // Let go.
                if !wheel.isHolding(held) { return released() }
            }
        }
    }

    /// Lights what the pointer points at.
    func follow() {
        // While shown.
        guard var press else { return }
        // Where it is.
        let pointer = wheel.pointer
        // Moved enough to mean it.
        if hypot(pointer.x - press.origin.x, pointer.y - press.origin.y) > WheelGeometry.threshold {
            // From now on.
            press.hasMoved = true
            // Remembered.
            self.press = press
        }
        // Near a screen's edge the pointer starts off the middle, which isn't pointing yet.
        let slot =
            press.hasMoved ? WheelGeometry.slot(at: pointer, center: press.center, count: model.wheel.count) : nil
        // Only when it changed, so nothing is drawn for nothing.
        if slot != model.selection { model.selection = slot }
    }

    /// The shortcut came up: runs what's pointed at, or opens the tab after a quick tap.
    func released() {
        // One last look.
        follow()
        // While shown.
        guard let press else { return }
        // What's pointed at.
        let chosen = model.selection.map { model.wheel[$0] }
        // Away first, so what opens is on top.
        cancel()
        // Pointed at something.
        if let chosen {
            // Run it.
            run(chosen)
        } else if !press.hasMoved, now() - press.start < Self.tapLength {
            // A tap: the tab has them all.
            context.openTab(Self.tabID)
        }
    }

    /// Takes the wheel away without choosing.
    private func cancel() {
        // No more following.
        following?.cancel()
        // Done.
        following = nil
        // Over.
        press = nil
        // Off the screen.
        wheel.hide()
        // Nothing lit.
        model.selection = nil
    }

    // MARK: Running

    /// Runs a pinned command.
    /// - Parameter item: The command.
    func run(_ item: SavedCommand) {
        // Out of the way; a tab it opens brings the island back.
        context.closeIsland()
        // Looked up as it is now.
        context.resources.task { [weak self, context] in
            // Run, if it still exists.
            guard await !context.commands.run(id: item.id) else { return }
            // An app that was removed, or a feature that's off.
            self?.context.showPopup(
                IslandPopup(
                    systemImage: "questionmark.app",
                    title: String(localized: "\(item.title) isn't available", bundle: .texts)))
        }
    }
}
