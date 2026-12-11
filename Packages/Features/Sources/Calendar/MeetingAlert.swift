// AppKit provides the full-screen panels.
import AppKit
// NotchKit provides the resource ledger and settings.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the alert's content.
import SwiftUI

/// A borderless panel over one whole display that takes Esc without activating the app.
final class MeetingAlertPanel: NSPanel {
    /// Runs on Esc.
    var onCancel: (() -> Void)?

    /// May take the keyboard, so Esc and Return work.
    override var canBecomeKey: Bool {
        // Yes.
        true
    }

    /// Never the main window.
    override var canBecomeMain: Bool {
        // It's an overlay.
        false
    }

    /// Esc dismisses.
    /// - Parameter sender: Unused.
    override func cancelOperation(_ sender: Any?) {
        // Hand it to the owner.
        onCancel?()
    }

    /// Keeps the frame exactly over the display, menu bar included.
    /// - Parameters:
    ///   - frameRect: The asked-for frame.
    ///   - screen: The screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // As asked.
        frameRect
    }
}

/// The full-screen meeting alert: one panel per display, with Join and Dismiss (CAL-05).
@MainActor
final class MeetingAlertController {
    /// Owns the panels, so stopping the feature closes them.
    private let resources: ResourceLedger
    /// Typed preferences, for capture privacy.
    private let settings: SettingsStore
    /// The panels showing, one per display.
    private var panels: [MeetingAlertPanel] = []
    /// Their ledger tokens.
    private var tokens: [ResourceLedger.Token] = []
    /// The event showing, to rebuild on display changes.
    private(set) var event: CalendarEvent?
    /// Whether the showing alert is a preview from Settings.
    private var isPreview = false
    /// What Join and Dismiss do for the showing event; the flag says whether it was joined.
    private var onFinish: ((CalendarEvent, Bool) -> Void)?

    /// Creates the controller; nothing shows until `show`.
    /// - Parameters:
    ///   - resources: The feature's ledger.
    ///   - settings: Typed preferences.
    init(resources: ResourceLedger, settings: SettingsStore) {
        // Keep the ledger.
        self.resources = resources
        // Keep the settings.
        self.settings = settings
    }

    /// Whether an alert is up.
    var isShowing: Bool {
        // Any panel.
        !panels.isEmpty
    }

    /// Takes over every display with an event.
    /// - Parameters:
    ///   - event: The event.
    ///   - isPreview: Whether it's a preview from Settings (marked as such).
    ///   - onFinish: Runs once when the alert is joined (true) or dismissed (false); never for previews.
    func show(_ event: CalendarEvent, isPreview: Bool = false, onFinish: @escaping (CalendarEvent, Bool) -> Void) {
        // Replace any alert already up.
        closePanels()
        // Remember it.
        self.event = event
        // And how it came.
        self.isPreview = isPreview
        // And what to do after.
        self.onFinish = onFinish
        // Build the panels.
        buildPanels()
    }

    /// Rebuilds the panels after displays change, so every display is covered.
    func displaysChanged() {
        // Nothing up.
        guard isShowing else { return }
        // Close the old ones.
        closePanels()
        // And cover the displays as they are now.
        buildPanels()
    }

    /// Takes the alert down without calling back (the feature stopped or the event ended).
    func hide() {
        // Close everything.
        closePanels()
        // Forget the event.
        event = nil
        // And the callback.
        onFinish = nil
        // Not a preview any more.
        isPreview = false
    }

    /// One panel per display; the one under the pointer takes the keyboard.
    private func buildPanels() {
        // The event to show.
        guard let event else { return }
        // Where the pointer is.
        let pointer = NSEvent.mouseLocation
        // Hidden from screen sharing when the user hides the island from captures.
        let hidden = settings[BehaviorSettings.capturePrivacy] != .visible
        // Each display.
        for screen in NSScreen.screens {
            // A borderless panel over the whole display.
            let panel = MeetingAlertPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            // Above full-screen apps and the menu bar.
            panel.level = .screenSaver
            // On every Space, over full-screen apps, skipped by ⌘`.
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            // The content draws its own dimmed background.
            panel.backgroundColor = .clear
            // Translucent.
            panel.isOpaque = false
            // No shadow on a full-screen sheet.
            panel.hasShadow = false
            // Stays up while other apps are in front.
            panel.hidesOnDeactivate = false
            // The owner closes it.
            panel.isReleasedWhenClosed = false
            // Captures follow the user's choice.
            panel.sharingType = hidden ? .none : .readOnly
            // Esc dismisses.
            panel.onCancel = { [weak self] in
                // Dismiss.
                self?.finish(join: false)
            }
            // The content.
            panel.contentView = NSHostingView(
                rootView: MeetingAlertView(
                    event: event, isPreview: isPreview,
                    onJoin: { [weak self] in
                        // Join.
                        self?.finish(join: true)
                    },
                    onDismiss: { [weak self] in
                        // Dismiss.
                        self?.finish(join: false)
                    }
                )
                // The island's look.
                .environment(\.islandTheme, IslandTheme.standard))
            // Exactly over the display.
            panel.setFrame(screen.frame, display: false)
            // Up without activating the app.
            panel.orderFrontRegardless()
            // The display with the pointer takes the keyboard, for Return and Esc.
            if screen.frame.contains(pointer) { panel.makeKey() }
            // Keep it.
            panels.append(panel)
            // Closed when the feature stops.
            tokens.append(resources.own(panel))
        }
    }

    /// Joins or dismisses, then takes the alert down.
    /// - Parameter join: Whether to open the meeting.
    private func finish(join: Bool) {
        // The event showing.
        guard let event else { return }
        // Whether it's a preview (forgotten by hide()).
        let preview = isPreview
        // Open the meeting first; a preview's sample link goes nowhere.
        if join && !preview { CalendarActions.join(event) }
        // The callback, once.
        let callback = onFinish
        // Take it down.
        hide()
        // Tell the owner (previews have nothing to remember).
        if !preview { callback?(event, join) }
    }

    /// Closes every panel.
    private func closePanels() {
        // Releasing a token closes its panel.
        for token in tokens { resources.release(token) }
        // Forget them.
        tokens = []
        // And the panels.
        panels = []
    }
}

/// What the alert shows on each display.
struct MeetingAlertView: View {
    /// The event.
    let event: CalendarEvent
    /// Whether it's a preview.
    let isPreview: Bool
    /// Joins.
    let onJoin: () -> Void
    /// Dismisses.
    let onDismiss: () -> Void
    /// Whether Reduce Motion is on.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the content has appeared, for the entrance.
    @State private var appeared = false

    /// The dimmed screen and the centered card.
    var body: some View {
        // Backdrop, content.
        ZStack {
            // A blur of what's behind, darkened.
            Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.55)).ignoresSafeArea()
            // The content.
            VStack(spacing: 14) {
                // A preview says so.
                if isPreview {
                    // The label.
                    Text("Preview", bundle: .module)
                        // Small caps.
                        .font(.system(size: 12, weight: .semibold))
                        // Dimmed.
                        .foregroundStyle(.white.opacity(0.6))
                        // In a capsule.
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        // Faint.
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                // Calendar and countdown, redrawn each minute.
                TimelineView(.everyMinute) { timeline in
                    // Dot, calendar, countdown.
                    HStack(spacing: 8) {
                        // The calendar's color.
                        Circle()
                            // Its color.
                            .fill(CalendarColor.color(event.colorHex, fallback: .accentColor))
                            // Small.
                            .frame(width: 10, height: 10)
                        // "Work · starts in 1 min".
                        Text(
                            "\(event.calendarTitle) · \(CalendarFormatting.countdown(to: event, now: timeline.date))"
                        )
                        // Medium.
                        .font(.system(size: 16, weight: .medium))
                        // Dimmed white.
                        .foregroundStyle(.white.opacity(0.75))
                    }
                }
                // The title, large.
                Text(event.title)
                    // Very large.
                    .font(.system(size: 40, weight: .bold))
                    // White.
                    .foregroundStyle(.white)
                    // Centered.
                    .multilineTextAlignment(.center)
                    // Two lines at most.
                    .lineLimit(2)
                // The time and place.
                Text(details)
                    // Medium.
                    .font(.system(size: 17))
                    // Dimmed.
                    .foregroundStyle(.white.opacity(0.7))
                // The buttons.
                HStack(spacing: 12) {
                    // Dismiss; Esc too.
                    Button(action: onDismiss) {
                        // The word.
                        Text("Dismiss", bundle: .module).frame(minWidth: 110)
                    }
                    // Esc.
                    .keyboardShortcut(.cancelAction)
                    // Join, when there's a link; Return too.
                    if let link = event.meetingLink {
                        // The button.
                        Button(action: onJoin) {
                            // "Join on Zoom".
                            Label {
                                // The words.
                                Text("Join on \(link.service.displayName)", bundle: .module)
                            } icon: {
                                // A camera.
                                Image(systemName: "video.fill")
                            }
                            // Wide.
                            .frame(minWidth: 160)
                        }
                        // Return.
                        .keyboardShortcut(.defaultAction)
                        // Green.
                        .tint(.green)
                    }
                }
                // Big buttons.
                .controlSize(.extraLarge)
                // Filled.
                .buttonStyle(.borderedProminent)
                // Room above.
                .padding(.top, 10)
            }
            // Not wider than a readable line.
            .frame(maxWidth: 640)
            // Rises in, unless motion is reduced.
            .scaleEffect(appeared || reduceMotion ? 1 : 0.96)
            // Fades in.
            .opacity(appeared ? 1 : 0)
        }
        // Dark appearance for the controls.
        .environment(\.colorScheme, .dark)
        // The entrance.
        .onAppear {
            // A short spring, or a plain fade with Reduce Motion.
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.15)) {
                // Show.
                appeared = true
            }
        }
    }

    /// "10:00 – 10:30 · Room 4".
    private var details: String {
        // The time.
        let time = CalendarFormatting.timeRange(of: event)
        // With the place, when it isn't just the link.
        if let location = event.location, !location.isEmpty, !location.hasPrefix("http") {
            // Both.
            return "\(time) · \(location)"
        }
        // The time alone.
        return time
    }
}
