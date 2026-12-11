// AppKit provides NSRunningApplication and NSWorkspace.
import AppKit
// NotchKit provides the Feature protocol, activities, tabs and settings rows.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the Now Playing adapter.
import SystemBridge

/// What's playing on the Mac, beside the notch (MUS-01), as a mini player on hover (MUS-02) and as
/// a full player tab (MUS-03), with synced lyrics when the user turns them on (MUS-04). Podcasts get
/// 15-second skips (MUS-10), the play button opens the chosen player (MUS-13), and call apps never
/// take over (MUS-15).
///
/// Reads Now Playing through the adapter process (docs/adr/0003). The adapter sleeps until
/// something changes, so a Mac with nothing playing costs nothing; while music plays the bars are
/// animated by the window server, not by this app.
@MainActor
final class NowPlayingFeature: Feature {
    /// Stable key; also names its on/off setting `feature.nowPlaying.enabled`.
    static let id: FeatureID = "nowPlaying"
    /// Shown in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Now Playing", bundle: .module)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Shows what's playing beside the notch, with controls on hover and a full player tab.",
            bundle: .module)
    }
    /// On for a fresh install: it's one of the island's main jobs.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// The player tab's ID.
    static let tabID = "nowPlaying"
    /// The live activity's ID.
    static let activityID = "nowPlaying"
    /// The hover view's size: the whole body's width and the height below the notch row.
    static let miniPlayerSize = CGSize(width: 400, height: 62)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the views show.
    private let model = NowPlayingModel()
    /// Runs the adapter process.
    private let bridge = NowPlayingBridge()
    /// Looks lyrics up; only used while lyrics are on.
    private let lyricsClient = LyricsClient()
    /// The pending lyrics lookup.
    private var lyricsToken: ResourceLedger.Token?
    /// The pending "let go after pausing" timer.
    private var hideToken: ResourceLedger.Token?
    /// Whether a state has arrived since starting, so the first item doesn't pop up.
    private var hasSeenState = false

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Adds the tab and starts the adapter.
    func start() async throws {
        // Fresh state for each start.
        hasSeenState = false
        // Commands go to the adapter.
        model.send = { [bridge] command in
            // Hop to the bridge's actor.
            Task { await bridge.send(command) }
        }
        // The play button with nothing loaded opens the default player.
        model.openPlayer = { [weak self] in
            // Open it.
            self?.openDefaultPlayer()
        }
        // The player tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Now Playing", bundle: .module), systemImage: "music.note",
                order: 10, preferredHeight: 132
            ) { [model, settings = context.settings] in
                // The full player.
                NowPlayingTabView(
                    model: model, squareArtwork: settings[NowPlayingSettings.squareArtwork],
                    tinted: settings[NowPlayingSettings.tintFromArtwork],
                    showsLyrics: settings[NowPlayingSettings.lyrics] != .off,
                    lyricsOffset: settings[NowPlayingSettings.lyricsOffset])
            })
        // Settings that change the closed island re-post the activity.
        watchSettings()
        // Where the adapter library is.
        let adapterURL = NowPlayingBridge.adapterURL()
        // Whether it can run.
        let availability = NowPlayingBridge.availability(adapterURL: adapterURL)
        // Run it, or explain why not in the tab.
        if availability.isAvailable, let adapterURL {
            // Start reading.
            runAdapter(at: adapterURL)
        } else {
            // Shown in the tab.
            model.unavailableReason = Self.describe(availability)
            // And in the log.
            context.logger.notice("now playing unavailable: \(String(describing: availability), privacy: .public)")
        }
        // Note the start.
        context.logger.info("now playing started")
    }

    /// Stops the adapter and removes the tab, the activity and every timer.
    func stop() async {
        // The tab, the activity, the adapter task, the timers.
        context.resources.releaseAll()
        // Forget the timer token.
        hideToken = nil
        // And the lookup's.
        lyricsToken = nil
        // End the adapter process.
        await bridge.stop()
        // Nothing is playing as far as the island knows.
        model.clear()
        // No activity tab any more.
        context.setActivityTab(nil)
        // Note the stop.
        context.logger.info("now playing stopped")
    }

    // MARK: Adapter

    /// Runs the adapter, restarting it if it exits, until the feature stops.
    /// - Parameter url: The adapter library.
    private func runAdapter(at url: URL) {
        // A task owned by the ledger, cancelled on stop.
        context.resources.task { [weak self, bridge] in
            // Exits in a row that never got as far as "ready".
            var failures = 0
            // Until cancelled.
            while !Task.isCancelled {
                // Start the process.
                let stream: AsyncStream<NowPlayingMessage>
                // Launching can fail (perl missing since the check, too many processes).
                do {
                    // Launch.
                    stream = try await bridge.start(adapterURL: url)
                } catch {
                    // Explain and give up.
                    self?.adapterFailed(error.localizedDescription)
                    // Done.
                    return
                }
                // Whether this run got going.
                var ready = false
                // Every message until the process exits.
                for await message in stream {
                    // A ready message means it works.
                    if message == .ready { ready = true }
                    // Handle it.
                    self?.handle(message)
                }
                // Stopped on purpose: done.
                guard !Task.isCancelled else { return }
                // The process ended: whatever was playing is unknown now.
                self?.clearPlayback()
                // Count runs that never worked.
                failures = ready ? 0 : failures + 1
                // Three in a row: it won't work on this Mac.
                if failures >= 3 {
                    // Explain and give up.
                    self?.adapterFailed(String(localized: "The Now Playing reader keeps stopping.", bundle: .module))
                    // Done.
                    return
                }
                // Wait a little longer after each failure before trying again.
                try? await Task.sleep(for: .seconds(2 * (failures + 1)))
            }
        }
    }

    /// Handles one message from the adapter.
    /// - Parameter message: The message.
    private func handle(_ message: NowPlayingMessage) {
        // Pick by kind.
        switch message {
        case .ready:
            // Working: no excuse to show.
            model.unavailableReason = nil
        case .error(let text):
            // Shown in the tab.
            model.unavailableReason = text
            // And logged.
            context.logger.error("now playing adapter: \(text, privacy: .public)")
        case .state(let state):
            // Apply it.
            apply(state)
        }
    }

    /// Records that the adapter can't run.
    /// - Parameter reason: Why.
    private func adapterFailed(_ reason: String) {
        // Shown in the tab.
        model.unavailableReason = reason
        // Logged.
        context.logger.error("now playing adapter failed: \(reason, privacy: .public)")
        // Nothing playing as far as the island knows.
        clearPlayback()
    }

    /// A readable reason for an unavailable bridge.
    /// - Parameter availability: The bridge's state.
    static func describe(_ availability: BridgeAvailability) -> String {
        // Pick by reason.
        switch availability {
        // Off by hand.
        case .killed:
            String(localized: "Now Playing is switched off for this Mac.", bundle: .module)
        // Something missing.
        case .frameworkMissing(let path):
            String(localized: "Now Playing can't run: \(path) is missing.", bundle: .module)
        // Anything else.
        default:
            String(localized: "Now Playing isn't available on this version of macOS.", bundle: .module)
        }
    }

    // MARK: State

    /// Applies a state and updates the activity, popups and timers.
    /// - Parameter state: The state from the adapter.
    private func apply(_ state: NowPlayingState) {
        // Shorthand.
        let settings = context.settings
        // The process's own bundle ID, for apps MediaRemote doesn't name.
        let processBundleID = state.processID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        // Whether to leave this app out.
        let ignored = NowPlayingModel.isIgnored(
            bundleIDs: [state.bundleID, state.parentBundleID, processBundleID],
            includeBrowsers: settings[NowPlayingSettings.includeBrowsers],
            ignoredApps: settings[NowPlayingSettings.ignoredApps])
        // Update the model.
        let change = model.apply(state, ignored: ignored, spokenWordSkips: settings[NowPlayingSettings.spokenWordSkips])
        // Whether this is the first state since starting.
        let isFirst = !hasSeenState
        // Not any more.
        hasSeenState = true
        // React.
        switch change {
        case .cleared:
            // Nothing to show.
            hideActivity()
        case .newItem:
            // Look its lyrics up, when wanted.
            fetchLyrics()
            // Show the new item.
            updateActivity()
            // Pop the title up, unless it's the first state or the user doesn't want it.
            if !isFirst && model.isPlaying && settings[NowPlayingSettings.trackInfo] == .onChange { popUpTitle() }
        case .playback:
            // Started or paused.
            updateActivity()
        case .none:
            // Nothing new.
            break
        }
    }

    // MARK: Lyrics

    /// Looks up the playing song's lyrics when the user wants them, replacing any lookup still
    /// running. Waits a moment first so skipping through songs doesn't send a request per song.
    private func fetchLyrics() {
        // Drop the previous lookup.
        cancelLyricsLookup()
        // Off: nothing leaves the Mac.
        guard context.settings[NowPlayingSettings.lyrics] != .off, let query = model.lyricsQuery else { return }
        // A task owned by the ledger.
        lyricsToken = context.resources.task { [weak self, lyricsClient] in
            // Let quick skips settle.
            try? await Task.sleep(for: .milliseconds(800))
            // Skipped again, or stopped.
            guard !Task.isCancelled else { return }
            // Ask (cached songs answer at once).
            let lines = await lyricsClient.lyrics(for: query)
            // Stopped meanwhile.
            guard !Task.isCancelled else { return }
            // Use them.
            self?.lyricsArrived(lines, for: query)
        }
    }

    /// Stores lyrics that arrived; the views pick them up.
    /// - Parameters:
    ///   - lines: The lines, or nil when the lookup failed.
    ///   - query: The song they're for.
    private func lyricsArrived(_ lines: [LyricLine]?, for query: LyricsQuery) {
        // The lookup is over.
        cancelLyricsLookup()
        // A failed lookup leaves the player as it was.
        guard let lines else {
            // Note it without the song's name.
            context.logger.info("lyrics lookup failed")
            // Done.
            return
        }
        // Store them if the song is still playing.
        model.setLyrics(lines, for: query)
    }

    /// Cancels a lookup still waiting or running.
    private func cancelLyricsLookup() {
        // Release the token, which cancels the task.
        if let lyricsToken { context.resources.release(lyricsToken) }
        // Forget it.
        lyricsToken = nil
    }

    /// Reacts to the lyrics setting: looks up the current song when turned on, forgets lyrics when
    /// turned off, and resizes the wing.
    private func lyricsSettingChanged() {
        // Turned off.
        if context.settings[NowPlayingSettings.lyrics] == .off {
            // No lookup.
            cancelLyricsLookup()
            // No lines.
            model.clearLyrics()
        } else if model.lyrics.isEmpty {
            // Turned on: look the current song up.
            fetchLyrics()
        }
        // The wing's width depends on it.
        repostIfShown()
    }

    /// Forgets what's playing, as when the adapter stops.
    private func clearPlayback() {
        // Empty the model.
        model.clear()
        // Take the activity down.
        hideActivity()
    }

    /// Shows, keeps or schedules removal of the activity to match the model.
    private func updateActivity() {
        // Nothing loaded: nothing to show.
        guard model.hasItem else {
            // Take it down.
            hideActivity()
            // Done.
            return
        }
        // Playing: show it and forget any pending removal.
        if model.isPlaying {
            // No removal.
            cancelHideTimer()
            // Show or refresh it.
            postActivity()
        } else if context.isShowingActivity(id: Self.activityID) {
            // Paused while shown: refresh it, then let go after a while.
            postActivity()
            // The countdown.
            scheduleHide()
        }
        // Paused and not shown (paused at launch): leave the island alone.
    }

    /// Posts (or re-posts) the live activity with the current settings.
    private func postActivity() {
        // Shorthand.
        let settings = context.settings
        // Whether the title sits beside the artwork.
        let showsTitle = settings[NowPlayingSettings.trackInfo] == .always
        // Whether lyrics sit beside the artwork; the title stands in between lines and for songs
        // without lyrics, so the wing keeps one width from song to song.
        let showsLyrics = settings[NowPlayingSettings.lyrics] == .pill
        // Seconds to shift lyrics by.
        let lyricsOffset = settings[NowPlayingSettings.lyricsOffset]
        // Whether to tint from the artwork.
        let tinted = settings[NowPlayingSettings.tintFromArtwork]
        // Square artwork in the hover view.
        let square = settings[NowPlayingSettings.squareArtwork]
        // The model, captured by the views.
        let model = model
        // The activity.
        let activity = LiveActivity(
            id: Self.activityID, priority: .nowPlaying, tabID: Self.tabID,
            accent: tinted ? model.accent : nil,
            wingWidth: showsLyrics ? 150 : showsTitle ? 104 : 36,
            expandedSize: Self.miniPlayerSize,
            leading: {
                NowPlayingLeadingWing(
                    model: model, showsTitle: showsTitle, showsLyrics: showsLyrics, lyricsOffset: lyricsOffset)
            },
            trailing: { NowPlayingTrailingWing(model: model, tinted: tinted) },
            minimal: { NowPlayingMinimal(model: model) },
            expanded: { AnyView(NowPlayingMiniPlayer(model: model, squareArtwork: square)) },
            onSwipe: { [weak self] swipe in
                // Change track.
                self?.handleSwipe(swipe)
            })
        // Post it.
        context.showActivity(activity)
        // "Open on current activity" goes to the player (CORE-06).
        context.setActivityTab(Self.tabID)
    }

    /// Takes the activity down.
    private func hideActivity() {
        // No pending removal.
        cancelHideTimer()
        // Off the island.
        context.hideActivity(id: Self.activityID)
        // No activity tab.
        context.setActivityTab(nil)
    }

    /// Lets go of a paused activity after the chosen time (0 keeps it).
    private func scheduleHide() {
        // Replace any earlier countdown.
        cancelHideTimer()
        // The wait.
        let delay = context.settings[NowPlayingSettings.hideAfterPause]
        // Zero keeps it.
        guard delay > 0 else { return }
        // A task owned by the ledger.
        hideToken = context.resources.task { [weak self] in
            // Wait.
            try? await Task.sleep(for: .seconds(delay))
            // Cancelled when playback resumed or the feature stopped.
            guard !Task.isCancelled else { return }
            // Still paused: let go.
            self?.hideActivity()
        }
    }

    /// Cancels the pending removal.
    private func cancelHideTimer() {
        // Release the token, which cancels the task.
        if let hideToken { context.resources.release(hideToken) }
        // Forget it.
        hideToken = nil
    }

    /// Shows the new title in a popup (MUS-01 "show track info").
    private func popUpTitle() {
        // The artist, when there is one.
        let artist = model.info?.artist ?? ""
        // "Title — Artist".
        let text = artist.isEmpty ? model.displayTitle : "\(model.displayTitle) — \(artist)"
        // A short popup.
        context.showPopup(IslandPopup(systemImage: "music.note", title: text, duration: 3))
    }

    /// Changes track for a sideways swipe over the closed island.
    /// - Parameter swipe: The direction.
    private func handleSwipe(_ swipe: IslandSwipe) {
        // Only when the user wants it.
        guard context.settings[NowPlayingSettings.swipeChangesTrack] else { return }
        // Pick the command.
        switch swipe {
        // Fingers moved left: forward.
        case .left: model.send(model.isSpokenWord ? .skipForward : .nextTrack)
        // Fingers moved right: back.
        case .right: model.send(model.isSpokenWord ? .skipBackward : .previousTrack)
        // Vertical swipes belong to the island.
        case .up, .down: break
        }
    }

    /// Opens the chosen player, or Music (MUS-13).
    private func openDefaultPlayer() {
        // The chosen bundle ID, or Music.
        let chosen = context.settings[NowPlayingSettings.defaultPlayer]
        // Empty means Music.
        let bundleID = chosen.isEmpty ? "com.apple.Music" : chosen
        // Find it.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        // Open it without stealing focus from what the user is doing more than needed.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Re-posts the activity or re-reads the state when a relevant setting changes.
    private func watchSettings() {
        // Settings that change how the activity looks.
        for key in [NowPlayingSettings.squareArtwork, NowPlayingSettings.tintFromArtwork] {
            // Re-post when shown.
            context.onSettingChange(key) { [weak self] _ in
                // Refresh.
                self?.repostIfShown()
            }
        }
        // The title policy changes the wing width.
        context.onSettingChange(NowPlayingSettings.trackInfo) { [weak self] _ in
            // Refresh.
            self?.repostIfShown()
        }
        // Which apps count: ask the adapter for the state again and filter it anew.
        context.onSettingChange(NowPlayingSettings.includeBrowsers) { [weak self] _ in
            // Ask again.
            self?.model.send(.refresh)
        }
        // The user's ignore list.
        context.onSettingChange(NowPlayingSettings.ignoredApps) { [weak self] _ in
            // Ask again.
            self?.model.send(.refresh)
        }
        // Lyrics on or off, or moved.
        context.onSettingChange(NowPlayingSettings.lyrics) { [weak self] _ in
            // Look up, forget or resize.
            self?.lyricsSettingChanged()
        }
        // The lyrics offset changes what the wing shows.
        context.onSettingChange(NowPlayingSettings.lyricsOffset) { [weak self] _ in
            // Refresh.
            self?.repostIfShown()
        }
    }

    /// Re-posts the activity if it's on the island.
    private func repostIfShown() {
        // Only when shown.
        guard context.isShowingActivity(id: Self.activityID) else { return }
        // Again, with the new settings.
        postActivity()
    }
}
