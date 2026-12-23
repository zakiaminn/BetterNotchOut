// AppKit provides the window.
import AppKit
// NotchKit provides the glances and settings.
import NotchKit
// NotchUI provides the plate.
import NotchUI
// Observation publishes the state to the view.
import Observation
// SwiftUI provides the views.
import SwiftUI

/// What one widget knows about itself.
@MainActor
@Observable
final class DesktopWidgetModel {
    /// The widget.
    var widget: DesktopWidget
    /// Whether anything of it can be seen. While it can't, it reads nothing, draws nothing and waits for
    /// nothing.
    private(set) var isVisible = false
    /// What it showed last. That stays while it's covered, so there's no flicker when it comes back.
    private(set) var frozen = DesktopWidgetData()
    /// The photo.
    private(set) var photo: CGImage?
    /// Whether the photo or the folder is gone.
    private(set) var photoIsMissing = false
    /// How many photos the user skipped.
    private var skipped = 0

    /// Where the data is.
    @ObservationIgnored let glances: GlanceCenter
    /// The settings.
    @ObservationIgnored let settings: SettingsStore
    /// Tells the features that somebody is looking.
    @ObservationIgnored private var watch: [ChangeSubscription] = []
    /// Shows the next photo.
    @ObservationIgnored private var photos: Task<Void, Never>?

    /// Creates the model. It isn't visible yet.
    /// - Parameters:
    ///   - widget: The widget.
    ///   - glances: Where the data is.
    ///   - settings: The settings.
    init(widget: DesktopWidget, glances: GlanceCenter, settings: SettingsStore) {
        // Kept.
        self.widget = widget
        // Kept.
        self.glances = glances
        // Kept.
        self.settings = settings
    }

    /// What to show.
    var data: DesktopWidgetData {
        // Fresh, or the last there was. Only reading fresh data makes the view follow it.
        isVisible ? DesktopWidgetData(widget.kind, from: glances) : frozen
    }

    /// The widget came into view or was covered.
    /// - Parameter visible: Which of the two.
    func setVisible(_ visible: Bool) {
        // Nothing new.
        guard visible != isVisible else { return }
        // The last look.
        if !visible { frozen = DesktopWidgetData(widget.kind, from: glances) }
        // Changed.
        isVisible = visible
        // Somebody looks, or nobody.
        follow()
    }

    /// Something about the widget changed.
    /// - Parameter widget: How it is now.
    func change(to widget: DesktopWidget) {
        // Nothing new.
        guard widget != self.widget else { return }
        // Whether other pictures are needed.
        let needsPhoto = widget.photo != self.widget.photo || widget.size != self.widget.size
        // Changed.
        self.widget = widget
        // Another picture.
        if needsPhoto { restartPhotos() }
    }

    /// The lyric setting changed.
    func settingsChanged() {
        // Followed anew.
        follow()
    }

    /// The next photo of the folder.
    func nextPhoto() {
        // One further.
        skipped += 1
        // Shown.
        restartPhotos()
    }

    /// Tells the features behind the widget whether somebody is looking.
    private func follow() {
        // Not as before.
        for subscription in watch { subscription.cancel() }
        // Forgotten.
        watch = []
        // Nobody looks.
        guard isVisible else {
            // No more photos.
            photos?.cancel()
            // Forgotten.
            photos = nil
            // Done.
            return
        }
        // Somebody does.
        if !widget.kind.glances.isEmpty { watch.append(glances.watch(widget.kind.glances)) }
        // The lyrics have to be looked up.
        if widget.kind == .music, settings[DesktopWidgetsSettings.lyrics] { watch.append(glances.requestLyrics()) }
        // The photo may be due.
        restartPhotos()
    }

    /// Shows the photo of the moment, and the next one when it's time.
    private func restartPhotos() {
        // Not as before.
        photos?.cancel()
        // Only for photos, and only if somebody looks.
        guard widget.kind == .photo, isVisible, let path = widget.photo else {
            photos = nil
            return
        }
        // The time between two.
        let pace = settings[DesktopWidgetsSettings.photoPace].seconds
        // Two pixels for a point.
        let pixels = Int(max(widget.size.points.width, widget.size.points.height) * 2)
        // How many were skipped.
        let skipped = skipped
        // As long as somebody looks.
        photos = Task { [weak self] in
            // Again and again.
            while !Task.isCancelled {
                // Read away from the main thread.
                let (image, count) = await Task.detached(priority: .utility) { () -> (CGImage?, Int) in
                    // Those there are now.
                    let files = DesktopPhoto.files(at: path)
                    // The one of the moment.
                    guard let index = DesktopPhoto.index(of: files.count, at: Date(), pace: pace, skipped: skipped)
                    else { return (nil, 0) }
                    // Made small.
                    return (DesktopPhoto.image(at: files[index], pixels: pixels), files.count)
                }.value
                // Covered meanwhile.
                guard !Task.isCancelled, let self else { return }
                // Shown. A picture that can't be read leaves the last one.
                if image != nil || count == 0 { photo = image }
                // Said, if there's nothing.
                photoIsMissing = count == 0
                // One picture never changes.
                guard count > 1 else { return }
                // Until the next one.
                let wait = pace - Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: pace)
                // Not to the second.
                try? await Task.sleep(for: .seconds(wait + 0.5), tolerance: .seconds(max(2, pace / 10)))
            }
        }
    }

    /// Nothing follows it any more.
    func end() {
        // As if it was covered.
        setVisible(false)
    }
}

/// What the menu of a widget can do.
@MainActor
protocol DesktopWidgetActions: AnyObject {
    /// Changes a widget's size.
    func resize(_ id: UUID, to size: DesktopWidgetSize)
    /// Takes a widget away.
    func remove(_ id: UUID)
    /// Lets the user choose a photo or a folder.
    func choosePhoto(for id: UUID)
}

/// A widget with its plate and its menu.
struct DesktopWidgetView: View {
    /// The widget.
    let model: DesktopWidgetModel
    /// The settings.
    let settings: SettingsStore
    /// What the menu does.
    weak var actions: (any DesktopWidgetActions)?

    /// The widget.
    var body: some View {
        // Its size.
        let size = model.widget.size
        // The content.
        content(size)
            // White on the plate.
            .foregroundStyle(.white)
            // The photo fills everything.
            .padding(model.widget.kind == .photo && model.photo != nil ? 0 : 15)
            // The whole widget.
            .frame(width: size.points.width, height: size.points.height)
            // Rounded, also for a photo.
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            // Behind it.
            .widgetPlate(settings[DesktopWidgetsSettings.plate].style, cornerRadius: 22)
            // Also between the words.
            .contentShape(Rectangle())
            // Nothing ticks while it's covered.
            .environment(\.glancesAreLive, model.isVisible)
            // White text needs dark controls.
            .environment(\.colorScheme, .dark)
            // A right-click.
            .contextMenu { menu }
            // One group for VoiceOver.
            .accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: model.widget.kind.title))
    }

    /// What the widget shows.
    @ViewBuilder private func content(_ size: DesktopWidgetSize) -> some View {
        // Read once.
        let data = model.data
        // Each kind.
        switch model.widget.kind {
        // The time.
        case .clock: ClockWidgetView(size: size)
        // The month works without the feature.
        case .calendar: CalendarWidgetView(events: data.events, hasEvents: data.isOffered, size: size)
        // The photo.
        case .photo: photo(size)
        // Everything else needs its feature.
        case _ where !data.isOffered: note(Text("Turn on \(sourceName) in Settings", bundle: .module))
        // The cities.
        case .worldClock:
            // None chosen.
            if data.clocks.isEmpty {
                // Said.
                note(Text("Add cities to the World Clock", bundle: .module))
            } else {
                // The times.
                WorldClockWidgetView(clocks: data.clocks, size: size)
            }
        // The song.
        case .music:
            // Something plays, or could.
            if let music = data.music {
                // The player.
                MusicWidgetView(music: music, size: size, showsLyrics: settings[DesktopWidgetsSettings.lyrics])
            } else {
                // Silence.
                note(Text("Nothing is playing", bundle: .module))
            }
        // The weather.
        case .weather:
            // Known.
            if let weather = data.weather {
                // Now and later.
                WeatherWidgetView(weather: weather, size: size)
            } else {
                // Not yet.
                note(Text("No weather yet", bundle: .module))
            }
        // The sun.
        case .sun:
            // Known.
            if let weather = data.weather, !weather.sunrises.isEmpty || !weather.sunsets.isEmpty {
                // The arc.
                SunWidgetView(weather: weather, size: size)
            } else {
                // Not yet.
                note(Text("No weather yet", bundle: .module))
            }
        // The batteries.
        case .batteries:
            // At least one.
            if data.battery != nil || !data.devices.isEmpty {
                // The rings.
                BatteriesWidgetView(battery: data.battery, devices: data.devices, size: size)
            } else {
                // A desktop Mac without devices.
                note(Text("No batteries", bundle: .module))
            }
        // The meters.
        case .system:
            // Measured.
            if let system = data.system, !system.meters.isEmpty {
                // The rings.
                SystemWidgetView(system: system, size: size)
            } else {
                // In a moment.
                note(Text("Measuring…", bundle: .module))
            }
        }
    }

    /// The name of the feature a widget needs.
    private var sourceName: String {
        // The first one is the more important.
        switch model.widget.kind {
        // Its name is on the feature's switch.
        case .batteries: GlanceKind.battery.title
        // The weather knows about the sun.
        case .sun: GlanceKind.weather.title
        // The same name.
        default: model.widget.kind.title
        }
    }

    /// A photo that fills the widget, or a way to choose one.
    @ViewBuilder private func photo(_ size: DesktopWidgetSize) -> some View {
        // There's one.
        if let photo = model.photo {
            // Cut to the widget's shape.
            Image(decorative: photo, scale: 2).resizable().aspectRatio(contentMode: .fill)
                // Exactly the widget.
                .frame(width: size.points.width, height: size.points.height).clipped()
        } else {
            // What to do.
            VStack(spacing: 10) {
                // Gone, or never chosen.
                note(
                    model.photoIsMissing
                        ? Text("That photo isn't there any more", bundle: .module)
                        : Text("A photo, or a folder of them", bundle: .module))
                // Choose.
                Button(String(localized: "Choose…", bundle: .module)) { actions?.choosePhoto(for: model.widget.id) }
            }
        }
    }

    /// The kind's symbol over a few words.
    private func note(_ text: Text) -> some View {
        // On top of each other.
        VStack(spacing: 8) {
            // What it would be.
            Image(systemName: model.widget.kind.systemImage).font(.system(size: 24, weight: .medium))
                // The words say it.
                .accessibilityHidden(true)
            // Why it isn't.
            text.font(.system(size: 13, weight: .medium, design: .rounded)).multilineTextAlignment(.center)
        }
        // Quieter, in the middle.
        .foregroundStyle(.white.opacity(0.7)).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The menu of a right-click.
    @ViewBuilder private var menu: some View {
        // The size.
        Picker(
            String(localized: "Size", bundle: .module),
            selection: Binding(
                get: { model.widget.size }, set: { actions?.resize(model.widget.id, to: $0) })
        ) {
            // Those that fit the kind, from small to large.
            ForEach(DesktopWidgetSize.allCases.filter(model.widget.kind.sizes.contains)) { size in
                // By name.
                Text(verbatim: size.title).tag(size)
            }
        }
        // For photos only.
        if model.widget.kind == .photo {
            // Another one.
            Button(String(localized: "Choose Photo or Folder…", bundle: .module)) {
                // In a panel.
                actions?.choosePhoto(for: model.widget.id)
            }
            // The next one of a folder.
            Button(String(localized: "Next Photo", bundle: .module)) { model.nextPhoto() }
        }
        // Apart.
        Divider()
        // For all widgets.
        Toggle(
            String(localized: "Lock All Positions", bundle: .module),
            isOn: Binding(
                get: { settings[DesktopWidgetsSettings.isLocked] },
                set: { settings[DesktopWidgetsSettings.isLocked] = $0 }))
        // Away.
        Button(String(localized: "Remove Widget", bundle: .module), role: .destructive) {
            // Only this one.
            actions?.remove(model.widget.id)
        }
    }
}

/// The window of one widget: above the icons of the desktop and below every other window.
@MainActor
final class DesktopWidgetWindow: NSObject, NSWindowDelegate {
    /// The widget.
    let model: DesktopWidgetModel
    /// The window.
    let window: NSPanel
    /// Runs when the user has moved it, once it came to rest.
    private let onMove: @MainActor (DesktopWidgetWindow) -> Void
    /// Waits until a drag is over.
    private let moveAlarm = DeadlineAlarm()
    /// Whether we are the ones who move it.
    private var isPlacing = false
    /// Whether the Mac is unlocked with its displays on.
    private var isAwake = true
    /// Follows the setting for screenshots.
    private var privacy: ChangeSubscription?

    /// Creates the window. It isn't shown yet.
    /// - Parameters:
    ///   - model: The widget.
    ///   - settings: The settings.
    ///   - actions: What the menu does.
    ///   - onMove: Runs when the user has moved it.
    init(
        model: DesktopWidgetModel, settings: SettingsStore, actions: any DesktopWidgetActions,
        onMove: @escaping @MainActor (DesktopWidgetWindow) -> Void
    ) {
        // Kept.
        self.model = model
        // Kept.
        self.onMove = onMove
        // Without a frame, and clicking it leaves the front app in front.
        window = DesktopWidgetPanel(
            contentRect: CGRect(origin: .zero, size: model.widget.size.points),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Set up.
        super.init()
        // Right above the icons.
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        // On every Space, still while the windows move away, and never with the window shortcuts.
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        // The plate is the shape.
        window.isOpaque = false
        // Nothing around it.
        window.backgroundColor = .clear
        // The desktop is flat.
        window.hasShadow = false
        // Always there.
        window.hidesOnDeactivate = false
        // We keep it.
        window.isReleasedWhenClosed = false
        // Not in a list.
        window.isExcludedFromWindowsMenu = true
        // No zoom.
        window.animationBehavior = .none
        // The widget, which takes the first click.
        window.contentView = DesktopWidgetHostingView(
            rootView: DesktopWidgetView(model: model, settings: settings, actions: actions))
        // Covered and moved.
        window.delegate = self
        // As the user wants it.
        setLocked(settings[DesktopWidgetsSettings.isLocked])
        // Screenshots, now.
        window.sharingType = Self.sharing(settings)
        // And later.
        privacy = settings.onChange(of: BehaviorSettings.capturePrivacy) { [weak self] _ in
            // As the setting says.
            self?.window.sharingType = Self.sharing(settings)
        }
    }

    /// Whether screenshots show it.
    /// - Parameter settings: The settings.
    private static func sharing(_ settings: SettingsStore) -> NSWindow.SharingType {
        // The same setting as for the island.
        settings[BehaviorSettings.capturePrivacy] == .visible ? .readOnly : .none
    }

    /// Puts the window somewhere and shows it.
    /// - Parameter frame: Where, in AppKit's coordinates.
    func place(_ frame: CGRect) {
        // Not a drag.
        isPlacing = true
        // There.
        window.setFrame(frame, display: true)
        // Done.
        isPlacing = false
        // Shown, behind everything else.
        if !window.isVisible { window.orderFrontRegardless() }
        // Seen or not.
        updateVisibility()
    }

    /// Whether the user can move it.
    /// - Parameter locked: Whether it stays.
    func setLocked(_ locked: Bool) {
        // By any place that isn't a button.
        window.isMovableByWindowBackground = !locked
    }

    /// The Mac was locked, or its displays went off.
    /// - Parameter awake: Whether somebody could look.
    func setAwake(_ awake: Bool) {
        // Kept.
        isAwake = awake
        // Seen or not.
        updateVisibility()
    }

    /// Works out whether anything of it can be seen.
    private func updateVisibility() {
        // macOS says when the last corner is covered.
        model.setVisible(isAwake && window.isVisible && window.occlusionState.contains(.visible))
    }

    /// Other windows covered it, or went away.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        // Seen or not.
        updateVisibility()
    }

    /// It's being moved.
    func windowDidMove(_ notification: Notification) {
        // By us.
        guard !isPlacing else { return }
        // Wait until it rests. A held mouse button means that it doesn't yet.
        moveAlarm.arm(at: .now + .milliseconds(180)) { [weak self] in self?.rested() }
    }

    /// The drag may be over.
    private func rested() {
        // Still held.
        guard NSEvent.pressedMouseButtons & 1 == 0 else {
            // A little later.
            moveAlarm.arm(at: .now + .milliseconds(180)) { [weak self] in self?.rested() }
            // Not yet.
            return
        }
        // It rests.
        onMove(self)
    }

    /// Closes it.
    func close() {
        // Nothing is waited for.
        moveAlarm.cancel()
        // Nor followed.
        privacy?.cancel()
        // Nobody listens.
        window.delegate = nil
        // No more data.
        model.end()
        // Gone.
        window.orderOut(nil)
        // For good.
        window.close()
    }
}

/// A panel that never takes the keyboard and may go under the menu bar.
private final class DesktopWidgetPanel: NSPanel {
    /// Never.
    override var canBecomeKey: Bool { false }
    /// Never.
    override var canBecomeMain: Bool { false }

    /// Stays where it's put.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // As asked.
        frameRect
    }
}

/// Lets the first click work, since the window is never the key one.
private final class DesktopWidgetHostingView: NSHostingView<DesktopWidgetView> {
    /// Always.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // A button should do something the first time.
        true
    }
}
