// AppKit provides screens and the file panel.
import AppKit
// NotchKit provides the feature protocol and services.
import NotchKit
// Observation publishes the list to Settings.
import Observation
// UniformTypeIdentifiers names what the file panel may choose.
import UniformTypeIdentifiers

/// A display that widgets can be on.
struct DesktopScreen: Equatable {
    /// Its lasting ID.
    let id: String
    /// Its place among the displays.
    let frame: CGRect
    /// The part without the menu bar and the Dock.
    let visibleFrame: CGRect

    /// The displays there are, the one with the menu bar first.
    @MainActor static func current() -> [DesktopScreen] {
        // Each one that has a number.
        NSScreen.screens.compactMap { screen in
            // Its number.
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            // None: it's just going away.
            guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
            // With the ID that survives restarts.
            return DesktopScreen(
                id: DisplayIdentity.key(for: number.uint32Value), frame: screen.frame,
                visibleFrame: screen.visibleFrame)
        }
    }

    /// The free part, measured from the display's top left corner.
    var area: CGRect { DesktopWidgetsLayout.local(visibleFrame, on: frame) }
}

/// The widgets there are, for the feature and Settings.
@MainActor
@Observable
final class DesktopWidgetsModel {
    /// All of them, in the order they were added.
    fileprivate(set) var widgets: [DesktopWidget] = []
}

/// DESK-01: widgets on the desktop, with the data of the other features.
///
/// Each widget is a window of its own right above the icons. While a widget is covered, it reads nothing,
/// draws nothing and tells the feature behind it that nobody is looking.
@MainActor
final class DesktopWidgetsFeature: Feature, DesktopWidgetActions {
    /// The identifier.
    static let id: FeatureID = "desktopWidgets"
    /// The name.
    static var displayName: String {
        // Localized.
        String(localized: "Desktop Widgets", bundle: .module)
    }
    /// What it does, in a sentence.
    static var summary: String {
        // Localized.
        String(
            localized: "Clock, music, weather, calendar, batteries and photos on your desktop, in glass or solid.",
            bundle: .module)
    }
    /// The one that runs, for the settings page.
    private(set) static weak var running: DesktopWidgetsFeature?
    /// How many widgets there can be.
    static let most = 30

    /// What the app lends us.
    private let context: FeatureContext
    /// Where the widgets are kept.
    private let file: FeatureDataFile<[DesktopWidget]>
    /// The displays.
    private let screens: @MainActor () -> [DesktopScreen]
    /// What Settings shows.
    let model = DesktopWidgetsModel()
    /// The windows, by widget.
    private(set) var windows: [UUID: DesktopWidgetWindow] = [:]
    /// Lets the windows go when the feature stops.
    private var windowToken: ResourceLedger.Token?

    /// Creates the feature with the real displays.
    /// - Parameter context: What the app lends us.
    convenience init(context: FeatureContext) {
        // In the app's folder.
        self.init(
            context: context, file: FeatureDataFile(feature: Self.id, name: "widgets.json"),
            screens: DesktopScreen.current)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: What the app lends us.
    ///   - file: Where the widgets are kept.
    ///   - screens: The displays.
    init(
        context: FeatureContext, file: FeatureDataFile<[DesktopWidget]>,
        screens: @escaping @MainActor () -> [DesktopScreen]
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.file = file
        // Kept.
        self.screens = screens
    }

    /// Brings the widgets back.
    func start() async throws {
        // For the settings page.
        Self.running = self
        // The windows go with the feature.
        windowToken = context.resources.track(.window) { [weak self] in self?.closeAll() }
        // Displays come and go, and the Dock changes sides.
        context.resources.observe(NSApplication.didChangeScreenParametersNotification, in: .default) { [weak self] in
            // Everything may be somewhere else.
            self?.arrange()
        }
        // Nobody looks at a locked Mac's desktop.
        context.resources.own(context.screenLock.follow { [weak self] _ in self?.updateAwake() })
        // They can or can't be moved.
        context.onSettingChange(DesktopWidgetsSettings.isLocked) { [weak self] isLocked in
            // Each.
            for window in self?.windows ?? [:] { window.value.setLocked(isLocked) }
        }
        // The lyrics have to be looked up, or not.
        context.onSettingChange(DesktopWidgetsSettings.lyrics) { [weak self] _ in
            // Each.
            for window in self?.windows ?? [:] { window.value.model.settingsChanged() }
        }
        // The next photo comes at another time.
        context.onSettingChange(DesktopWidgetsSettings.photoPace) { [weak self] _ in
            // Each.
            for window in self?.windows ?? [:] { window.value.model.settingsChanged() }
        }
        // For the palette.
        context.addCommands { [weak self] in self?.commands() ?? [] }
        // The file is read away from the main thread.
        let file = file
        // What was there.
        let stored = await Task.detached { file.load() }.value
        // Stopped meanwhile.
        guard Self.running === self else { return }
        // Shown.
        model.widgets = Array((stored ?? []).prefix(Self.most))
        // Where they were.
        arrange()
        // Note the start.
        context.logger.info("desktop widgets started, \(self.model.widgets.count) widgets")
    }

    /// Takes the widgets off the desktop. They come back where they were.
    func stop() async {
        // The windows and everything else.
        context.resources.releaseAll()
        // Forgotten.
        windowToken = nil
        // Not running.
        if Self.running === self { Self.running = nil }
        // Note the stop.
        context.logger.info("desktop widgets stopped")
    }

    /// The commands of the palette.
    private func commands() -> [IslandCommand] {
        // Which of the two it would do.
        let isLocked = context.settings[DesktopWidgetsSettings.isLocked]
        // One.
        return [
            IslandCommand(
                id: "desktopWidgets.lock",
                title: isLocked
                    ? String(localized: "Unlock Desktop Widgets", bundle: .module)
                    : String(localized: "Lock Desktop Widgets", bundle: .module),
                systemImage: isLocked ? "lock.open" : "lock", keywords: ["desktop", "widgets", "position"]
            ) { [context] in
                // Turned around.
                context.settings[DesktopWidgetsSettings.isLocked].toggle()
            }
        ]
    }

    // MARK: Changing widgets

    /// Puts a new widget on the main display, where there's room.
    /// - Parameter kind: What it shows.
    func add(_ kind: DesktopWidgetKind) {
        // There's a display, and not too many already.
        guard model.widgets.count < Self.most, let screen = screens().first, let size = kind.sizes.first else { return }
        // Next to the others.
        let place = DesktopWidgetsLayout.freePlace(
            for: size.points, among: frames(on: screen, except: nil), in: screen.area)
        // Added.
        model.widgets.append(
            DesktopWidget(kind: kind, size: size, display: screen.id, x: place.x, y: place.y))
        // Kept and shown.
        changed()
    }

    /// Changes a widget's size. Its top left corner stays.
    /// - Parameters:
    ///   - id: The widget.
    ///   - size: The new size.
    func resize(_ id: UUID, to size: DesktopWidgetSize) {
        // It's still there.
        guard let index = model.widgets.firstIndex(where: { $0.id == id }) else { return }
        // Changed.
        model.widgets[index].size = size
        // Kept and shown.
        changed()
    }

    /// Takes a widget away.
    /// - Parameter id: The widget.
    func remove(_ id: UUID) {
        // Off the list.
        model.widgets.removeAll { $0.id == id }
        // Kept and shown.
        changed()
    }

    /// Lets the user choose a photo or a folder.
    /// - Parameter id: The widget.
    func choosePhoto(for id: UUID) {
        // A file panel. Choosing something there also lets the app read it.
        let panel = NSOpenPanel()
        // Pictures.
        panel.allowedContentTypes = [.image]
        // Or a folder of them.
        panel.canChooseDirectories = true
        // One.
        panel.allowsMultipleSelection = false
        // What it's for.
        panel.message = String(localized: "Choose a photo, or a folder of photos", bundle: .module)
        // To the front; this app has no Dock icon.
        NSApp.activate()
        // When the user is done.
        panel.begin { [weak self] response in
            // On the main thread, like every panel.
            MainActor.assumeIsolated {
                // Chosen.
                guard response == .OK, let path = panel.url?.path else { return }
                // Shown.
                self?.setPhoto(path, for: id)
            }
        }
    }

    /// Shows another photo or folder.
    /// - Parameters:
    ///   - path: Where it is.
    ///   - id: The widget.
    func setPhoto(_ path: String, for id: UUID) {
        // It's still there.
        guard let index = model.widgets.firstIndex(where: { $0.id == id }) else { return }
        // Changed.
        model.widgets[index].photo = path
        // Kept and shown.
        changed()
    }

    /// The user has moved a widget.
    /// - Parameter window: Its window.
    private func moved(_ window: DesktopWidgetWindow) {
        // On the display with the largest part of it.
        let frame = window.window.frame
        // Its middle decides, and otherwise the closest.
        guard
            let screen = screens().max(by: { overlap($0.frame, frame) < overlap($1.frame, frame) }),
            let index = model.widgets.firstIndex(where: { $0.id == window.model.widget.id })
        else { return }
        // From its corner.
        let local = DesktopWidgetsLayout.local(frame, on: screen.frame)
        // In line with the others.
        let place = DesktopWidgetsLayout.snap(
            local, to: frames(on: screen, except: window.model.widget.id), in: screen.area)
        // Remembered.
        (model.widgets[index].display, model.widgets[index].x, model.widgets[index].y) = (screen.id, place.x, place.y)
        // Kept and shown.
        changed()
    }

    /// How much two rectangles share.
    private func overlap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        // Nothing is an infinite rectangle in Core Graphics' terms.
        let shared = first.intersection(second)
        // In square points.
        return shared.isNull ? 0 : shared.width * shared.height
    }

    /// Where the widgets of a display are.
    /// - Parameters:
    ///   - screen: The display.
    ///   - id: One that doesn't count.
    private func frames(on screen: DesktopScreen, except id: UUID?) -> [CGRect] {
        // As they're shown, which may differ from what's stored.
        model.widgets.filter { $0.id != id && home(of: $0)?.id == screen.id }.map { frame(of: $0, on: screen) }
    }

    /// The display a widget is shown on.
    private func home(of widget: DesktopWidget) -> DesktopScreen? {
        // All displays.
        let screens = screens()
        // Its own, or the main one as long as that isn't connected.
        return screens.first { $0.id == widget.display } ?? screens.first
    }

    /// Where a widget is shown, measured from the display's top left corner.
    private func frame(of widget: DesktopWidget, on screen: DesktopScreen) -> CGRect {
        // Inside, whatever the display's size is now.
        DesktopWidgetsLayout.clamp(
            CGRect(origin: CGPoint(x: widget.x, y: widget.y), size: widget.size.points), to: screen.area)
    }

    /// Something changed: it's stored and shown.
    private func changed() {
        // Shown.
        arrange()
        // Written in the order of the changes, since each write is short and here.
        do {
            // The whole list.
            try file.save(model.widgets)
        } catch {
            // The widgets stay until the app quits.
            context.logger.error("desktop widgets not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Windows

    /// Gives every widget its window, in its place.
    private func arrange() {
        // Only while running.
        guard windowToken != nil else { return }
        // Those that are gone.
        for (id, window) in windows where !model.widgets.contains(where: { $0.id == id }) {
            // Closed.
            window.close()
            // Forgotten.
            windows[id] = nil
        }
        // Each widget.
        for widget in model.widgets {
            // Without a display there's nothing to show.
            guard let screen = home(of: widget) else { continue }
            // Its window, or a new one.
            let window = windows[widget.id] ?? makeWindow(widget)
            // Known.
            windows[widget.id] = window
            // How it is now.
            window.model.change(to: widget)
            // Where it is now.
            window.place(DesktopWidgetsLayout.global(frame(of: widget, on: screen), on: screen.frame))
        }
        // The Mac may be locked.
        updateAwake()
    }

    /// Makes a window.
    /// - Parameter widget: Its widget.
    private func makeWindow(_ widget: DesktopWidget) -> DesktopWidgetWindow {
        // Its own state.
        let model = DesktopWidgetModel(widget: widget, glances: context.glances, settings: context.settings)
        // Its window.
        return DesktopWidgetWindow(model: model, settings: context.settings, actions: self) { [weak self] window in
            // Moved by the user.
            self?.moved(window)
        }
    }

    /// Tells the windows whether somebody could look at them.
    private func updateAwake() {
        // The lock.
        let lock = context.screenLock
        // Unlocked and bright.
        let isAwake = !lock.isLocked && !lock.isDisplayAsleep && !lock.isSaverOn
        // Each.
        for window in windows.values { window.setAwake(isAwake) }
    }

    /// Closes every window.
    private func closeAll() {
        // Each.
        for window in windows.values { window.close() }
        // Forgotten.
        windows = [:]
    }
}
