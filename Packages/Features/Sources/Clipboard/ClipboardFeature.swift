// AppKit provides NSWorkspace, NSSound and NSPasteboard.
import AppKit
// KeyboardShortcuts provides the recordable ⌃⌥C and the 1–9 keys.
import KeyboardShortcuts
// NotchKit provides the Feature protocol, tabs, panels and settings.
import NotchKit
// SwiftUI provides AnyView.
import SwiftUI
// SystemBridge provides the shared key tap.
import SystemBridge

/// Clipboard history and everything around it (CLIP-01…11): a history tab or bottom strip on
/// ⌃⌥C, privacy rules, import from other managers, plain-text paste, link cleaning and previews,
/// smart actions, auto-clear, saved lists and snippets with optional iCloud Drive sync, text
/// expansion and on-device rewriting.
///
/// The pasteboard is watched by `ClipboardEngine` off the main thread with an adaptive poll of
/// its change count (the longest interval that still feels instant, 10 % leeway, slower when idle); the main thread only hears about new copies.
@MainActor
final class ClipboardFeature: Feature, ClipboardModelDelegate {
    /// Stable key; also names its on/off setting `feature.clipboard.enabled`.
    static let id: FeatureID = "clipboard"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Clipboard", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Keeps what you copy, with search, saved snippets, smart actions and plain-text paste.",
            bundle: .texts)
    }
    /// On for a fresh install: it's one of the island's main tools, it needs no permission to
    /// record, and its poll sleeps while the Mac is idle.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// The tab's ID.
    static let tabID = "clipboard"
    /// ⌃⌥C opens the history (INP-01); recordable in Settings.
    static let historyShortcut = KnownShortcuts.remember(
        KeyboardShortcuts.Name("clipboard.history", initial: .init(.c, modifiers: [.control, .option])))
    /// The keys for "paste the nth clip".
    static let digitKeys: [KeyboardShortcuts.Key] = [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine]
    /// The running feature, for its Settings page's buttons (import, clear).
    private(set) static weak var running: ClipboardFeature?

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the views show.
    let model = ClipboardModel()
    /// The engine, while running.
    private var engine: ClipboardEngine?
    /// Notices copying the same thing twice.
    private var copyTwice = CopyTwiceDetector()
    /// The bottom strip, while made.
    private var strip: FloatingPanel?
    /// Its ledger token.
    private var stripToken: ResourceLedger.Token?
    /// The 1–9 hotkey listeners, while registered.
    private var digitTokens: [ResourceLedger.Token] = []
    /// The pending list reload.
    private var reloadToken: ResourceLedger.Token?
    /// The text expansion listener, while running.
    private var expansionTokens: [ResourceLedger.Token] = []
    /// Matches typed text against snippet abbreviations.
    private var matcher = ExpansionMatcher()
    /// The iCloud Drive sync, while on.
    private var sync: SavedSync?
    /// Whether the tab or strip is on screen.
    private var isVisible = false
    /// Whether the search field has focus.
    private var searchFocused = false
    /// Whether the screen is locked.
    private var isLocked = false
    /// Whether the displays sleep.
    private var screensAsleep = false
    /// The pending message reset.
    private var messageToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Starts watching the clipboard and adds the tab and shortcut.
    func start() async throws {
        // The views call back here.
        model.delegate = self
        // Mirror the settings into the model.
        applySettingsToModel()
        // A fresh engine per start; the database opens on first use, not here.
        let engine = ClipboardEngine(storeURL: ClipboardEngine.defaultStoreURL, logger: context.logger) {
            [weak self] notice in
            // Each new copy.
            self?.captured(notice)
        }
        // Keep it.
        self.engine = engine
        // The current rules.
        await engine.configure(configuration())
        // Start polling (the first look comes one interval later, so launch content isn't recorded).
        await engine.start()
        // The history tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Clipboard", bundle: .texts),
                systemImage: "doc.on.clipboard", order: 40, preferredHeight: 250
            ) { [model] in
                // The tab.
                ClipboardTabView(model: model)
            })
        // ⌃⌥C.
        registerShortcut()
        // Saved snippets by name, for the palette and knocks.
        context.addCommands { [weak self] in await self?.snippetCommands() ?? [] }
        // App switches, lock and sleep.
        watchSystem()
        // Settings.
        watchSettings()
        // Input Monitoring for text expansion, listed in Settings → Permissions.
        registerInputMonitoring()
        // Accessibility decides whether picks paste.
        watchPermissions()
        // Text expansion when on.
        updateExpansion()
        // iCloud Drive sync when on.
        updateSync()
        // The Settings page's buttons.
        Self.running = self
        // Note the start (never contents).
        context.logger.info("clipboard started")
    }

    /// Stops watching and removes everything the feature added.
    func stop() async {
        // The tab, hotkeys, observers, tasks and the strip.
        context.resources.releaseAll()
        // Forget the tokens.
        digitTokens = []
        // Forget the tokens.
        expansionTokens = []
        // Forget the strip.
        strip = nil
        // And its token.
        stripToken = nil
        // And the reload.
        reloadToken = nil
        // And the message timer.
        messageToken = nil
        // Stop the sync's folder watch.
        await sync?.stop()
        // Forget it.
        sync = nil
        // Stop polling and any pending auto-clear.
        await engine?.stop()
        // Forget the engine.
        engine = nil
        // Not visible any more.
        isVisible = false
        // Unfocused.
        searchFocused = false
        // Empty the views.
        model.clear()
        // No Settings buttons.
        if Self.running === self { Self.running = nil }
        // Note the stop.
        context.logger.info("clipboard stopped")
    }

    // MARK: Setup

    /// The engine's rules from the settings.
    private func configuration() -> ClipboardConfiguration {
        // Shorthand.
        let settings = context.settings
        // The privacy rules.
        var policy = ClipboardPrivacyPolicy()
        // Apps to ignore.
        policy.ignoredApps = Set(settings[ClipboardSettings.ignoredApps])
        // Password managers.
        policy.ignoresPasswordManagers = settings[ClipboardSettings.ignorePasswordManagers]
        // Generated content.
        policy.ignoresAutoGenerated = settings[ClipboardSettings.ignoreAutoGenerated]
        // Paused.
        policy.isPaused = settings[ClipboardSettings.paused]
        // Everything.
        return ClipboardConfiguration(
            historyLimit: settings[ClipboardSettings.historyLimit],
            linkCleaning: settings[ClipboardSettings.linkCleaning],
            autoClearAfter: settings[ClipboardSettings.autoClearAfter], policy: policy)
    }

    /// Hands the current rules to the engine.
    private func pushConfiguration() {
        // The rules now.
        let configuration = configuration()
        // On the engine's actor.
        context.resources.task { [engine] in
            // Apply (trims history when the limit dropped).
            await engine?.configure(configuration)
        }
    }

    /// Copies the view-related settings into the model.
    private func applySettingsToModel() {
        // Shorthand.
        let settings = context.settings
        // Picks paste.
        model.pasteOnPick = settings[ClipboardSettings.pasteOnPick]
        // Smart actions.
        model.smartActionsOn = settings[ClipboardSettings.smartActions]
        // Clean links offered.
        model.offersCleanLinks = settings[ClipboardSettings.linkCleaning] != .off
        // Rewriting.
        model.rewriteAvailable = settings[ClipboardSettings.aiRewrite] && AIRewriter.isAvailable
        // Paused.
        model.isPaused = settings[ClipboardSettings.paused]
        // Accessibility.
        model.canPaste = context.permissions.state(of: .accessibility) == .granted
    }

    /// Registers ⌃⌥C.
    private func registerShortcut() {
        // Press: open or close the history.
        KeyboardShortcuts.onKeyDown(for: Self.historyShortcut) { [weak self] in
            // Toggle.
            self?.toggleHistory()
        }
        // Removed on stop.
        context.resources.track(.registration) {
            // Unregister.
            KeyboardShortcuts.removeHandler(for: Self.historyShortcut)
        }
    }

    /// Saved text as commands that paste it, read from the store only when asked.
    private func snippetCommands() async -> [IslandCommand] {
        // The store.
        guard let store = try? await engine?.openStore(), let items = try? await store.savedItems() else { return [] }
        // Only text; images are picked by eye in the tab.
        return items.filter { !$0.text.isEmpty }.map { item in
            // Found by its title, text or abbreviation.
            IslandCommand(
                id: "clipboard.saved.\(item.uuid)", title: item.displayTitle,
                subtitle: String(localized: "Paste snippet", bundle: .texts), systemImage: "text.quote",
                keywords: item.abbreviation.map { [$0] } ?? [], section: .snippets
            ) { [weak self] in self?.pickSaved(item) }
        }
    }

    /// Follows app switches (for the source app), lock and sleep (to stop polling).
    private func watchSystem() {
        // The workspace's center.
        let workspace = NSWorkspace.shared.notificationCenter
        // App switches: the new front app's bundle ID.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: workspace,
            extract: { notification in
                // The app that came to the front.
                (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .bundleIdentifier
            },
            handler: { [weak self] bundleID in
                // Tell the engine (it checks for a copy made just before the switch).
                self?.frontmostAppChanged(to: bundleID)
            })
        // The screen locked.
        context.resources.observe(
            Notification.Name("com.apple.screenIsLocked"), in: DistributedNotificationCenter.default()
        ) { [weak self] in
            // Remember.
            self?.isLocked = true
            // Stop polling.
            self?.updateSuspension()
        }
        // The screen unlocked.
        context.resources.observe(
            Notification.Name("com.apple.screenIsUnlocked"), in: DistributedNotificationCenter.default()
        ) { [weak self] in
            // Remember.
            self?.isLocked = false
            // Poll again.
            self?.updateSuspension()
        }
        // The displays slept.
        context.resources.observe(NSWorkspace.screensDidSleepNotification, in: workspace) { [weak self] in
            // Remember.
            self?.screensAsleep = true
            // Stop polling.
            self?.updateSuspension()
        }
        // The displays woke.
        context.resources.observe(NSWorkspace.screensDidWakeNotification, in: workspace) { [weak self] in
            // Remember.
            self?.screensAsleep = false
            // Poll again.
            self?.updateSuspension()
        }
    }

    /// Passes a front-app change to the engine.
    /// - Parameter bundleID: The new front app.
    private func frontmostAppChanged(to bundleID: String?) {
        // On the engine's actor.
        context.resources.task { [engine] in
            // Hand it over.
            await engine?.frontmostAppChanged(to: bundleID)
        }
    }

    /// Stops or resumes polling for lock and sleep.
    private func updateSuspension() {
        // Either one suspends.
        let suspended = isLocked || screensAsleep
        // On the engine's actor.
        context.resources.task { [engine] in
            // Apply.
            await engine?.setSuspended(suspended)
        }
    }

    /// Reacts to settings changes.
    private func watchSettings() {
        // Rules the engine applies.
        context.onSettingChange(ClipboardSettings.historyLimit) { [weak self] _ in self?.pushConfiguration() }
        // Pause.
        context.onSettingChange(ClipboardSettings.paused) { [weak self] _ in
            // The engine.
            self?.pushConfiguration()
            // The note in the tab.
            self?.applySettingsToModel()
        }
        // Ignored apps.
        context.onSettingChange(ClipboardSettings.ignoredApps) { [weak self] _ in self?.pushConfiguration() }
        // Password managers.
        context.onSettingChange(ClipboardSettings.ignorePasswordManagers) { [weak self] _ in
            // The engine.
            self?.pushConfiguration()
        }
        // Generated content.
        context.onSettingChange(ClipboardSettings.ignoreAutoGenerated) { [weak self] _ in
            // The engine.
            self?.pushConfiguration()
        }
        // Auto-clear.
        context.onSettingChange(ClipboardSettings.autoClearAfter) { [weak self] _ in self?.pushConfiguration() }
        // Link cleaning: the engine and the menu.
        context.onSettingChange(ClipboardSettings.linkCleaning) { [weak self] _ in
            // The engine.
            self?.pushConfiguration()
            // The menu.
            self?.applySettingsToModel()
        }
        // View settings.
        for key in [ClipboardSettings.pasteOnPick, ClipboardSettings.smartActions, ClipboardSettings.aiRewrite] {
            // Mirror into the model.
            context.onSettingChange(key) { [weak self] _ in self?.applySettingsToModel() }
        }
        // Style: hide the strip when switching back to the panel.
        context.onSettingChange(ClipboardSettings.style) { [weak self] style in
            // Only the panel style.
            if style == .panel { self?.hideStrip() }
        }
        // Text expansion.
        context.onSettingChange(ClipboardSettings.textExpansion) { [weak self] _ in self?.updateExpansion() }
        // Sync.
        context.onSettingChange(ClipboardSettings.syncSaved) { [weak self] _ in self?.updateSync() }
    }

    /// Follows the Accessibility grant, which decides whether picks paste.
    private func watchPermissions() {
        // Any permission change.
        context.resources.own(
            context.permissions.onChange { [weak self] in
                // Re-read.
                self?.applySettingsToModel()
                // Input Monitoring may have arrived.
                self?.updateExpansion()
            })
    }

    /// Lists Input Monitoring in Settings → Permissions, unless another feature already did.
    private func registerInputMonitoring() {
        // Already there.
        guard context.permissions.descriptor(for: Self.inputMonitoring) == nil else { return }
        // Add it.
        context.permissions.register(
            PermissionDescriptor(
                permission: Self.inputMonitoring,
                title: String(localized: "Input Monitoring", bundle: .texts),
                reason: String(
                    localized:
                        "Lets text expansion notice when you type a snippet's abbreviation. Keys are matched in memory and never stored.",
                    bundle: .texts),
                settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                    ?? URL(fileURLWithPath: "/System/Applications/System Settings.app"),
                suggestsRestartAfterGrant: true,
                check: {
                    // The listen-only check.
                    KeyEventTap.hasListenAccess() ? .granted : .denied
                },
                request: {
                    // macOS's own prompt.
                    KeyEventTap.requestListenAccess()
                }))
    }

    /// Input Monitoring's permission key (shared with other features that listen to keys).
    static let inputMonitoring = Permission("inputMonitoring")

    // MARK: Opening

    /// ⌃⌥C: shows or hides the history in the chosen style.
    private func toggleHistory() {
        // Strip style.
        if context.settings[ClipboardSettings.style] == .strip {
            // Show or hide the strip.
            if strip?.window.isVisible == true { hideStrip() } else { showStrip() }
        } else if isVisible {
            // Already showing: close.
            context.closeIsland()
        } else {
            // Open the island on the tab.
            context.openTab(Self.tabID)
        }
    }

    /// Opens the history after copying twice (CLIP-01).
    private func openHistory() {
        // Strip style.
        if context.settings[ClipboardSettings.style] == .strip {
            // Show it.
            showStrip()
        } else {
            // The tab.
            context.openTab(Self.tabID)
        }
    }

    /// Shows the bottom strip.
    private func showStrip() {
        // Make it once.
        let panel = strip ?? makeStrip()
        // Show it.
        panel.show()
    }

    /// Hides the bottom strip.
    private func hideStrip() {
        // Hide.
        strip?.hide()
        // Not visible any more.
        visibilityChanged(false)
    }

    /// Makes the bottom strip window.
    private func makeStrip() -> FloatingPanel {
        // The view.
        let view = ClipboardStripView(model: model)
        // Along the bottom; never in screenshots (clipboard contents are private).
        let panel = FloatingPanel(
            id: "clipboard.strip", size: CGSize(width: 820, height: 150), placement: .bottomCenter,
            settings: context.settings, alwaysHiddenFromCaptures: true, content: AnyView(view))
        // Closed on stop.
        stripToken = context.resources.own(panel)
        // Keep it.
        strip = panel
        // Hand it back.
        return panel
    }

    /// Closes the strip (its close button).
    func closeStrip() {
        // Hide it.
        hideStrip()
    }

    // MARK: Captures

    /// A new copy was recorded.
    /// - Parameter notice: What was captured (never the contents).
    private func captured(_ notice: CaptureNotice) {
        // The optional sound.
        if context.settings[ClipboardSettings.captureSound] {
            // A short system sound.
            NSSound(named: "Pop")?.play()
        }
        // Copy twice to open.
        if context.settings[ClipboardSettings.copyTwiceToOpen],
            copyTwice.record(hash: notice.hash, date: notice.date, changeDelta: notice.changeDelta)
        {
            // Open.
            openHistory()
        }
        // Link previews (opt-in; fetches the page).
        if context.settings[ClipboardSettings.linkPreviews], notice.isNew, let link = notice.link {
            // Look it up.
            fetchPreview(link, id: notice.id)
        }
        // Refresh what's on screen.
        if isVisible { reload() }
    }

    /// Fetches a link's title and icon and stores them (CLIP-06).
    /// - Parameters:
    ///   - link: The link.
    ///   - id: The clip.
    private func fetchPreview(_ link: String, id: Int64) {
        // A task owned by the ledger.
        context.resources.task { [weak self, engine] in
            // Fetch (HTTPS only, size-limited, no cookies).
            guard let preview = await LinkPreviewFetcher.fetch(link) else { return }
            // Store it.
            guard let store = try? await engine?.openStore() else { return }
            // Save title and icon.
            try? await store.setLinkPreview(preview, id: id)
            // Refresh.
            self?.reload()
        }
    }

    // MARK: Model delegate

    /// Reloads the visible pane from the store.
    func reload() {
        // Cancel a reload still running.
        if let reloadToken { context.resources.release(reloadToken) }
        // What to load.
        let limit = context.settings[ClipboardSettings.historyLimit]
        // The search.
        let query = model.query
        // The filter.
        let kind = model.kindFilter
        // The pane.
        let pane = model.pane
        // The list.
        let listID = model.selectedListID
        // Load off the main thread.
        reloadToken = context.resources.task { [weak self, engine] in
            // The store.
            guard let store = try? await engine?.openStore() else { return }
            // Lists, for the pane and the Save menu.
            let lists = (try? await store.lists()) ?? []
            // The clips or items.
            switch pane {
            // History.
            case .history:
                // The matches.
                let clips = (try? await store.recent(limit: limit, matching: query, kind: kind)) ?? []
                // Stopped meanwhile.
                guard !Task.isCancelled else { return }
                // Show them.
                self?.model.clips = clips
            // Saved.
            case .saved:
                // The selected list, or the first.
                let chosen = listID ?? lists.first?.id
                // Its items.
                let items = (try? await store.savedItems(listID: chosen)) ?? []
                // Stopped meanwhile.
                guard !Task.isCancelled else { return }
                // Show them.
                self?.model.savedItems = items
                // Select the first list when none was.
                if listID == nil { self?.model.selectedListID = chosen }
            }
            // The lists.
            self?.model.lists = lists
        }
    }

    /// Pastes or copies a history clip.
    /// - Parameters:
    ///   - id: The clip.
    ///   - plainText: Unformatted.
    func pick(_ id: Int64, plainText: Bool) {
        // Paste only when wanted and allowed.
        let paste = context.settings[ClipboardSettings.pasteOnPick] && model.canPaste
        // Close the island and strip so the front app has focus again.
        dismiss()
        // On the engine.
        context.resources.task { [weak self, engine] in
            // Paste or copy.
            let outcome = await engine?.paste(
                id: id, options: ClipboardEngine.PasteOptions(plainText: plainText, pressPaste: paste))
            // Say "Copied" when it only copied.
            if outcome == .copied { self?.popup(String(localized: "Copied", bundle: .texts)) }
        }
    }

    /// Copies a history clip without pasting.
    /// - Parameter id: The clip.
    func copy(_ id: Int64) {
        // On the engine.
        context.resources.task { [weak self, engine] in
            // Copy only.
            _ = await engine?.paste(id: id, options: ClipboardEngine.PasteOptions(pressPaste: false))
            // Confirm.
            self?.show(message: String(localized: "Copied", bundle: .texts))
        }
    }

    /// Copies text the app made.
    /// - Parameter text: The text.
    func copyText(_ text: String) {
        // On the engine.
        context.resources.task { [weak self, engine] in
            // Copy and record.
            await engine?.copyText(text)
            // Confirm.
            self?.show(message: String(localized: "Copied", bundle: .texts))
            // The new clip is on top.
            self?.reload()
        }
    }

    /// Opens a link, call or mail address.
    /// - Parameter url: Where to go.
    func open(_ url: URL) {
        // Close the island first.
        dismiss()
        // Hand it to macOS.
        NSWorkspace.shared.open(url)
    }

    /// Deletes a clip.
    /// - Parameter id: The clip.
    func delete(_ id: Int64) {
        // On the store.
        withStore { store in
            // Delete.
            try await store.delete(id: id)
        }
    }

    /// Pins or unpins a clip.
    /// - Parameter clip: The clip.
    func togglePin(_ clip: ClipSummary) {
        // On the store.
        withStore { store in
            // Flip.
            try await store.setPinned(!clip.isPinned, id: clip.id)
        }
    }

    /// Saves a clip into a list.
    /// - Parameters:
    ///   - id: The clip.
    ///   - listID: The list.
    func save(_ id: Int64, toList listID: Int64) {
        // On the store, then sync.
        withStore(changesSaved: true) { store in
            // Save.
            try await store.save(clipID: id, toList: listID)
        }
        // Confirm.
        show(message: String(localized: "Saved", bundle: .texts))
    }

    /// Rewrites a clip on-device and copies the result (CLIP-11).
    /// - Parameters:
    ///   - clip: The clip.
    ///   - style: How.
    func rewrite(_ clip: ClipSummary, style: RewriteStyle) {
        // Needs text.
        guard let text = clip.text else { return }
        // Spinner.
        model.rewritingID = clip.id
        // Off the main thread.
        context.resources.task { [weak self, engine] in
            // Ask the model.
            do {
                // Rewrite.
                let result = try await AIRewriter.rewrite(text, style: style)
                // Copy and record it.
                await engine?.copyText(result)
                // Confirm.
                self?.show(message: String(localized: "Rewritten and copied", bundle: .texts))
                // Show the new clip.
                self?.reload()
            } catch {
                // Explain.
                self?.show(message: String(localized: "Couldn't rewrite this text.", bundle: .texts))
            }
            // No spinner.
            self?.model.rewritingID = nil
        }
    }

    /// Pastes a saved item.
    /// - Parameter item: The item.
    func pickSaved(_ item: SavedItem) {
        // Saved images and files point at their history clip.
        if let clipID = item.clipID, item.text.isEmpty {
            // Paste the clip.
            pick(clipID, plainText: false)
            // Done.
            return
        }
        // Paste only when wanted and allowed.
        let paste = context.settings[ClipboardSettings.pasteOnPick] && model.canPaste
        // Close the island.
        dismiss()
        // On the engine.
        context.resources.task { [weak self, engine] in
            // Paste the text.
            let pasted = await engine?.pasteText(item.text, pressPaste: paste) ?? false
            // Say "Copied" when it only copied.
            if !pasted { self?.popup(String(localized: "Copied", bundle: .texts)) }
        }
    }

    /// Adds a snippet to the selected list.
    /// - Parameters:
    ///   - text: What it pastes.
    ///   - title: Optional title.
    ///   - abbreviation: Optional abbreviation.
    func addSnippet(text: String, title: String?, abbreviation: String?) {
        // The list.
        let listID = model.selectedListID ?? model.lists.first?.id
        // On the store, then sync.
        withStore(changesSaved: true) { store in
            // The list, or the default one.
            let target: Int64
            // A chosen list.
            if let listID {
                // Use it.
                target = listID
            } else {
                // The default list (made on first use).
                guard let first = try await store.lists().first else { return }
                // Use it.
                target = first.id
            }
            // Add.
            _ = try await store.addSnippet(text: text, title: title, abbreviation: abbreviation, listID: target)
        }
    }

    /// Saves an edited item.
    /// - Parameter item: The item.
    func updateSaved(_ item: SavedItem) {
        // On the store, then sync.
        withStore(changesSaved: true) { store in
            // Save.
            try await store.update(item)
        }
    }

    /// Deletes a saved item.
    /// - Parameter id: The item.
    func deleteSaved(_ id: Int64) {
        // On the store, then sync.
        withStore(changesSaved: true) { store in
            // Delete.
            try await store.deleteSavedItem(id: id)
        }
    }

    /// Makes a list.
    /// - Parameter name: Its name.
    func createList(named name: String) {
        // On the store, then sync.
        withStore(changesSaved: true) { [weak self] store in
            // Create.
            let list = try await store.createList(name: name)
            // Select it.
            self?.model.selectedListID = list.id
        }
    }

    /// Deletes a list.
    /// - Parameter id: The list.
    func deleteList(_ id: Int64) {
        // Deselect it.
        if model.selectedListID == id { model.selectedListID = nil }
        // On the store, then sync.
        withStore(changesSaved: true) { store in
            // Delete.
            try await store.deleteList(id: id)
        }
    }

    /// A clip's thumbnail or link icon.
    /// - Parameter id: The clip.
    func thumbnail(for id: Int64) async -> Data? {
        // The store.
        guard let store = try? await engine?.openStore() else { return nil }
        // The bytes.
        return try? await store.thumbnail(id: id)
    }

    /// Opens Accessibility in System Settings.
    func openAccessibilitySettings() {
        // Close the island so System Settings is visible.
        dismiss()
        // The pane.
        context.permissions.openSystemSettings(for: .accessibility)
    }

    /// The tab or strip appeared or went away.
    /// - Parameter visible: Whether it's on screen.
    func visibilityChanged(_ visible: Bool) {
        // Only changes.
        guard visible != isVisible else { return }
        // Remember.
        isVisible = visible
        // Appeared.
        if visible {
            // Look for a copy made since the last poll.
            context.resources.task { [engine] in
                // Immediate check.
                await engine?.checkNow()
            }
            // Load the list.
            reload()
            // Whether macOS lets us read the clipboard.
            checkPasteboardAccess()
        } else {
            // No passing message on the next open.
            model.message = nil
        }
        // Digits only while visible.
        updateDigitShortcuts()
    }

    /// The search field gained or lost focus.
    /// - Parameter focused: Whether it has focus.
    func searchFocusChanged(_ focused: Bool) {
        // Remember.
        searchFocused = focused
        // Digits type into the field while it has focus.
        updateDigitShortcuts()
    }

    // MARK: Helpers

    /// Runs a store change, then reloads; saved-list changes also sync.
    /// - Parameters:
    ///   - changesSaved: Whether saved lists changed (pushes to iCloud Drive, refreshes snippets).
    ///   - operation: The change.
    private func withStore(
        changesSaved: Bool = false, _ operation: @escaping @MainActor (ClipboardStore) async throws -> Void
    ) {
        // A ledger task.
        context.resources.task { [weak self, engine] in
            // The store.
            guard let store = try? await engine?.openStore() else { return }
            // Run it; failures are logged without contents.
            do {
                // The change.
                try await operation(store)
            } catch {
                // Log.
                self?.context.logger.error(
                    "clipboard store change failed: \(error.localizedDescription, privacy: .public)")
            }
            // Refresh.
            self?.reload()
            // Saved lists changed.
            if changesSaved {
                // Abbreviations may have changed.
                self?.refreshExpansions()
                // Other Macs.
                await self?.sync?.push()
            }
        }
    }

    /// Closes the island and the strip.
    private func dismiss() {
        // The island.
        context.closeIsland()
        // The strip.
        hideStrip()
    }

    /// Shows a short popup on the island.
    /// - Parameter text: What to say.
    private func popup(_ text: String) {
        // A brief popup.
        context.showPopup(IslandPopup(systemImage: "doc.on.clipboard", title: text, duration: 1.5))
    }

    /// Shows a short message in the tab.
    /// - Parameter text: What to say.
    private func show(message text: String) {
        // Show.
        model.message = text
        // Replace a pending reset.
        if let messageToken { context.resources.release(messageToken) }
        // Clear after two seconds.
        messageToken = context.resources.task { [weak self] in
            // Wait, with leeway.
            try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500))
            // Replaced or stopped.
            guard !Task.isCancelled else { return }
            // Clear.
            self?.model.message = nil
        }
    }

    /// Reads whether macOS lets the app read the clipboard (Privacy & Security → Paste from
    /// Other Apps, macOS 15.4 and later), off the main thread.
    private func checkPasteboardAccess() {
        // Only where the setting exists.
        guard #available(macOS 15.4, *) else { return }
        // Off the main thread.
        context.resources.task { [weak self] in
            // The behavior, as a plain value.
            let raw = await Task.detached { NSPasteboard.general.accessBehavior.rawValue }.value
            // Map it to a note.
            self?.model.pasteboardAccessNote = Self.accessNote(forBehavior: raw)
        }
    }

    /// The note for a pasteboard access behavior, or nil when reading is allowed.
    /// - Parameter raw: `NSPasteboard.AccessBehavior.rawValue`.
    static func accessNote(forBehavior raw: Int) -> String? {
        // Per behavior.
        switch raw {
        // Ask each time.
        case 1:
            return String(
                localized:
                    "macOS asks before each read. Choose Always Allow in Privacy & Security → Paste from Other Apps.",
                bundle: .texts)
        // Denied.
        case 3:
            return String(
                localized:
                    "macOS blocks reading the clipboard. Allow it in Privacy & Security → Paste from Other Apps.",
                bundle: .texts)
        // Default or always allow.
        default:
            return nil
        }
    }

    /// Registers or removes the 1–9 hotkeys: only while the history is on screen and the search
    /// field doesn't have focus.
    private func updateDigitShortcuts() {
        // Whether they're wanted.
        let wanted = isVisible && !searchFocused && model.pane == .history
        // Already in that state.
        guard wanted == digitTokens.isEmpty else { return }
        // Wanted: register each.
        if wanted {
            // Each digit.
            for (index, key) in Self.digitKeys.enumerated() {
                // The bare key.
                let shortcut = KeyboardShortcuts.Shortcut(key, modifiers: [])
                // Listen while registered.
                let token = context.resources.task { [weak self] in
                    // Each press.
                    for await event in KeyboardShortcuts.events(for: shortcut) where event == .keyDown {
                        // Paste that clip.
                        self?.pickIndex(index)
                    }
                }
                // Keep it.
                digitTokens.append(token)
            }
        } else {
            // Unregister each.
            for token in digitTokens {
                // Cancelling the loop unregisters the hotkey.
                context.resources.release(token)
            }
            // Forget them.
            digitTokens = []
        }
    }

    /// Pastes the clip at a position.
    /// - Parameter index: 0 for the newest.
    private func pickIndex(_ index: Int) {
        // Only existing clips.
        guard index < model.clips.count else { return }
        // Paste it.
        pick(model.clips[index].id, plainText: false)
    }

    // MARK: Text expansion

    /// Starts or stops listening for abbreviations (CLIP-10).
    private func updateExpansion() {
        // Wanted when on and Input Monitoring is granted.
        let wanted = context.settings[ClipboardSettings.textExpansion] && KeyEventTap.hasListenAccess()
        // Already in that state.
        guard wanted == expansionTokens.isEmpty else { return }
        // Stop.
        guard wanted else {
            // Release the listener and the subscription.
            for token in expansionTokens {
                // Release.
                context.resources.release(token)
            }
            // Forget them.
            expansionTokens = []
            // Forget typed text.
            matcher.reset()
            // Done.
            return
        }
        // Subscribe to the shared tap.
        guard let subscription = KeyEventTap.shared.subscribe() else { return }
        // Read strokes.
        let listener = context.resources.task { [weak self] in
            // Each stroke.
            for await stroke in subscription.strokes {
                // Match.
                self?.handle(stroke)
            }
        }
        // Unsubscribe on release.
        let unsubscribe = context.resources.track(.registration) {
            // The tap goes away with its last subscriber.
            KeyEventTap.shared.unsubscribe(subscription.id)
        }
        // Keep both.
        expansionTokens = [listener, unsubscribe]
        // Load the abbreviations.
        refreshExpansions()
    }

    /// Loads snippet abbreviations into the matcher.
    private func refreshExpansions() {
        // Only while expanding.
        guard !expansionTokens.isEmpty else { return }
        // From the store.
        context.resources.task { [weak self, engine] in
            // The store.
            guard let store = try? await engine?.openStore() else { return }
            // The abbreviations.
            let expansions = (try? await store.expansions()) ?? []
            // Into the matcher.
            self?.matcher.setExpansions(expansions)
        }
    }

    /// Feeds one key stroke to the matcher.
    /// - Parameter stroke: The stroke.
    private func handle(_ stroke: KeyStroke) {
        // Shortcuts and caret moves break a word.
        if stroke.hasCommandModifiers || stroke.movesCaret {
            // Start over.
            matcher.reset()
            // Done.
            return
        }
        // Backspace.
        if stroke.isDeleteBackward {
            // Drop the last character.
            matcher.deleteBackward()
            // Done.
            return
        }
        // A match.
        guard let expansion = matcher.type(stroke.characters) else { return }
        // Start over after expanding.
        matcher.reset()
        // Replace it.
        context.resources.task { [engine] in
            // Delete, paste, restore.
            await engine?.expand(expansion)
        }
    }

    // MARK: Sync

    /// Starts or stops the iCloud Drive sync (CLIP-09).
    private func updateSync() {
        // Wanted.
        let wanted = context.settings[ClipboardSettings.syncSaved]
        // Off: stop.
        guard wanted else {
            // The running sync.
            if let sync {
                // Stop its watch.
                context.resources.task {
                    // Stop.
                    await sync.stop()
                }
            }
            // Forget it.
            sync = nil
            // Done.
            return
        }
        // Already running.
        guard sync == nil else { return }
        // iCloud Drive must be on.
        guard let folder = SavedSync.defaultFolder else {
            // Explain in the log.
            context.logger.notice("clipboard sync: iCloud Drive is off")
            // Done.
            return
        }
        // Start.
        context.resources.task { [weak self, engine, logger = context.logger] in
            // The store.
            guard let store = try? await engine?.openStore() else { return }
            // The sync.
            let sync = SavedSync(folder: folder, store: store, logger: logger) { [weak self] in
                // Another Mac changed something.
                self?.reload()
                // Abbreviations may have changed.
                self?.refreshExpansions()
            }
            // Turned off or stopped meanwhile.
            guard !Task.isCancelled, let self, self.sync == nil else { return }
            // Keep it.
            self.sync = sync
            // First round trip and folder watch.
            await sync.start()
        }
    }

    // MARK: Settings actions

    /// How many clips are stored.
    func historyCount() async -> Int {
        // The store.
        guard let store = try? await engine?.openStore() else { return 0 }
        // Count.
        return (try? await store.count()) ?? 0
    }

    /// Deletes every clip except pinned ones.
    func clearHistory() async {
        // The store.
        guard let store = try? await engine?.openStore() else { return }
        // Clear.
        _ = try? await store.clearHistory()
        // Refresh.
        reload()
    }

    /// Imports history from another clipboard manager (CLIP-03), read-only.
    /// - Parameter source: Maccy or Alfred.
    /// - Returns: How many clips were added.
    func importHistory(from source: ImportSource) async throws -> Int {
        // Its database.
        guard let url = source.existingPath() else { return 0 }
        // The rules.
        let configuration = configuration()
        // Read off the main thread.
        let clips = try await Task.detached {
            // Copy and read read-only.
            try HistoryImporter.read(source, at: url, policy: configuration.policy)
        }.value
        // The store.
        guard let store = try await engine?.openStore() else { return 0 }
        // Add.
        let added = try await store.importClips(clips, limit: configuration.historyLimit)
        // Log the count only.
        context.logger.info("clipboard imported \(added, privacy: .public) clips")
        // Refresh.
        reload()
        // Done.
        return added
    }
}
