// AppKit provides screens and the clipboard.
import AppKit
// NotchKit provides the feature protocol and the lock screen windows.
import NotchKit
// SwiftUI provides the preview.
import SwiftUI

/// LOCK-03 and LOCK-04: widgets and lyrics on the lock screen, between macOS's clock and its password
/// field.
///
/// Nothing exists while the Mac is unlocked: the windows are made when it locks and closed when it's
/// unlocked, when its display sleeps and while a screen saver runs.
@MainActor
final class LockWidgetsFeature: Feature {
    /// The identifier.
    static let id: FeatureID = "lockWidgets"
    /// Its place in Settings.
    static let group: FeatureGroup = .lockScreen
    /// The name.
    static var displayName: String {
        // Localized.
        String(localized: "Lock Screen Widgets", bundle: .texts)
    }
    /// What it does, in a sentence.
    static var summary: String {
        // Localized.
        String(
            localized: "Music, timers, events, weather and lyrics on the lock screen, under the clock.",
            bundle: .texts)
    }
    /// The one that runs, for the buttons on the settings page.
    private(set) static weak var running: LockWidgetsFeature?
    /// How long a preview stays if nobody closes it.
    static let previewLength: Duration = .seconds(20)

    /// What the app lends us.
    private let context: FeatureContext
    /// The windows and everything that belongs to them, while they're up.
    private var tokens: [ResourceLedger.Token] = []
    /// Whether what's up is the preview.
    private(set) var isPreviewing = false
    /// Ends the preview.
    private let previewAlarm = DeadlineAlarm()
    /// What happened the last time the Mac was locked, for the report.
    private(set) var lastShowing: LockWidgetsReport.Showing?

    /// Whether anything is up.
    var isShowing: Bool {
        // The windows are.
        !tokens.isEmpty
    }

    /// Creates the feature.
    /// - Parameter context: What the app lends us.
    init(context: FeatureContext) {
        // Kept.
        self.context = context
    }

    /// Follows the lock.
    func start() async throws {
        // For the settings page.
        Self.running = self
        // Locked, unlocked, asleep, awake, screen saver.
        context.resources.own(context.screenLock.follow { [weak self] _ in self?.update() })
        // Another screen, or another size.
        context.resources.observe(NSApplication.didChangeScreenParametersNotification, in: .default) { [weak self] in
            // Placed anew.
            self?.rebuild()
        }
        // Settings that decide which windows and which data there are. The rest is read by the views.
        context.onSettingChange(LockWidgetsSettings.cards) { [weak self] _ in self?.rebuild() }
        // The cover.
        context.onSettingChange(LockWidgetsSettings.artwork) { [weak self] _ in self?.rebuild() }
        // The words.
        context.onSettingChange(LockWidgetsSettings.lyrics) { [weak self] _ in self?.rebuild() }
        // For the palette.
        context.addCommands { [weak self] in
            // Two.
            [
                IslandCommand(
                    id: "lockWidgets.preview", title: String(localized: "Preview Lock Screen Widgets", bundle: .texts),
                    systemImage: "eye", keywords: ["lock", "widgets", "lyrics"]
                ) { self?.preview() },
                IslandCommand(
                    id: "lockWidgets.report", title: String(localized: "Copy Lock Screen Report", bundle: .texts),
                    systemImage: "doc.on.clipboard", keywords: ["lock", "debug"]
                ) { Task { await self?.copyReport() } },
            ]
        }
        // It may be locked already.
        update()
        // Note the start.
        context.logger.info("lock widgets started")
    }

    /// Closes everything.
    func stop() async {
        // The preview's end.
        previewAlarm.cancel()
        // The windows and the subscriptions.
        context.resources.releaseAll()
        // Forgotten.
        tokens = []
        // No preview.
        isPreviewing = false
        // Not running.
        if Self.running === self { Self.running = nil }
        // Note the stop.
        context.logger.info("lock widgets stopped")
    }

    /// Shows or hides the widgets, whichever the lock asks for.
    private func update() {
        // The real thing replaces a preview.
        if context.screenLock.isLocked, isPreviewing { endPreview() }
        // Locked, with a display that's on and shows the lock screen.
        let isWanted =
            context.screenLock.isLocked && !context.screenLock.isDisplayAsleep && !context.screenLock.isSaverOn
        // Put them up.
        if isWanted, !isShowing { show() }
        // Or take them away; a preview has its own end.
        if !isWanted, isShowing, !isPreviewing { hide() }
    }

    /// Closes the windows and opens them again, if there are any.
    private func rebuild() {
        // Nothing to change.
        guard isShowing else { return }
        // Which of the two it was.
        let wasPreview = isPreviewing
        // Away.
        hide()
        // And back.
        show(isPreview: wasPreview)
    }

    /// Shows what the lock screen would look like, without locking.
    func preview() {
        // Not over the real one, and only one.
        guard !context.screenLock.isLocked, !isShowing else { return }
        // Up.
        show(isPreview: true)
        // Not forever.
        previewAlarm.arm(at: .now + Self.previewLength) { [weak self] in self?.endPreview() }
    }

    /// Closes the preview.
    func endPreview() {
        // Only a preview.
        guard isPreviewing else { return }
        // No more waiting.
        previewAlarm.cancel()
        // Away.
        hide()
    }

    /// Opens the windows on the main screen.
    /// - Parameter isPreview: Whether it's only the preview.
    private func show(isPreview: Bool = false) {
        // The screen with the clock and the password field.
        guard let screen = NSScreen.screens.first else { return }
        // Where things go on it.
        let geometry = LockWidgetsGeometry(screen: screen.frame.size)
        // Under the clock and above the password field, in the coordinates of all screens.
        let area = geometry.area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        // The settings.
        let settings = context.settings
        // What features offer.
        let glances = context.glances
        // Which of the two.
        isPreviewing = isPreview
        // The windows, from the back to the front.
        var windows: [LockScreenWindow] = []
        // The preview's own background, clock and way out.
        if isPreview {
            // Over the whole screen; a click closes it.
            windows.append(
                window(screen.frame, takesClicks: true, LockPreviewBackdrop { [weak self] in self?.endPreview() }))
        }
        // The cover.
        let artwork = settings[LockWidgetsSettings.artwork]
        // Only when it's wanted; it never takes a click.
        if artwork != .off {
            // Behind the widgets.
            windows.append(window(area, takesClicks: false, LockArtworkView(glances: glances, style: artwork)))
        }
        // The widgets. Only the player's buttons take clicks: everything else in this window is clear or
        // far from the password field.
        windows.append(
            window(
                area, takesClicks: true,
                LockWidgetsView(glances: glances, settings: settings, geometry: geometry, isPreview: isPreview)))
        // Features that load on demand should load.
        tokens = [context.resources.own(glances.watch(watchedKinds()))]
        // And look up the words, if they're wanted.
        if settings[LockWidgetsSettings.lyrics] { tokens.append(context.resources.own(glances.requestLyrics())) }
        // Each window.
        for window in windows {
            // Closed with the feature.
            tokens.append(context.resources.own(window))
            // Over the lock screen, or over everything else.
            if isPreview { window.showPreview() } else { window.showAboveLock() }
        }
        // For the report.
        if !isPreview { lastShowing = LockWidgetsReport.Showing(shown: Date(), windows: windows.count) }
        // Note it.
        context.logger.info("lock widgets shown, \(windows.count) windows, preview \(isPreview)")
    }

    /// The kinds of data that are on screen.
    private func watchedKinds() -> Set<GlanceKind> {
        // The cards.
        var kinds = Set(LockWidgetsSettings.shownCards(in: context.settings))
        // The settings.
        let settings = context.settings
        // The line under the clock needs the weather for two of its parts.
        if settings[LockWidgetsSettings.glanceWeather] || settings[LockWidgetsSettings.glanceSun] {
            // Fetched.
            kinds.insert(.weather)
        }
        // And events for the third.
        if settings[LockWidgetsSettings.glanceEvent] { kinds.insert(.events) }
        // The lyrics and the cover need the player.
        if settings[LockWidgetsSettings.lyrics] || settings[LockWidgetsSettings.artwork] != .off {
            // Followed.
            kinds.insert(.music)
        }
        // All of them.
        return kinds
    }

    /// Makes one window.
    /// - Parameters:
    ///   - frame: Where it is.
    ///   - takesClicks: Whether anything in it can be clicked.
    ///   - content: What's in it.
    private func window(_ frame: CGRect, takesClicks: Bool, _ content: some View) -> LockScreenWindow {
        // Not shown yet.
        LockScreenWindow(
            frame: frame, takesClicks: takesClicks, screenLock: context.screenLock, settings: context.settings,
            content: AnyView(content))
    }

    /// Closes the windows and stops everything that belongs to them.
    private func hide() {
        // Newest first.
        for token in tokens.reversed() { context.resources.release(token) }
        // None left.
        tokens = []
        // Neither.
        isPreviewing = false
    }

    /// Puts the report on the clipboard.
    func copyReport() async {
        // Whether the lock screen can be reached.
        let availability = await context.screenLock.spaceAvailability()
        // Written.
        let text = LockWidgetsReport.text(
            settings: context.settings, glances: context.glances, availability: availability,
            screens: NSScreen.screens.map(\.frame.size), last: lastShowing)
        // Copied.
        NSPasteboard.general.clearContents()
        // As text.
        NSPasteboard.general.setString(text, forType: .string)
        // Said.
        context.showPopup(
            IslandPopup(
                systemImage: "doc.on.clipboard", title: String(localized: "Report copied", bundle: .texts),
                duration: 2.5))
    }
}

/// What's behind the preview: a dark screen with a clock where macOS draws its own, and a hint.
private struct LockPreviewBackdrop: View {
    /// Closes the preview.
    let close: @MainActor () -> Void

    /// Dark, with a clock, and a stand-in for the password field.
    var body: some View {
        // In proportion to the screen.
        GeometryReader { proxy in
            // Dark enough to judge the widgets.
            Rectangle().fill(
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.2, blue: 0.34), Color(red: 0.36, green: 0.27, blue: 0.4)],
                    startPoint: .top, endPoint: .bottom)
            )
            // The clock.
            .overlay(alignment: .top) {
                // The date above the time.
                VStack(spacing: 0) {
                    // The date.
                    Text(Date(), format: .dateTime.weekday(.wide).month().day())
                        // Small.
                        .font(.system(size: 20, weight: .medium))
                    // The time.
                    Text(Date(), format: .dateTime.hour().minute())
                        // Large.
                        .font(.system(size: proxy.size.height * 0.11, weight: .semibold, design: .rounded))
                }
                // Where macOS has it.
                .padding(.top, proxy.size.height * 0.09)
            }
            // The password field's place, and the way out.
            .overlay(alignment: .bottom) {
                // The picture above the field.
                VStack(spacing: 10) {
                    // The picture.
                    Circle().fill(.white.opacity(0.25)).frame(width: 52, height: 52)
                    // The field.
                    Capsule().fill(.white.opacity(0.2)).frame(width: 180, height: 30)
                    // How to get out.
                    Text("Preview. Click anywhere to close.", bundle: .texts).font(.system(size: 13, weight: .medium))
                }
                // Where macOS has it.
                .padding(.bottom, proxy.size.height * 0.05)
            }
        }
        // White on dark.
        .foregroundStyle(.white)
        // Anywhere.
        .contentShape(Rectangle()).onTapGesture { close() }
        // For VoiceOver.
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}
