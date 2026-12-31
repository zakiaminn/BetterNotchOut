// AppKit provides the modifier flags.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge lists and raises windows, and takes their pictures.
import SystemBridge

/// The switcher's settings (WIN-04).
enum WindowSwitcherSettings {
    /// Show pictures of the windows when Screen Recording is granted.
    static let previews = SettingKey<Bool>("windowSwitcher.previews", default: true)
    /// Also list windows in the Dock.
    static let minimized = SettingKey<Bool>("windowSwitcher.minimized", default: true)
    /// Stay open after the keys are let go, until Return or a click.
    static let staysOpen = SettingKey<Bool>("windowSwitcher.staysOpen", default: false)
}

/// What the switcher needs from the outside world.
struct WindowSwitcherEnvironment {
    /// Other apps' windows.
    var windows: any WindowControlling
    /// Takes their pictures.
    var capturer: any ScreenCapturing
    /// The apps whose windows are listed.
    var apps: @MainActor () -> [OtherApp]
    /// The app in front.
    var frontApp: @MainActor () -> OtherApp?
    /// Shows the switcher.
    var presenter: @MainActor () -> any SwitcherPresenting
    /// How often the pictures are taken again while it's open.
    var refresh: Duration

    /// The real world.
    @MainActor static var live: WindowSwitcherEnvironment {
        // Real windows and pictures.
        WindowSwitcherEnvironment(
            windows: WindowControlBridge.shared, capturer: ScreenCaptureKitCapturer(), apps: { OtherApp.regular() },
            frontApp: { OtherApp.frontmost() }, presenter: { SwitcherPanelPresenter() }, refresh: .seconds(1))
    }
}

/// Switches between windows instead of apps: hold ⌥, press Tab for every window or ` for the front
/// app's, and let go on the one you want (WIN-04).
@MainActor
final class WindowSwitcherFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "windowSwitcher"
    /// Its place in Settings.
    static let group: FeatureGroup = .windows
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Window Switcher", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Hold ⌥ and press Tab to pick any window, with live previews.", bundle: .texts)
    }
    /// ⌥Tab: every window.
    static let allShortcut = FeatureShortcut(id, "all", initial: ShortcutKeys(48, [.option]))
    /// ⌥`: the front app's windows.
    static let appShortcut = FeatureShortcut(id, "app", initial: ShortcutKeys(50, [.option]))
    /// The longest side of a picture, in pixels: sharp at the biggest tile on a Retina display.
    static let pictureSide = 420

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: WindowSwitcherEnvironment
    /// What the panel shows.
    let model = SwitcherModel()
    /// Shows the panel; made when first needed.
    private lazy var presenter = environment.presenter()
    /// Which windows are listed, while open or opening.
    private(set) var scope: SwitcherScope?
    /// Presses of the shortcut before the list was ready.
    private var steps = 0
    /// Whether the panel is on screen.
    private(set) var isShown = false
    /// Lists the windows.
    private(set) var loading: Task<Void, Never>?
    /// Takes pictures while open.
    private(set) var pictures: Task<Void, Never>?
    /// Brings the chosen window to the front.
    private(set) var switching: Task<Void, Never>?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real windows.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: WindowSwitcherEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Registers the shortcuts; nothing runs until one is pressed.
    func start() async throws {
        // Known to the permissions page, asked for only there.
        context.permissions.register(.screenRecording)
        // Every window.
        context.onShortcut(Self.allShortcut) { [weak self] in self?.press(.allApps) }
        // The front app's.
        context.onShortcut(Self.appShortcut) { [weak self] in self?.press(.currentApp) }
        // For the palette and knocks, where no key is held.
        context.addCommands { [weak self] in
            // One per scope.
            [
                IslandCommand(
                    id: "windowSwitcher.all", title: String(localized: "Switch Window", bundle: .texts),
                    systemImage: "macwindow.on.rectangle", keywords: ["window", "app", "expose"]
                ) { self?.open(.allApps, held: []) },
                // The front app's.
                IslandCommand(
                    id: "windowSwitcher.app",
                    title: String(localized: "Switch Window in This App", bundle: .texts),
                    systemImage: "macwindow", keywords: ["window"]
                ) { self?.open(.currentApp, held: []) },
            ]
        }
        // Noted.
        context.logger.info("window switcher ready")
    }

    /// Closes the switcher and removes the shortcuts.
    func stop() async {
        // Off screen.
        close()
        // Let a switch finish.
        await switching?.value
        // Shortcuts and commands.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("window switcher stopped")
    }

    /// A press of a shortcut: opens the switcher, or moves on when it's open.
    /// - Parameter pressed: Whose shortcut.
    func press(_ pressed: SwitcherScope) {
        // The other list replaces this one.
        guard scope == pressed else {
            // The keys to wait for.
            let held = (pressed == .allApps ? Self.allShortcut : Self.appShortcut).heldModifiers
            // None when it should stay open.
            return open(pressed, held: context.settings.value(WindowSwitcherSettings.staysOpen) ? [] : held)
        }
        // On screen: the next window. Still loading: remembered.
        if isShown { model.move(by: 1) } else { steps += 1 }
    }

    /// Lists the windows and shows the switcher.
    /// - Parameters:
    ///   - scope: Whose windows.
    ///   - held: The modifiers keeping it open; none means it stays until a choice.
    func open(_ scope: SwitcherScope, held: NSEvent.ModifierFlags) {
        // Start over.
        close()
        // Nothing to list without it.
        guard context.permissions.state(of: .accessibility) == .granted else {
            // Say what's missing.
            context.showPopup(
                IslandPopup(
                    systemImage: "lock.fill",
                    title: String(localized: "The window switcher needs Accessibility", bundle: .texts)))
            // Not opened.
            return
        }
        // The front app goes first.
        let front = environment.frontApp()
        // Whose windows.
        let apps =
            switch scope {
            // Everyone's.
            case .allApps: environment.apps()
            // Only the front app's.
            case .currentApp: front.map { [$0] } ?? []
            }
        // Opening.
        self.scope = scope
        // One press so far.
        steps = 1
        // Off the main thread.
        loading = Task { [weak self, windows = environment.windows] in
            // Front to back.
            let found = await windows.windows(of: apps.map(\.processID))
            // Closed meanwhile.
            guard !Task.isCancelled, let self else { return }
            // Shown.
            self.show(found, apps: apps, held: held)
        }
    }

    /// Shows the windows found.
    /// - Parameters:
    ///   - found: The windows, front to back.
    ///   - apps: Their apps.
    ///   - held: The modifiers keeping it open.
    private func show(_ found: [ControlledWindow], apps: [OtherApp], held: NSEvent.ModifierFlags) {
        // Apps by process.
        let owners = Dictionary(apps.map { ($0.processID, $0) }, uniquingKeysWith: { first, _ in first })
        // Whether the Dock's windows count.
        let minimized = context.settings.value(WindowSwitcherSettings.minimized)
        // Windows with their apps.
        let items = found.filter { minimized || !$0.isMinimized }.compactMap { window in
            // Known apps only.
            owners[window.processID].map { SwitcherItem(window: window, app: $0) }
        }
        // Nothing to switch to.
        guard !items.isEmpty else {
            // Not open after all.
            scope = nil
            // Say so.
            return context.showPopup(
                IslandPopup(systemImage: "macwindow", title: String(localized: "No windows here", bundle: .texts)))
        }
        // The list, with the next window selected.
        model.show(items, steps: steps, screen: presenter.screenSize)
        // On screen.
        isShown = true
        // Shown; letting go early commits at once.
        presenter.show(model, held: held) { [weak self] input in self?.handle(input) }
        // Pictures, if it's still open.
        if isShown { takePictures() }
    }

    /// Reacts to the user.
    /// - Parameter input: What they did.
    func handle(_ input: SwitcherInput) {
        // Closed already.
        guard isShown else { return }
        // By kind.
        switch input {
        // Forward.
        case .next: model.move(by: 1)
        // Back.
        case .previous: model.move(by: -1)
        // Up or down.
        case .row(let offset): model.moveRow(by: offset)
        // This one.
        case .commit, .released: commit()
        // Clicked.
        case .choose(let id):
            // Selected.
            model.select(id)
            // And switched to.
            commit()
        // Never mind.
        case .cancel: close()
        }
    }

    /// Switches to the selected window.
    private func commit() {
        // The choice, before the list goes.
        let chosen = model.selected?.id
        // Off screen first, so the window gets the keyboard.
        close()
        // Nothing chosen.
        guard let chosen else { return }
        // Off the main thread.
        switching = Task { [windows = environment.windows] in await windows.focus(chosen) }
    }

    /// Closes the switcher and forgets the pictures.
    private func close() {
        // No list on its way.
        loading?.cancel()
        // No more pictures.
        pictures?.cancel()
        // Gone.
        pictures = nil
        // Not open.
        scope = nil
        // Only if it was shown.
        if isShown { presenter.hide() }
        // Not on screen.
        isShown = false
        // Nothing kept.
        model.clear()
    }

    /// Takes the windows' pictures again and again while it's open, with Screen Recording.
    private func takePictures() {
        // Wanted and allowed.
        guard context.settings.value(WindowSwitcherSettings.previews), environment.capturer.isAllowed() else { return }
        // The windows on screen.
        let numbers = model.items.compactMap(\.window.windowNumber)
        // Until it closes.
        pictures = Task { [weak self, capturer = environment.capturer, refresh = environment.refresh] in
            // Live previews.
            while !Task.isCancelled {
                // All of them.
                let taken = await capturer.previews(of: numbers, longestSide: Self.pictureSide)
                // Closed meanwhile.
                guard !Task.isCancelled, let self, self.isShown else { return }
                // New ones replace old ones; a window that failed keeps its last.
                self.model.pictures.merge(taken) { _, new in new }
                // Until the next round.
                try? await Task.sleep(for: refresh)
            }
        }
    }
}
