// AppKit provides NSWorkspace, NSOpenPanel and Host names.
import AppKit
// NotchKit provides the Feature protocol, tabs, activities and settings.
import NotchKit
// SwiftUI provides AnyView.
import SwiftUI

/// The file shelf (FILE-01…10): drop files on the island to keep copies handy, drag them out to
/// any app (several at once), AirDrop them, convert, compress, zip, merge or make GIFs, and
/// receive from nearby LocalSend devices. New screenshots and files in chosen folders can land
/// here on their own.
///
/// Copies live in the app's own folder; removing or clearing never touches the originals.
@MainActor
final class ShelfFeature: Feature, ShelfModelDelegate {
    /// Stable key; also names its on/off setting `feature.shelf.enabled`.
    static let id: FeatureID = "shelf"
    /// Shown in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Shelf", bundle: .module)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Drop files on the island to keep them handy, then drag them out, AirDrop or convert them.",
            bundle: .module)
    }
    /// On for a fresh install: dropping onto the island needs no permission and costs nothing idle.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// The tab's ID.
    static let tabID = "shelf"
    /// The LocalSend request activity's ID.
    static let offerActivityID = "shelf.offer"
    /// How long a LocalSend request waits for an answer.
    static let offerTimeout: Duration = .seconds(60)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the views show.
    let model = ShelfModel()
    /// The copies and their index.
    private let store: ShelfStore
    /// Whether the index was read.
    private var isLoaded = false
    /// The folder watch for auto-add folders and screenshots.
    private var watcherToken: ResourceLedger.Token?
    /// Paths added recently, so repeated events don't add twice.
    private var recentPaths: [String: Date] = [:]
    /// The LocalSend receiver, while on.
    private var localSend: LocalSendServer?
    /// The LocalSend announcer, while on.
    private var discovery: LocalSendDiscovery?
    /// The answer a LocalSend request is waiting for.
    private var offerContinuation: CheckedContinuation<Bool, Never>?
    /// The request's timeout.
    private var offerTimeoutToken: ResourceLedger.Token?
    /// The pending message reset.
    private var messageToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
        // The default shelf folder (a temporary one if Application Support is missing).
        store = ShelfStore(
            root: ShelfStore.defaultRoot ?? FileManager.default.temporaryDirectory.appending(path: "Shelf"))
    }

    /// Adds the tab and the island drop target; nothing is read from disk until the shelf is shown.
    func start() async throws {
        // The views call back here.
        model.delegate = self
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Shelf", bundle: .module), systemImage: "tray.full",
                order: 45, preferredHeight: 200
            ) { [model] in
                // The tab.
                ShelfTabView(model: model)
            })
        // Files dropped on the island open the shelf and land here.
        context.setFileDropTarget(
            IslandFileDropTarget(tabID: Self.tabID) { [weak self] urls in
                // Copy them in.
                self?.add(urls, source: .dropped)
            })
        // Files from other features (incoming AirDrop).
        context.resources.observe(
            ShelfInbox.notification,
            extract: { notification in
                // The files and their source.
                (
                    notification.userInfo?[ShelfInbox.urlsKey] as? [URL] ?? [],
                    notification.userInfo?[ShelfInbox.sourceKey] as? String ?? ""
                )
            },
            handler: { [weak self] payload in
                // Copy them in.
                self?.add(payload.0, source: ShelfSource(rawValue: payload.1) ?? .dropped)
            })
        // Settings that start or stop watchers and the receiver.
        context.onSettingChange(ShelfSettings.autoAddFolders) { [weak self] _ in self?.updateWatcher() }
        // Screenshots.
        context.onSettingChange(ShelfSettings.screenshots) { [weak self] _ in self?.updateWatcher() }
        // LocalSend.
        context.onSettingChange(ShelfSettings.localSend) { [weak self] _ in self?.restartLocalSend() }
        // Its name.
        context.onSettingChange(ShelfSettings.localSendName) { [weak self] _ in self?.restartLocalSend() }
        // Watch folders when asked to.
        updateWatcher()
        // Listen for LocalSend when asked to.
        updateLocalSend()
        // Note the start.
        context.logger.info("shelf started")
    }

    /// Stops watchers and the receiver and removes the tab.
    func stop() async {
        // Decline a waiting request.
        answerOffer(false)
        // The tab, drop target, observers, watchers and tasks.
        context.resources.releaseAll()
        // Forget the tokens.
        watcherToken = nil
        // And the timeout.
        offerTimeoutToken = nil
        // And the message timer.
        messageToken = nil
        // Stop announcing.
        discovery?.stop()
        // Forget it.
        discovery = nil
        // Stop listening.
        await localSend?.stop()
        // Forget it.
        localSend = nil
        // Read the index again next time.
        isLoaded = false
        // Empty the view.
        model.items = []
        // No selection.
        model.selection = []
        // Note the stop.
        context.logger.info("shelf stopped")
    }

    // MARK: Items

    /// Loads the index the first time the shelf is shown.
    func appeared() {
        // Once per start.
        guard !isLoaded else { return }
        // Loaded now.
        isLoaded = true
        // Read off the main thread.
        context.resources.task { [weak self, store] in
            // The items.
            let items = await store.load()
            // Show them.
            self?.model.items = items
        }
    }

    /// Re-reads the items from the store.
    private func refresh() {
        // On the store.
        context.resources.task { [weak self, store] in
            // The items.
            let items = await store.items
            // Show them.
            self?.model.items = items
            // Drop selections of removed items.
            self?.model.selection.formIntersection(items.map(\.id))
        }
    }

    /// Copies files onto the shelf.
    /// - Parameters:
    ///   - urls: The originals.
    ///   - source: How they came.
    private func add(_ urls: [URL], source: ShelfSource) {
        // Nothing.
        guard !urls.isEmpty else { return }
        // The index counts as loaded from here on.
        isLoaded = true
        // Copy off the main thread.
        context.resources.task { [weak self, store] in
            // Load first, so existing items stay.
            await store.load()
            // Copy.
            do {
                // Add.
                let added = try await store.add(urls, source: source)
                // Log the count only.
                self?.context.logger.info("shelf added \(added.count, privacy: .public) files")
            } catch {
                // Explain.
                self?.show(message: String(localized: "Couldn't add that file.", bundle: .module))
            }
            // Show them.
            self?.refresh()
        }
    }

    /// The copy's location.
    /// - Parameter item: The item.
    func url(for item: ShelfItem) -> URL {
        // From the store.
        store.url(for: item)
    }

    /// The copies' locations for items, in shelf order.
    /// - Parameter ids: The items.
    private func urls(for ids: Set<UUID>) -> [URL] {
        // Shelf order.
        model.items.filter { ids.contains($0.id) }.map(store.url(for:))
    }

    /// Opens the file picker (click-to-browse).
    func browse() {
        // Close the island so the panel isn't hidden behind it.
        context.closeIsland()
        // The panel.
        let panel = NSOpenPanel()
        // Files and folders.
        panel.canChooseDirectories = true
        // Several.
        panel.allowsMultipleSelection = true
        // The button.
        panel.prompt = String(localized: "Add to Shelf", bundle: .module)
        // Bring the app forward for the panel.
        NSApp.activate()
        // Show it.
        panel.begin { [weak self] response in
            // Chosen.
            guard response == .OK else { return }
            // The files.
            let urls = panel.urls
            // On the main actor.
            MainActor.assumeIsolated {
                // Copy them in.
                self?.add(urls, source: .browsed)
            }
        }
    }

    /// Opens a file with its default app.
    /// - Parameter item: The item.
    func open(_ item: ShelfItem) {
        // Hand it to macOS.
        NSWorkspace.shared.open(store.url(for: item))
    }

    /// Shows the copy in Finder.
    /// - Parameter item: The item.
    func reveal(_ item: ShelfItem) {
        // Finder.
        NSWorkspace.shared.activateFileViewerSelecting([store.url(for: item)])
    }

    /// Removes items and their copies.
    /// - Parameter ids: The items.
    func remove(_ ids: Set<UUID>) {
        // On the store.
        context.resources.task { [weak self, store] in
            // Remove.
            try? await store.remove(ids)
            // Show the rest.
            self?.refresh()
        }
    }

    /// Removes every copy (never the originals).
    func clear() {
        // On the store.
        context.resources.task { [weak self, store] in
            // Clear.
            try? await store.clear()
            // Empty.
            self?.refresh()
        }
    }

    /// A drag out ended: the copies leave the shelf unless the user keeps them.
    /// - Parameters:
    ///   - ids: The dragged items.
    ///   - dropped: Whether something accepted them.
    func dragEnded(_ ids: Set<UUID>, dropped: Bool) {
        // Kept, or dropped nowhere.
        guard dropped, !context.settings[ShelfSettings.keepAfterDragOut] else { return }
        // Remove.
        remove(ids)
    }

    /// Opens macOS's AirDrop sheet (FILE-02). Never sends without the user picking a device.
    /// - Parameter ids: The items.
    func airDrop(_ ids: Set<UUID>) {
        // The files.
        let urls = urls(for: ids)
        // Something to send.
        guard !urls.isEmpty else { return }
        // AirDrop off or unavailable.
        guard AirDrop.canSend(urls) else {
            // Explain.
            show(message: String(localized: "AirDrop isn't available.", bundle: .module))
            // Done.
            return
        }
        // The sheet.
        AirDrop.send(urls)
    }

    // MARK: Tools

    /// Converts images (FILE-05).
    /// - Parameters:
    ///   - ids: The images.
    ///   - format: The new format.
    func convert(_ ids: Set<UUID>, to format: ImageFormat) {
        // The files.
        let inputs = urls(for: ids)
        // Run.
        runTool(String(localized: "Converting…", bundle: .module)) { folder in
            // Each image.
            try inputs.map { try ImageTools.convert($0, to: format, in: folder) }
        }
    }

    /// Compresses images (FILE-06).
    /// - Parameter ids: The images.
    func compress(_ ids: Set<UUID>) {
        // The files.
        let inputs = urls(for: ids)
        // The target.
        let target = context.settings[ShelfSettings.compressTarget]
        // Run.
        runTool(String(localized: "Compressing…", bundle: .module)) { folder in
            // Each image.
            try inputs.map { try ImageTools.compress($0, targetBytes: target, in: folder) }
        }
    }

    /// Zips items (FILE-07).
    /// - Parameter ids: The items.
    func zip(_ ids: Set<UUID>) {
        // The files.
        let inputs = urls(for: ids)
        // Run.
        runTool(String(localized: "Zipping…", bundle: .module)) { folder in
            // One archive.
            [try await ArchiveTools.zip(inputs, in: folder)]
        }
    }

    /// Unzips an archive (FILE-07).
    /// - Parameter item: The archive.
    func unzip(_ item: ShelfItem) {
        // The file.
        let input = store.url(for: item)
        // Run.
        runTool(String(localized: "Unzipping…", bundle: .module)) { folder in
            // One folder.
            [try await ArchiveTools.unzip(input, in: folder)]
        }
    }

    /// Merges PDFs in shelf order (FILE-08).
    /// - Parameter ids: The PDFs.
    func mergePDFs(_ ids: Set<UUID>) {
        // The files.
        let inputs = urls(for: ids)
        // Run.
        runTool(String(localized: "Merging…", bundle: .module)) { folder in
            // One document.
            [try PDFMerger.merge(inputs, in: folder)]
        }
    }

    /// Makes a GIF from a video (FILE-09).
    /// - Parameter item: The video.
    func makeGIF(_ item: ShelfItem) {
        // The file.
        let input = store.url(for: item)
        // The width.
        let width = context.settings[ShelfSettings.gifWidth]
        // Run.
        runTool(String(localized: "Making GIF…", bundle: .module)) { folder in
            // One GIF.
            [try await GIFMaker.makeGIF(from: input, width: width, in: folder)]
        }
    }

    /// Runs a tool off the main thread and puts its output where the settings say (FILE-10).
    /// - Parameters:
    ///   - label: What's shown while it runs.
    ///   - work: Writes into the folder it's given and returns the new files.
    private func runTool(_ label: String, work: @escaping @Sendable (URL) async throws -> [URL]) {
        // Spinner.
        model.busy = label
        // The output folder, or nil for the shelf.
        let destination = OutputLocation.url(
            for: context.settings[ShelfSettings.outputFolder],
            customPath: context.settings[ShelfSettings.customOutputPath],
            home: FileManager.default.homeDirectoryForCurrentUser)
        // Off the main thread.
        context.resources.task { [weak self, store] in
            // Run.
            do {
                // Where it writes: the chosen folder or a new shelf folder.
                let folder: URL
                // The chosen folder.
                if let destination {
                    // Use it.
                    folder = destination
                } else {
                    // A new folder on the shelf.
                    folder = try await store.newFolder()
                }
                // The tool.
                let outputs = try await Task.detached { try await work(folder) }.value
                // Onto the shelf when that's the destination.
                if destination == nil {
                    // Each output in its own folder, so removing one never takes another.
                    for (index, output) in outputs.enumerated() {
                        // The first stays where it is.
                        let placed = index == 0 ? output : try await Self.moveToOwnFolder(output, store: store)
                        // Adopt it.
                        try await store.adopt(placed, source: .made)
                    }
                    // Show it.
                    self?.refresh()
                } else if let first = outputs.first {
                    // Say where it went.
                    self?.show(
                        message: String(
                            localized: "Saved to \(first.deletingLastPathComponent().lastPathComponent)",
                            bundle: .module))
                }
            } catch {
                // Explain without file names in the log.
                self?.context.logger.error(
                    "shelf tool failed: \(String(describing: type(of: error)), privacy: .public)")
                // And in the tab.
                self?.show(message: String(localized: "That didn't work for these files.", bundle: .module))
            }
            // No spinner.
            self?.model.busy = nil
        }
    }

    /// Moves a file inside the shelf folder into a new folder of its own.
    /// - Parameters:
    ///   - url: The file.
    ///   - store: The store.
    private static func moveToOwnFolder(_ url: URL, store: ShelfStore) async throws -> URL {
        // A new folder.
        let folder = try await store.newFolder()
        // The new place.
        let destination = folder.appending(path: url.lastPathComponent)
        // Move.
        try FileManager.default.moveItem(at: url, to: destination)
        // Done.
        return destination
    }

    // MARK: Folders and screenshots

    /// Starts or stops the folder watch for auto-add folders and screenshots (FILE-01, FILE-04).
    private func updateWatcher() {
        // Stop the current one.
        if let watcherToken { context.resources.release(watcherToken) }
        // Forget it.
        watcherToken = nil
        // The chosen folders.
        let folders = context.settings[ShelfSettings.autoAddFolders]
        // The screenshot folder, when on.
        let screenshots = context.settings[ShelfSettings.screenshots] ? ScreenshotDetector.folder().path : nil
        // Everything to watch.
        let paths = folders + (screenshots.map { [$0] } ?? [])
        // Nothing.
        guard !paths.isEmpty else { return }
        // FSEvents, batched over a second.
        let watcher = FolderWatcher(paths: paths) { [weak self] events in
            // New files.
            let created = events.filter { $0.isFile && $0.isNewOrRenamed && !$0.isRemoved }.map(\.path)
            // Nothing new.
            guard !created.isEmpty else { return }
            // On the main actor.
            Task { @MainActor in
                // Handle.
                self?.folderChanged(created, folders: folders, screenshots: screenshots)
            }
        }
        // Start.
        watcher.start()
        // Stopped with the feature.
        watcherToken = context.resources.track(.observer) {
            // Stop.
            watcher.stop()
        }
    }

    /// New files appeared in a watched folder.
    /// - Parameters:
    ///   - paths: The files.
    ///   - folders: The auto-add folders.
    ///   - screenshots: The screenshot folder, if watched.
    private func folderChanged(_ paths: [String], folders: [String], screenshots: String?) {
        // Forget old entries.
        recentPaths = recentPaths.filter { Date().timeIntervalSince($0.value) < 30 }
        // Each new file once.
        for path in Set(paths) where recentPaths[path] == nil {
            // As a URL.
            let url = URL(fileURLWithPath: path)
            // Its folder, resolved.
            let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
            // Skip hidden and unfinished files, and files already gone.
            guard !ScreenshotDetector.isTemporary(url.lastPathComponent),
                FileManager.default.fileExists(atPath: path)
            else { continue }
            // A screenshot in the screenshot folder.
            let isScreenshot =
                screenshots.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == parent } == true
                && ScreenshotDetector.isScreenshot(url)
            // Directly inside a chosen folder.
            let isAutoAdd = folders.contains { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == parent }
            // Neither.
            guard isScreenshot || isAutoAdd else { continue }
            // Remember it.
            recentPaths[path] = Date()
            // Add once its size stops changing.
            addWhenSettled(url, source: isScreenshot ? .screenshot : .folder)
        }
    }

    /// Adds a file after its size has stayed the same for a second (copies still being written).
    /// - Parameters:
    ///   - url: The file.
    ///   - source: How it came.
    private func addWhenSettled(_ url: URL, source: ShelfSource) {
        // A ledger task.
        context.resources.task { [weak self] in
            // The size before.
            var size = Self.size(of: url)
            // Up to ten checks.
            for _ in 0..<10 {
                // Wait a second, with leeway.
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
                // Stopped.
                guard !Task.isCancelled else { return }
                // The size now.
                let now = Self.size(of: url)
                // Settled.
                if now == size, now != nil { break }
                // Not yet.
                size = now
            }
            // Gone meanwhile.
            guard size != nil else { return }
            // Add.
            self?.add([url], source: source)
        }
    }

    /// A file's size, or nil if it's gone.
    /// - Parameter url: The file.
    nonisolated private static func size(of url: URL) -> Int? {
        // From the attributes.
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    // MARK: LocalSend

    /// Restarts the receiver (name or switch changed).
    private func restartLocalSend() {
        // Stop the old one.
        stopLocalSend()
        // Start if on.
        updateLocalSend()
    }

    /// Stops the receiver and the announcer.
    private func stopLocalSend() {
        // Decline a waiting request.
        answerOffer(false)
        // Stop announcing.
        discovery?.stop()
        // Forget it.
        discovery = nil
        // The server.
        if let localSend {
            // Stop it.
            context.resources.task {
                // Stop.
                await localSend.stop()
            }
        }
        // Forget it.
        localSend = nil
    }

    /// Starts the receiver when the setting is on (FILE-03).
    private func updateLocalSend() {
        // Off, or already running.
        guard context.settings[ShelfSettings.localSend], localSend == nil else { return }
        // The name, or this Mac's.
        let name = context.settings[ShelfSettings.localSendName].nilIfBlank ?? Host.current().localizedName ?? "Mac"
        // Our description, with a new identity for this run.
        let device = LocalSendDevice(
            alias: name, version: LocalSend.version, deviceModel: "Mac", deviceType: "desktop",
            fingerprint: UUID().uuidString, port: Int(LocalSend.port), protocol: "http", download: false)
        // Files arrive inside the shelf folder.
        let staging = store.root.appending(path: "Incoming", directoryHint: .isDirectory)
        // The server.
        let server = LocalSendServer(
            device: device, staging: staging, logger: context.logger,
            decide: { [weak self] offer in
                // Ask the user.
                await self?.ask(offer) ?? false
            },
            onReceived: { [weak self] url, alias in
                // Put it on the shelf.
                await self?.received(url, from: alias)
            })
        // Keep it.
        localSend = server
        // The announcer.
        let discovery = LocalSendDiscovery(device: device)
        // Keep it.
        self.discovery = discovery
        // Start both.
        context.resources.task { [weak self] in
            // Listen and announce.
            do {
                // The HTTP server.
                try await server.start()
                // The multicast announcer.
                try discovery.start()
            } catch {
                // Log.
                self?.context.logger.error("localsend failed to start: \(error.localizedDescription, privacy: .public)")
                // Explain.
                self?.show(message: String(localized: "LocalSend couldn't start.", bundle: .module))
            }
        }
    }

    /// Asks the user about a LocalSend request and waits for the answer (or a minute).
    /// - Parameter offer: The request.
    func ask(_ offer: LocalSendOffer) async -> Bool {
        // One question at a time.
        answerOffer(false)
        // Show it in the tab.
        model.offer = offer
        // And on the closed island.
        showOfferActivity(offer)
        // Wait for the answer.
        return await withCheckedContinuation { continuation in
            // Kept until answered.
            offerContinuation = continuation
            // Decline after the timeout.
            offerTimeoutToken = context.resources.task { [weak self] in
                // Wait.
                try? await Task.sleep(for: Self.offerTimeout, tolerance: .seconds(2))
                // Answered meanwhile.
                guard !Task.isCancelled else { return }
                // Decline.
                self?.answerOffer(false)
            }
        }
    }

    /// Answers the waiting LocalSend request.
    /// - Parameter accept: The answer.
    func answerOffer(_ accept: Bool) {
        // Cancel the timeout.
        if let offerTimeoutToken { context.resources.release(offerTimeoutToken) }
        // Forget it.
        offerTimeoutToken = nil
        // The waiting request.
        let continuation = offerContinuation
        // Forget it.
        offerContinuation = nil
        // Hide the question.
        model.offer = nil
        // And the activity.
        context.hideActivity(id: Self.offerActivityID)
        // Answer.
        continuation?.resume(returning: accept)
    }

    /// Shows the request on the closed island, with Accept and Decline on hover.
    /// - Parameter offer: The request.
    private func showOfferActivity(_ offer: LocalSendOffer) {
        // The activity.
        context.showActivity(
            LiveActivity(
                id: Self.offerActivityID, priority: ActivityPriority(rawValue: 450), tabID: Self.tabID,
                wingWidth: 30, expandedSize: CGSize(width: 420, height: 60),
                leading: { OfferWing() },
                trailing: { Text("\(offer.fileNames.count)").monospacedDigit() },
                minimal: { OfferWing() },
                expanded: { [model] in
                    // The banner.
                    AnyView(OfferBanner(model: model, offer: offer).padding(.horizontal, 12))
                }))
    }

    /// Puts a received file on the shelf.
    /// - Parameters:
    ///   - url: The file in the staging folder.
    ///   - alias: The sender.
    func received(_ url: URL, from alias: String) async {
        // In its own folder, then on the shelf.
        do {
            // Move.
            let placed = try await Self.moveToOwnFolder(url, store: store)
            // Adopt.
            try await store.adopt(placed, source: .localSend)
        } catch {
            // Log.
            context.logger.error("localsend file couldn't be shelved")
            // Done.
            return
        }
        // Show it.
        refresh()
        // Tell the user.
        context.showPopup(
            IslandPopup(
                systemImage: "tray.and.arrow.down",
                title: String(localized: "Received from \(alias)", bundle: .module), alert: .files))
    }

    // MARK: Messages

    /// Shows a short message in the tab.
    /// - Parameter text: What to say.
    private func show(message text: String) {
        // Show.
        model.message = text
        // Replace a pending reset.
        if let messageToken { context.resources.release(messageToken) }
        // Clear after three seconds.
        messageToken = context.resources.task { [weak self] in
            // Wait, with leeway.
            try? await Task.sleep(for: .seconds(3), tolerance: .milliseconds(500))
            // Replaced or stopped.
            guard !Task.isCancelled else { return }
            // Clear.
            self?.model.message = nil
        }
    }
}

/// Blank-string helper.
extension String {
    /// nil when empty or only spaces.
    var nilIfBlank: String? {
        // Trimmed.
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
