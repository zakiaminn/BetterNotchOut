import AppKit
import NotchKit
import Observation
import SwiftUI

/// The keystroke display's settings.
enum KeystrokesSettings {
    /// Show only combinations with ⌘, ⌃ or ⌥.
    static let shortcutsOnly = SettingKey<Bool>("keystrokes.shortcutsOnly", default: false)
    /// "small", "medium" or "large".
    static let size = SettingKey<String>("keystrokes.size", default: "medium")
    /// "bottom" or "top".
    static let position = SettingKey<String>("keystrokes.position", default: "bottom")
    /// Seconds the keys stay after the last press.
    static let hold = SettingKey<Double>("keystrokes.hold", default: 1.5)
}

/// One cap on screen.
struct ShownStroke: Identifiable, Equatable {
    /// Its identity.
    let id: Int
    /// Its text.
    var label: String
    /// Text or key.
    let kind: Stroke.Kind
    /// How many times in a row it was pressed.
    var count: Int
}

/// The caps on screen.
@MainActor
@Observable
final class KeystrokesModel {
    /// The most caps shown at once.
    static let maxStrokes = 6
    /// The most characters a typing cap keeps.
    static let maxText = 24
    /// Presses closer than this join or count up.
    static let joinWindow: TimeInterval = 1.2

    /// Whether the display is on.
    var isShowing = false
    /// The caps, oldest first.
    private(set) var strokes: [ShownStroke] = []
    /// When the last press came.
    private var lastPress = Date.distantPast
    /// The next cap's identity.
    private var nextID = 0

    /// Adds a press.
    /// - Parameters:
    ///   - stroke: What it shows as.
    ///   - date: When.
    func add(_ stroke: Stroke, at date: Date) {
        // Close to the last one.
        let recent = date.timeIntervalSince(lastPress) < Self.joinWindow
        // Remembered.
        lastPress = date
        // Typing continues the last typing cap.
        if recent, stroke.kind == .text, let last = strokes.last, last.kind == .text {
            // Appended, keeping the end.
            let joined = strokes[strokes.count - 1].label + stroke.label
            // Trimmed from the front.
            strokes[strokes.count - 1].label =
                joined.count > Self.maxText ? "…" + joined.suffix(Self.maxText - 1) : joined
            // Done.
            return
        }
        // The same key again counts up.
        if recent, stroke.kind == .key, let last = strokes.last, last.kind == .key, last.label == stroke.label {
            // One more.
            strokes[strokes.count - 1].count += 1
            // Done.
            return
        }
        // A new cap.
        strokes.append(ShownStroke(id: nextID, label: stroke.label, kind: stroke.kind, count: 1))
        // Next identity.
        nextID += 1
        // Old ones drop off.
        if strokes.count > Self.maxStrokes { strokes.removeFirst(strokes.count - Self.maxStrokes) }
    }

    /// Clears the caps.
    func clear() {
        // None.
        strokes = []
    }
}

/// What the keystroke display needs from the outside world.
struct KeystrokesEnvironment {
    /// The event tap.
    var tapCenter: EventTapCenter
    /// The character a key types.
    var translate: @MainActor (Int64, Bool) -> String?
    /// The time.
    var now: @MainActor () -> Date
    /// Whether to put real windows on screen (tests don't).
    var showsWindows: Bool

    /// The real world.
    @MainActor static var live: KeystrokesEnvironment {
        // Each piece.
        KeystrokesEnvironment(
            tapCenter: .shared, translate: { KeyNames.layoutCharacter(keyCode: $0, shift: $1) }, now: { Date() },
            showsWindows: true)
    }
}

/// Shows the keys you press as keycaps on screen, for demos and recordings (PRES-03). Keys are only
/// drawn, never stored or logged, and nothing listens while the display is off.
@MainActor
final class KeystrokesFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "keystrokes"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// Seeing key presses needs Input Monitoring.
    static var requiredPermissions: Set<Permission> {
        // The listen-only tap needs it.
        [.inputMonitoring]
    }
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Keystroke Display", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Shows the keys you press as keycaps, for demos and recordings.", bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .onOff("keystrokes.toggle")
    /// Turns the display on or off.
    static let toggleShortcut = FeatureShortcut(id, "toggleKeystrokes")

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    private let environment: KeystrokesEnvironment
    /// The caps.
    let model = KeystrokesModel()
    /// The tap subscription, while on.
    private var tapToken: ResourceLedger.Token?
    /// The overlay, while on.
    private var panel: NSPanel?
    /// Clears the caps after a pause.
    private var clearTask: Task<Void, Never>?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // The live environment.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: KeystrokesEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Adds the header button and the shortcut; the display starts off.
    func start() async throws {
        // On or off from the header.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "keystrokes.toggle", title: String(localized: "Show Keystrokes", bundle: .texts),
                systemImage: "keyboard", activeSystemImage: "keyboard.fill",
                isActive: { [model] _ in model.isShowing }
            ) { [weak self] _ in self?.toggle() })
        // The shortcut.
        context.onShortcut(Self.toggleShortcut) { [weak self] in self?.toggle() }
        // The look follows settings.
        for key in [KeystrokesSettings.size, KeystrokesSettings.position] {
            // Re-placed.
            context.onSettingChange(key) { [weak self] _ in self?.relayout() }
        }
        // Note it.
        context.logger.info("keystroke display ready")
    }

    /// Turns the display off and releases everything.
    func stop() async {
        // Off.
        hide()
        // Button, shortcut and observers.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("keystroke display stopped")
    }

    /// Turns the display on or off.
    func toggle() {
        // Flip.
        model.isShowing ? hide() : show()
    }

    /// Starts listening and shows the overlay.
    func show() {
        // Not twice.
        guard !model.isShowing else { return }
        // On.
        model.isShowing = true
        // Key presses only (no characters are copied on the tap's thread).
        tapToken = context.listen(to: TapEventMask([.keyDown]), center: environment.tapCenter) { [weak self] event in
            // Repeats show once.
            guard !event.isRepeat else { return .pass }
            // What the main actor needs.
            let press = KeyPress(keyCode: event.keyCode, flags: event.flags)
            // Shown on the main actor.
            Task { @MainActor [weak self] in self?.pressed(press) }
            // Never changed.
            return .pass
        }
        // The overlay.
        if environment.showsWindows {
            // A click-through window.
            let panel = KeystrokesPanel(model: model)
            // Kept.
            self.panel = panel
            // Placed.
            relayout()
            // Shown.
            panel.orderFrontRegardless()
        }
        // A missing permission shows up here.
        if let failure = environment.tapCenter.failure {
            // Said once.
            context.showPopup(
                IslandPopup(
                    systemImage: "keyboard.badge.exclamationmark",
                    title: failure == .needsInputMonitoring
                        ? String(localized: "Allow Input Monitoring to show keys", bundle: .texts)
                        : String(localized: "Keys can't be shown right now", bundle: .texts),
                    duration: 3))
        }
    }

    /// Stops listening and removes the overlay.
    func hide() {
        // Off.
        model.isShowing = false
        // No more key presses.
        if let tapToken { context.resources.release(tapToken) }
        // Forgotten.
        tapToken = nil
        // No clearing pending.
        clearTask?.cancel()
        // Caps gone.
        model.clear()
        // The window goes.
        panel?.orderOut(nil)
        // Forgotten.
        panel = nil
    }

    /// Shows a press.
    /// - Parameter press: The press.
    func pressed(_ press: KeyPress) {
        // Only while on.
        guard model.isShowing else { return }
        // What it shows as.
        guard let stroke = KeyNames.stroke(for: press, translate: environment.translate) else { return }
        // Shortcuts only, if chosen.
        guard stroke.isShortcut || !context.settings.value(KeystrokesSettings.shortcutsOnly) else { return }
        // A new burst moves to the pointer's screen.
        if model.strokes.isEmpty { relayout() }
        // Shown.
        model.add(stroke, at: environment.now())
        // Cleared after a pause.
        scheduleClear()
    }

    /// Clears the caps once no key has come for a while.
    private func scheduleClear() {
        // The last wait is replaced.
        clearTask?.cancel()
        // How long.
        let hold = max(0.5, context.settings.value(KeystrokesSettings.hold))
        // Waits, then clears.
        clearTask = Task { [model] in
            // The pause.
            try? await Task.sleep(for: .seconds(hold))
            // Still wanted.
            guard !Task.isCancelled else { return }
            // Cleared.
            model.clear()
        }
    }

    /// Places the overlay on the screen with the pointer.
    private func relayout() {
        // Only while shown.
        guard let panel = panel as? KeystrokesPanel else { return }
        // The current look.
        panel.place(fontSize: fontSize, atTop: context.settings.value(KeystrokesSettings.position) == "top")
    }

    /// The caps' text size.
    var fontSize: CGFloat {
        // By name.
        switch context.settings.value(KeystrokesSettings.size) {
        // Small.
        case "small": 18
        // Large.
        case "large": 36
        // Medium.
        default: 26
        }
    }
}

/// A click-through window along the bottom or top of the screen that draws the caps.
@MainActor
final class KeystrokesPanel: NSPanel {
    /// The caps.
    private let model: KeystrokesModel

    /// Creates the window.
    /// - Parameter model: The caps.
    init(model: KeystrokesModel) {
        // Kept.
        self.model = model
        // Borderless and never active.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Above apps.
        level = .statusBar
        // On every Space and over full-screen apps.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Clicks go through.
        ignoresMouseEvents = true
        // See-through.
        backgroundColor = .clear
        // Not opaque.
        isOpaque = false
        // The caps draw their own shadow.
        hasShadow = false
        // Not released by closing.
        isReleasedWhenClosed = false
    }

    /// Never takes keys.
    override var canBecomeKey: Bool { false }
    /// Never becomes main.
    override var canBecomeMain: Bool { false }

    /// Sizes and places the window, and redraws the caps at the given size.
    /// - Parameters:
    ///   - fontSize: The caps' text size.
    ///   - atTop: Along the top instead of the bottom.
    func place(fontSize: CGFloat, atTop: Bool) {
        // The screen with the pointer.
        let pointer = NSEvent.mouseLocation
        // Found, or the main one.
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main
        else { return }
        // Its usable area.
        let area = screen.visibleFrame
        // Wide enough for a row of caps.
        let width = min(area.width - 40, fontSize * 34)
        // Tall enough for one row.
        let height = fontSize * 2.6
        // Centered, a little in from the edge.
        let origin = NSPoint(x: area.midX - width / 2, y: atTop ? area.maxY - height - 50 : area.minY + 70)
        // Placed.
        setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: false)
        // The caps.
        contentView = NSHostingView(rootView: KeycapRow(model: model, fontSize: fontSize))
    }
}
