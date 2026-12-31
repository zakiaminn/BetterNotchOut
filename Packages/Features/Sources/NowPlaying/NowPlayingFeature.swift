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
/// a full player tab (MUS-03), with synced lyrics when the user turns them on (MUS-04), a floating
/// lyrics line (MUS-05) and a floating player (MUS-06). Podcasts get 15-second skips (MUS-10), the
/// play button opens the chosen player (MUS-13), and call apps never take over (MUS-15).
///
/// Reads Now Playing through the adapter process (docs/adr/0003). The adapter sleeps until
/// something changes, so a Mac with nothing playing costs nothing; while music plays the bars are
/// animated by the window server, not by this app.
@MainActor
final class NowPlayingFeature: Feature {
    /// Stable key; also names its on/off setting `feature.nowPlaying.enabled`.
    static let id: FeatureID = "nowPlaying"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Shown in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Now Playing", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Shows what's playing beside the notch, with controls on hover and a full player tab.",
            bundle: .texts)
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
    /// Height of the lyric strip under the notch, before scaling.
    static let lyricStripHeight: CGFloat = 22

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
    /// The floating player, made the first time it's wanted.
    private var floatingPlayer: FloatingPanel?
    /// The ledger token that closes the floating player.
    private var floatingPlayerToken: ResourceLedger.Token?
    /// The floating lyrics line, made the first time it's wanted.
    private var desktopLyrics: FloatingPanel?
    /// The ledger token that closes the floating lyrics.
    private var desktopLyricsToken: ResourceLedger.Token?
    /// Whether the screen is locked, which hides the floating lyrics.
    private var isScreenLocked = false
    /// The pending "let go after pausing" timer.
    private var hideToken: ResourceLedger.Token?
    /// Counts Spotify lookups, so an older one's answer is dropped (MUS-08).
    private var spotifyGeneration = 0
    /// How long to wait before each try at matching the song: short at first, since Spotify's API
    /// usually catches up within a second, and about five seconds in all.
    private static let spotifyWaits: [Duration] = [
        .zero, .milliseconds(400), .milliseconds(800), .milliseconds(1500), .milliseconds(2500),
    ]
    /// Counts playlist list loads, so an older one stops.
    private var spotifyPlaylistLoad = 0
    /// The YouTube Music API client, made when first used (MUS-09).
    private var youTubeMusic: YouTubeMusicClient?
    /// The system audio tap, while the live visualizer runs (MUS-07).
    private var audioTap: SystemAudioTap?
    /// Its ledger entry, which stops it.
    private var audioTapToken: ResourceLedger.Token?
    /// The media key tap, while the setting is on (MUS-12).
    private var mediaKeyTap: MediaKeyTap?
    /// Its ledger entry, which stops it.
    private var mediaKeyToken: ResourceLedger.Token?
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
        // One queue for commands, so quick presses reach the adapter in the order they were made.
        let (commands, queue) = AsyncStream<NowPlayingCommand>.makeStream()
        // Commands go into the queue.
        model.send = { [weak self] command in
            // YouTube Music seeks through its own API when the user turned it on.
            if case .seek(let position) = command, let self, usesYouTubeMusicAPI {
                // Seek there.
                youTubeMusicSeek(to: position)
                // Done.
                return
            }
            // In order.
            queue.yield(command)
        }
        // The thumbs-up button.
        model.toggleLike = { [weak self] in
            // Through YouTube Music's API.
            self?.toggleYouTubeMusicLike()
        }
        // Spotify's heart.
        model.toggleSpotifySave = { [weak self] in
            // Through the Web API.
            self?.toggleSpotifySave()
        }
        // Spotify's playlist list.
        model.loadSpotifyPlaylists = { [weak self] in
            // Through the Web API.
            self?.loadSpotifyPlaylists()
        }
        // Adding to a Spotify playlist.
        model.addToSpotifyPlaylist = { [weak self] id in
            // Through the Web API.
            self?.addToSpotifyPlaylist(id)
        }
        // Signing in or out of Spotify, in Settings or by Spotify.
        context.resources.observe(SpotifyAccount.didChange) { [weak self] in
            // Ask about the song again, or forget it.
            self?.refreshSpotify()
        }
        // One sender drains the queue, until the feature stops.
        context.resources.task { [bridge] in
            // Each command in turn.
            for await command in commands {
                // Hop to the bridge's actor and wait, so the next goes after.
                await bridge.send(command)
            }
        }
        // The play button with nothing loaded opens the default player.
        model.openPlayer = { [weak self] in
            // Open it.
            self?.openDefaultPlayer()
        }
        // The speed button.
        model.changeSpeed = { [weak self] rate in
            // Through MediaRemote or the browser.
            self?.changeSpeed(rate)
        }
        // The browsers the user opted in.
        model.browserSpeedApps = Set(context.settings[NowPlayingSettings.browserSpeedApps])
        // The player tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Now Playing", bundle: .texts), systemImage: "music.note",
                order: 10, preferredHeight: 132
            ) { [model, settings = context.settings] in
                // The full player.
                NowPlayingTabView(
                    model: model, squareArtwork: settings[NowPlayingSettings.squareArtwork],
                    tinted: settings[NowPlayingSettings.tintFromArtwork],
                    showsLyrics: settings[NowPlayingSettings.lyrics] != .off,
                    lyricsOffset: settings[NowPlayingSettings.lyricsOffset])
            })
        // The Home card, one of Home's defaults (HOME-02).
        context.addHomeCard(
            HomeCard(
                id: "nowPlaying.card", title: String(localized: "Now Playing", bundle: .texts),
                systemImage: "music.note", order: 10, defaultSpan: .wide
            ) { [model, settings = context.settings] span in
                // Artwork, title and controls.
                NowPlayingCard(model: model, span: span, squareArtwork: settings[NowPlayingSettings.squareArtwork])
            })
        // Settings that change the closed island re-post the activity.
        watchSettings()
        // Lock and display changes hide or show the floating lyrics.
        watchScreen()
        // Media keys, when wanted.
        updateMediaKeys()
        // Low Power Mode parks the live bars.
        context.resources.observe(.NSProcessInfoPowerStateDidChange) { [weak self] in
            // Start or stop to match.
            self?.updateVisualizer()
        }
        // Accessibility granted or taken away: try the media keys again.
        context.resources.own(
            context.permissions.onChange { [weak self] in
                // Start or stop to match.
                self?.updateMediaKeys()
            })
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
        // The lock screen and the desktop widgets can show what's playing.
        context.offerGlance(
            \.music,
            GlanceSource(read: { [model, settings = context.settings] in
                // As it is now.
                model.glance(lyricsOffset: settings[NowPlayingSettings.lyricsOffset])
            }))
        // They may want the words too, even when the notch doesn't.
        let lyricsWatcher = ObservationWatcher { [glances = context.glances] in
            // Whether somebody asks.
            _ = glances.wantsLyrics
        } onChange: { [weak self] in
            // Look them up, or forget them.
            self?.lyricsSettingChanged()
        }
        // Stopped with the feature.
        context.resources.track(.observer) { lyricsWatcher.cancel() }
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
        // The audio tap was stopped with the rest.
        audioTap = nil
        // And its token.
        audioTapToken = nil
        // The media key tap was stopped with the rest.
        mediaKeyTap = nil
        // And its token.
        mediaKeyToken = nil
        // The floating windows were closed with the rest.
        floatingPlayer = nil
        // And its token.
        floatingPlayerToken = nil
        // The lyrics too.
        desktopLyrics = nil
        // And their token.
        desktopLyricsToken = nil
        // Unknown until the next start.
        isScreenLocked = false
        // End the adapter process.
        await bridge.stop()
        // Nothing is playing as far as the island knows.
        model.clear()
        // No activity tab any more, unless another feature's.
        context.clearActivityTab(Self.tabID)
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
                    self?.adapterFailed(String(localized: "The Now Playing reader keeps stopping.", bundle: .texts))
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
            String(localized: "Now Playing is switched off for this Mac.", bundle: .texts)
        // Something missing.
        case .frameworkMissing(let path):
            String(localized: "Now Playing can't run: \(path) is missing.", bundle: .texts)
        // Anything else.
        default:
            String(localized: "Now Playing isn't available on this version of macOS.", bundle: .texts)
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
            // Ask YouTube Music for its rating, when its API is on.
            refreshYouTubeMusicLike()
            // Ask Spotify about the song, when signed in.
            refreshSpotify()
            // Show the new item.
            updateActivity()
            // Pop the title up, unless it's the first state or the user doesn't want it.
            if !isFirst && model.isPlaying && settings[NowPlayingSettings.trackInfo] == .onChange { popUpTitle() }
        case .playback:
            // Started or paused.
            updateActivity()
            // Spotify's API may not have known the song while it was paused: ask again.
            if model.needsSpotifyLookup { refreshSpotify() }
        case .none:
            // Nothing new.
            break
        }
        // The floating windows follow playback.
        updateFloatingWindows()
        // So does the live visualizer.
        updateVisualizer()
    }

    // MARK: Lyrics

    /// Looks up the playing song's lyrics when the user wants them, replacing any lookup still
    /// running. Waits a moment first so skipping through songs doesn't send a request per song.
    private func fetchLyrics() {
        // Drop the previous lookup.
        cancelLyricsLookup()
        // Off: nothing leaves the Mac.
        guard wantsLyrics, let query = model.lyricsQuery else { return }
        // Where to look, in order.
        let providers = context.settings[NowPlayingSettings.lyricsSource].providers
        // A task owned by the ledger.
        lyricsToken = context.resources.task { [weak self, lyricsClient] in
            // Let quick skips settle.
            try? await Task.sleep(for: .milliseconds(800))
            // Skipped again, or stopped.
            guard !Task.isCancelled else { return }
            // Ask (cached songs answer at once).
            let lines = await lyricsClient.lyrics(for: query, from: providers)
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
        // The strip under the notch appears once there are lines.
        repostIfShown()
        // The floating lyrics show once there are lines.
        updateFloatingWindows()
    }

    /// Whether lyrics are shown anywhere, so they're looked up.
    private var wantsLyrics: Bool {
        // In the player or the pill, or on the desktop, or in a widget or on the lock screen.
        context.settings[NowPlayingSettings.lyrics] != .off || context.settings[NowPlayingSettings.desktopLyrics]
            || context.glances.wantsLyrics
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
        // Turned off everywhere.
        if !wantsLyrics {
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
        // So does the floating line.
        updateFloatingWindows()
    }

    // MARK: Floating windows

    /// Shows or hides the floating player and the floating lyrics to match the settings and
    /// playback. The player shows while the activity does; the lyrics only while a song with
    /// lyrics plays, the screen is unlocked and the main display isn't mirrored (MUS-05).
    private func updateFloatingWindows() {
        // Shorthand.
        let settings = context.settings
        // The player: wanted and something on the island.
        if settings[NowPlayingSettings.floatingPlayer] && context.isShowingActivity(id: Self.activityID) {
            // Make it once, then show it.
            makeFloatingPlayer().show()
        } else {
            // Put it away.
            floatingPlayer?.hide()
        }
        // The lyrics: wanted, playing, with lines, and nobody else looking.
        let showsLyrics =
            settings[NowPlayingSettings.desktopLyrics] && model.isPlaying && !model.lyrics.isEmpty
            && !isScreenLocked && !Self.isMainDisplayMirrored()
        // Show or hide.
        if showsLyrics {
            // Make it once, then show it.
            makeDesktopLyrics().show()
        } else {
            // Put it away.
            desktopLyrics?.hide()
        }
    }

    /// The floating player, made on first use and closed on stop.
    private func makeFloatingPlayer() -> FloatingPanel {
        // Already made.
        if let floatingPlayer { return floatingPlayer }
        // Shorthand.
        let settings = context.settings
        // The view.
        let view = FloatingPlayerView(
            model: model, squareArtwork: settings[NowPlayingSettings.squareArtwork],
            tinted: settings[NowPlayingSettings.tintFromArtwork]
        ) {
            // The close button turns the setting off, which hides it.
            settings[NowPlayingSettings.floatingPlayer] = false
        }
        // The window, bottom right until moved.
        let panel = FloatingPanel(
            id: "nowPlaying.player", size: FloatingPlayerView.size, placement: .bottomTrailing, settings: settings,
            content: AnyView(view))
        // Closed on stop.
        floatingPlayerToken = context.resources.own(panel)
        // Keep it.
        floatingPlayer = panel
        // Hand it back.
        return panel
    }

    /// The floating lyrics, made on first use and closed on stop. Always left out of screenshots,
    /// recordings and screen sharing (MUS-05 hides it while recording).
    private func makeDesktopLyrics() -> FloatingPanel {
        // Already made.
        if let desktopLyrics { return desktopLyrics }
        // The view.
        // Whether translations show under the lines.
        let translations = context.settings[NowPlayingSettings.lyricsTranslations]
        let view = DesktopLyricsView(
            model: model, offset: context.settings[NowPlayingSettings.lyricsOffset], showsTranslations: translations)
        // The window, low in the middle until moved.
        let panel = FloatingPanel(
            id: "nowPlaying.lyrics", size: DesktopLyricsView.size(showsTranslations: translations),
            placement: .bottomCenter,
            settings: context.settings, alwaysHiddenFromCaptures: true, content: AnyView(view))
        // Closed on stop.
        desktopLyricsToken = context.resources.own(panel)
        // Keep it.
        desktopLyrics = panel
        // Hand it back.
        return panel
    }

    /// Closes the floating windows so they're made again with new settings.
    private func remakeFloatingWindows() {
        // Releasing the player's token closes it.
        if let floatingPlayerToken { context.resources.release(floatingPlayerToken) }
        // Forget it.
        floatingPlayer = nil
        // And the token.
        floatingPlayerToken = nil
        // Releasing the lyrics' token closes them.
        if let desktopLyricsToken { context.resources.release(desktopLyricsToken) }
        // Forget them.
        desktopLyrics = nil
        // And the token.
        desktopLyricsToken = nil
        // Make and show what's wanted.
        updateFloatingWindows()
    }

    /// Watches the screen lock and display changes for the floating lyrics.
    private func watchScreen() {
        // Locked.
        context.resources.observe(
            Notification.Name("com.apple.screenIsLocked"), in: DistributedNotificationCenter.default()
        ) { [weak self] in
            // Remember.
            self?.isScreenLocked = true
            // Hide.
            self?.updateFloatingWindows()
        }
        // Unlocked.
        context.resources.observe(
            Notification.Name("com.apple.screenIsUnlocked"), in: DistributedNotificationCenter.default()
        ) { [weak self] in
            // Remember.
            self?.isScreenLocked = false
            // Show again if wanted.
            self?.updateFloatingWindows()
        }
        // Displays added, removed or mirrored.
        context.resources.observe(NSApplication.didChangeScreenParametersNotification) { [weak self] in
            // Check mirroring again.
            self?.updateFloatingWindows()
        }
    }

    /// Whether the main display is mirrored to another (a projector, AirPlay).
    static func isMainDisplayMirrored() -> Bool {
        // Core Graphics knows.
        CGDisplayIsInMirrorSet(CGMainDisplayID()) != 0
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
        // A strip under the notch, only for songs that have lyrics.
        let showsStrip = settings[NowPlayingSettings.lyrics] == .belowNotch && !model.lyrics.isEmpty
        // The strip's view, when shown.
        var strip: (@MainActor () -> AnyView)?
        // Build it only when wanted.
        if showsStrip {
            // The current line, centered.
            strip = { AnyView(NowPlayingLyricStrip(model: model, offset: lyricsOffset)) }
        }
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
            },
            belowHeight: showsStrip ? Self.lyricStripHeight : 0,
            below: strip, showsWhenLocked: true)
        // Post it.
        context.showActivity(activity)
        // The floating player comes with it.
        updateFloatingWindows()
        // So does the live visualizer.
        updateVisualizer()
        // "Open on current activity" goes to the player (CORE-06).
        context.setActivityTab(Self.tabID)
    }

    /// Takes the activity down.
    private func hideActivity() {
        // No pending removal.
        cancelHideTimer()
        // Off the island.
        context.hideActivity(id: Self.activityID)
        // No activity tab, unless another feature's.
        context.clearActivityTab(Self.tabID)
        // The floating player goes with it.
        updateFloatingWindows()
        // So does the live visualizer.
        updateVisualizer()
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

    /// Asks the adapter for the state again after a filter setting changed. The answer counts as a
    /// first state, so an item that comes back into view doesn't pop its title up.
    private func refilter() {
        // Treat the answer like the first one.
        hasSeenState = false
        // Ask again.
        model.send(.refresh)
    }

    // MARK: Visualizer

    /// Runs the system audio tap only while the live bars are wanted and showing: live chosen,
    /// something playing on the island and Low Power Mode off (MUS-07). Otherwise the bars park
    /// or bounce on their own.
    private func updateVisualizer() {
        // Every condition.
        let wanted =
            context.settings[NowPlayingSettings.visualizer] == .live && model.isPlaying
            && context.isShowingActivity(id: Self.activityID) && !ProcessInfo.processInfo.isLowPowerModeEnabled
        // Not wanted: stop it.
        guard wanted else {
            // Releasing the token stops the tap and the feed.
            if let audioTapToken { context.resources.release(audioTapToken) }
            // Done.
            return
        }
        // Already running.
        if audioTap != nil { return }
        // Heights go to the bars.
        let tap = SystemAudioTap(onBlock: Self.spectrumHandler())
        // Start it; macOS asks for System Audio Recording the first time.
        do {
            // Start.
            try tap.start()
        } catch {
            // The bars keep their rhythm.
            context.logger.info("live visualizer unavailable: \(String(describing: error), privacy: .public)")
            // Done.
            return
        }
        // Keep it.
        audioTap = tap
        // Stopped with the feature or when it's no longer wanted.
        audioTapToken = context.resources.track(.observer) { [weak self] in
            // Stop listening.
            tap.stop()
            // The bars go back to their rhythm.
            SpectrumFeed.shared.publish(nil)
            // Forget it.
            self?.audioTap = nil
            // And the token.
            self?.audioTapToken = nil
        }
    }

    /// Analyzes each block on the tap's queue and publishes heights about 30 times a second.
    /// Long silence while playing (System Audio Recording denied) hands the bars back to their
    /// rhythm until sound returns.
    private static func spectrumHandler() -> @Sendable ([Float], Double) -> Void {
        // State confined to the tap's queue.
        let state = SpectrumState()
        // Called per block.
        return { samples, sampleRate in
            // The analyzer, made for the tap's rate.
            if state.analyzer?.sampleRate != sampleRate {
                // Four bars.
                state.analyzer = SpectrumAnalyzer(frameCount: samples.count, bandCount: 4, sampleRate: sampleRate)
            }
            // The heights.
            guard let levels = state.analyzer?.analyze(samples) else { return }
            // Now.
            let now = Date()
            // Sound resets the silence clock.
            if levels.contains(where: { $0 > 0.02 }) { state.lastSound = now }
            // Silent for three seconds: hand back to the rhythm.
            let silent = now.timeIntervalSince(state.lastSound) > 3
            // About 30 updates a second.
            guard now.timeIntervalSince(state.lastPublish) >= 1.0 / 30 || silent != state.wasSilent else { return }
            // Note the time.
            state.lastPublish = now
            // And the silence.
            state.wasSilent = silent
            // To the bars.
            Task { @MainActor in SpectrumFeed.shared.publish(silent ? nil : levels) }
        }
    }

    // MARK: Spotify

    /// Asks Spotify for the playing song's URI and whether it's saved, or forgets them.
    private func refreshSpotify() {
        // A new lookup.
        spotifyGeneration += 1
        // This one.
        let generation = spotifyGeneration
        // Only for Spotify with a title to match.
        guard model.isSpotify, let title = model.info?.title, !title.isEmpty else {
            // Nothing to show.
            model.clearSpotify()
            // Done.
            return
        }
        // Its artist and length, to tell songs with the same name apart.
        let artist = model.info?.artist
        // The full length in seconds.
        let duration = model.fullDuration
        // The account.
        let account = SpotifyAccount.shared
        // In the background; the ledger cancels it on stop.
        context.resources.task { [weak self] in
            // Signed out: no buttons.
            guard await account.isConnected() else {
                // Forget, unless a newer lookup started.
                if self?.spotifyGeneration == generation { self?.model.clearSpotify() }
                // Done.
                return
            }
            // The Web API can lag a moment behind the app, so try a few times.
            var item: SpotifyItem?
            // At once, then after longer and longer waits.
            for wait in Self.spotifyWaits {
                // Wait before this try.
                if wait > .zero { try? await Task.sleep(for: wait) }
                // Stopped, or the song changed again.
                guard !Task.isCancelled, self?.spotifyGeneration == generation else { return }
                // Spotify's song, if it's the one shown.
                if let found = await account.client.currentItem(),
                    // A looser match only on the last try, when the API has surely caught up.
                    SpotifyClient.isSameSong(
                        found, title: title, artist: artist, duration: duration, loosely: wait == Self.spotifyWaits.last
                    )
                {
                    // Found.
                    item = found
                    // Done trying.
                    break
                }
            }
            // Spotify never caught up, or plays something else: no buttons for this song.
            guard let item else {
                // Note it without the song's name.
                self?.context.logger.info("spotify's song didn't match the island's")
                // Done.
                return
            }
            // Whether it's saved.
            let saved = await account.client.isSaved(item.uri)
            // Still the same song.
            guard let self, spotifyGeneration == generation else { return }
            // Show the buttons.
            model.noteSpotify(SpotifyTrackState(uri: item.uri, isSaved: saved))
        }
    }

    /// Saves the song to the library or removes it, showing the change at once.
    private func toggleSpotifySave() {
        // The song and its state.
        guard let state = model.spotify, let saved = state.isSaved else { return }
        // This song's lookup.
        let generation = spotifyGeneration
        // The client.
        let client = SpotifyAccount.shared.client
        // Shown at once.
        model.noteSpotify(SpotifyTrackState(uri: state.uri, isSaved: !saved))
        // Sent in the background.
        context.resources.task { [weak self] in
            // Saved or removed.
            let succeeded = await client.setSaved(!saved, uri: state.uri)
            // Still the same song.
            guard let self, spotifyGeneration == generation else { return }
            // Worked: done.
            guard !succeeded else { return }
            // Put it back.
            model.noteSpotify(SpotifyTrackState(uri: state.uri, isSaved: saved))
            // Say so.
            context.showPopup(
                IslandPopup(
                    systemImage: "exclamationmark.triangle",
                    title: String(localized: "Couldn't change your Spotify library", bundle: .texts), duration: 3))
        }
    }

    /// Reads the playlists the song can go in, then checks each for the song.
    private func loadSpotifyPlaylists() {
        // The song.
        guard let uri = model.spotify?.uri else { return }
        // A new load; an older one stops.
        spotifyPlaylistLoad += 1
        // This one.
        let load = spotifyPlaylistLoad
        // The client.
        let client = SpotifyAccount.shared.client
        // Loading.
        model.noteSpotifyPlaylists(nil)
        // In the background.
        context.resources.task { [weak self] in
            // Whether this load still counts.
            @MainActor func current() -> Bool {
                // Same load, same song.
                self?.spotifyPlaylistLoad == load && self?.model.spotify?.uri == uri
            }
            // The playlists.
            let playlists = await client.editablePlaylists()
            // Still wanted.
            guard let self, current() else { return }
            // Shown, unchecked.
            model.noteSpotifyPlaylists(playlists?.map { SpotifyPlaylistRow(playlist: $0) } ?? [])
            // Couldn't read them: say so.
            guard let playlists else {
                // A popup.
                context.showPopup(
                    IslandPopup(
                        systemImage: "exclamationmark.triangle",
                        title: String(localized: "Couldn't read your Spotify playlists", bundle: .texts),
                        duration: 3))
                // Done.
                return
            }
            // One at a time, to go easy on Spotify's limits.
            for playlist in playlists {
                // Whether it holds the song.
                let contains = await client.playlist(playlist, contains: uri)
                // Still wanted.
                guard current() else { return }
                // Its checkmark.
                model.updateSpotifyPlaylist(playlist.id) {
                    // The answer.
                    $0.contains = contains
                    // Checked.
                    $0.isChecking = false
                }
            }
        }
    }

    /// Adds the song to a playlist that doesn't hold it yet.
    /// - Parameter id: The playlist.
    private func addToSpotifyPlaylist(_ id: String) {
        // The song and the playlist, not already holding it or being added to.
        guard let uri = model.spotify?.uri, let row = model.spotifyPlaylists?.first(where: { $0.id == id }),
            // Known not to be there, and not being added.
            row.canAdd
        else { return }
        // Busy.
        model.updateSpotifyPlaylist(id) { $0.isAdding = true }
        // The client.
        let client = SpotifyAccount.shared.client
        // In the background.
        context.resources.task { [weak self] in
            // Added.
            let succeeded = await client.add(uri, to: row.playlist)
            // Still the same song.
            guard let self, model.spotify?.uri == uri else { return }
            // Its row.
            model.updateSpotifyPlaylist(id) {
                // Not busy.
                $0.isAdding = false
                // Holds it now.
                if succeeded { $0.contains = true }
            }
            // The playlist's name.
            let name = row.playlist.name
            // Say what happened.
            context.showPopup(
                IslandPopup(
                    systemImage: succeeded ? "checkmark" : "exclamationmark.triangle",
                    title: succeeded
                        ? String(localized: "Added to \(name)", bundle: .texts)
                        : String(localized: "Couldn't add to \(name)", bundle: .texts),
                    duration: 2))
        }
    }

    // MARK: YouTube Music

    /// Whether the playing app is YouTube Music and the user turned its API on.
    private var usesYouTubeMusicAPI: Bool {
        // Both.
        context.settings[NowPlayingSettings.youTubeMusicAPI] && model.isYouTubeMusic
    }

    /// The client for the configured port.
    private var youTubeMusicClient: YouTubeMusicClient {
        // Made once per port.
        if let youTubeMusic { return youTubeMusic }
        // The port, kept to a valid range.
        let port = min(max(context.settings[NowPlayingSettings.youTubeMusicPort], 1), 65_535)
        // A new client.
        let client = YouTubeMusicClient(port: port)
        // Keep it.
        youTubeMusic = client
        // Hand it over.
        return client
    }

    /// Asks YouTube Music for the song's rating, or forgets it when the API isn't used.
    private func refreshYouTubeMusicLike() {
        // Not in use: no button.
        guard usesYouTubeMusicAPI else {
            // Forget it.
            model.noteYouTubeMusicLike(nil)
            // Done.
            return
        }
        // The client.
        let client = youTubeMusicClient
        // Ask in the background; the ledger cancels it on stop.
        context.resources.task { [weak self] in
            // The rating (the first time, YouTube Music asks the user to allow BetterNotchOut).
            let like = await client.likeState()
            // Still the same app.
            guard let self, usesYouTubeMusicAPI else { return }
            // Show it.
            model.noteYouTubeMusicLike(like)
        }
    }

    /// Gives the song a thumbs-up or takes it back, then reads the rating again.
    private func toggleYouTubeMusicLike() {
        // Only when in use.
        guard usesYouTubeMusicAPI else { return }
        // The client.
        let client = youTubeMusicClient
        // Ask in the background.
        context.resources.task { [weak self] in
            // Toggle it.
            await client.like()
            // Read it back.
            let like = await client.likeState()
            // Show it.
            self?.model.noteYouTubeMusicLike(like)
        }
    }

    /// Seeks through YouTube Music's API.
    /// - Parameter position: Seconds.
    private func youTubeMusicSeek(to position: TimeInterval) {
        // The client.
        let client = youTubeMusicClient
        // Ask in the background.
        context.resources.task { [weak self] in
            // Seek; if the API is unreachable, fall back to MediaRemote.
            if await !client.seek(to: position) {
                // The usual way.
                await self?.bridge.send(.seek(position))
            }
        }
    }

    // MARK: Media keys

    /// Starts the media key tap when the setting is on and Accessibility allows it, or stops it.
    private func updateMediaKeys() {
        // Off: stop it.
        guard context.settings[NowPlayingSettings.mediaKeys] else {
            // Releasing the token stops the tap.
            if let mediaKeyToken { context.resources.release(mediaKeyToken) }
            // Done.
            return
        }
        // Already running.
        if mediaKeyTap?.isRunning == true { return }
        // The tap, handing presses to this feature.
        let tap = MediaKeyTap { [weak self] press in
            // Swallowed only when handled.
            self?.handleMediaKey(press) ?? false
        }
        // Without Accessibility the system refuses; the keys keep working as before.
        guard tap.start() else {
            // Note it; the permissions watcher tries again once it's granted.
            context.logger.info("media keys need accessibility")
            // Done.
            return
        }
        // Keep it.
        mediaKeyTap = tap
        // Stopped with the feature, or when the setting goes off.
        mediaKeyToken = context.resources.track(.eventTap) { [weak self] in
            // Stop it.
            tap.stop()
            // Forget it.
            self?.mediaKeyTap = nil
            // And the token.
            self?.mediaKeyToken = nil
        }
    }

    /// Handles a media key press: drives the app on the island, or leaves the key to the system
    /// when nothing is playing.
    /// - Parameter press: The press.
    /// - Returns: True to keep it from the system.
    private func handleMediaKey(_ press: MediaKey.Press) -> Bool {
        // Nothing to drive: the system (or the user's player) takes it.
        guard model.hasItem else { return false }
        // Act on the first press only; releases and repeats are swallowed with it.
        if press.isDown && !press.isRepeat {
            // Pick the command.
            switch press.key {
            // Play or pause.
            case .playPause: model.send(.togglePlayPause)
            // Forward: 15 seconds for spoken word.
            case .next: model.send(model.isSpokenWord ? .skipForward : .nextTrack)
            // Back: 15 seconds for spoken word.
            case .previous: model.send(model.isSpokenWord ? .skipBackward : .previousTrack)
            }
        }
        // Handled.
        return true
    }

    /// Changes the playback speed (MUS-11): MediaRemote for apps, JavaScript for opted-in browsers.
    /// - Parameter rate: The new speed.
    private func changeSpeed(_ rate: Double) {
        // Apps take MediaRemote's command and report the new speed back.
        guard model.isPlayingInBrowser, let bundleID = model.app?.bundleID else {
            // Send it.
            model.send(.rate(rate))
            // Done.
            return
        }
        // The browser's name for the popup.
        let name = model.app?.name ?? bundleID
        // Browsers run a line of JavaScript in their tabs.
        BrowserSpeed.apply(bundleID: bundleID, rate: rate) { [weak self] succeeded in
            // Gone since.
            guard let self else { return }
            // Worked: remember the speed, which the browser won't report.
            if succeeded {
                // Show it.
                model.noteBrowserSpeed(rate)
            } else {
                // Say what to turn on.
                context.showPopup(
                    IslandPopup(
                        systemImage: "exclamationmark.triangle",
                        title: String(
                            localized: "Turn on Allow JavaScript from Apple Events in \(name)", bundle: .texts),
                        duration: 4))
                // Note it.
                context.logger.info("browser speed change refused")
            }
        }
    }

    /// Shows the new title in a popup (MUS-01 "show track info").
    private func popUpTitle() {
        // The artist, when there is one.
        let artist = model.info?.artist ?? ""
        // "Title — Artist".
        let text = artist.isEmpty ? model.displayTitle : "\(model.displayTitle) — \(artist)"
        // A short popup.
        context.showPopup(IslandPopup(systemImage: "music.note", title: text, duration: 3, importance: .notice))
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
        // Settings that change how the activity and the floating player look.
        for key in [NowPlayingSettings.squareArtwork, NowPlayingSettings.tintFromArtwork] {
            // Re-post when shown.
            context.onSettingChange(key) { [weak self] _ in
                // Refresh.
                self?.repostIfShown()
                // And the floating windows.
                self?.remakeFloatingWindows()
            }
        }
        // The floating player on or off.
        context.onSettingChange(NowPlayingSettings.floatingPlayer) { [weak self] _ in
            // Show or hide it.
            self?.updateFloatingWindows()
        }
        // The floating lyrics on or off: may need a lookup too.
        context.onSettingChange(NowPlayingSettings.desktopLyrics) { [weak self] _ in
            // Look up, forget or show.
            self?.lyricsSettingChanged()
        }
        // The title policy changes the wing width.
        context.onSettingChange(NowPlayingSettings.trackInfo) { [weak self] _ in
            // Refresh.
            self?.repostIfShown()
        }
        // Which apps count: ask the adapter for the state again and filter it anew.
        context.onSettingChange(NowPlayingSettings.includeBrowsers) { [weak self] _ in
            // Ask again.
            self?.refilter()
        }
        // Rhythm or live bars.
        context.onSettingChange(NowPlayingSettings.visualizer) { [weak self] _ in
            // Start or stop the tap.
            self?.updateVisualizer()
        }
        // YouTube Music's API on or off.
        context.onSettingChange(NowPlayingSettings.youTubeMusicAPI) { [weak self] _ in
            // Ask for the rating, or forget it.
            self?.refreshYouTubeMusicLike()
        }
        // A different port: a new client.
        context.onSettingChange(NowPlayingSettings.youTubeMusicPort) { [weak self] _ in
            // Made again on next use.
            self?.youTubeMusic = nil
            // Ask again.
            self?.refreshYouTubeMusicLike()
        }
        // Media keys on or off.
        context.onSettingChange(NowPlayingSettings.mediaKeys) { [weak self] _ in
            // Start or stop the tap.
            self?.updateMediaKeys()
        }
        // Browsers the speed control may change.
        context.onSettingChange(NowPlayingSettings.browserSpeedApps) { [weak self] apps in
            // Keep the model current.
            self?.model.browserSpeedApps = Set(apps)
        }
        // The user's ignore list.
        context.onSettingChange(NowPlayingSettings.ignoredApps) { [weak self] _ in
            // Ask again.
            self?.refilter()
        }
        // Lyrics on or off, or moved.
        context.onSettingChange(NowPlayingSettings.lyrics) { [weak self] _ in
            // Look up, forget or resize.
            self?.lyricsSettingChanged()
        }
        // A different provider: look the song up again.
        context.onSettingChange(NowPlayingSettings.lyricsSource) { [weak self] _ in
            // Forget the old lines.
            self?.model.clearLyrics()
            // Ask again.
            self?.fetchLyrics()
            // The strip goes until they arrive.
            self?.repostIfShown()
        }
        // Translations on or off change the floating line's size.
        context.onSettingChange(NowPlayingSettings.lyricsTranslations) { [weak self] _ in
            // Remade at the new size.
            self?.remakeFloatingWindows()
        }
        // The lyrics offset changes what the wing and the floating line show.
        context.onSettingChange(NowPlayingSettings.lyricsOffset) { [weak self] _ in
            // Refresh.
            self?.repostIfShown()
            // The floating line takes the offset when it's made.
            self?.remakeFloatingWindows()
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

/// The live visualizer's state, touched only on the audio tap's queue.
private final class SpectrumState: @unchecked Sendable {
    /// The analyzer for the current sample rate.
    var analyzer: SpectrumAnalyzer?
    /// When sound was last heard.
    var lastSound = Date()
    /// When heights were last published.
    var lastPublish = Date.distantPast
    /// Whether the last publish was for silence.
    var wasSilent = false
}
