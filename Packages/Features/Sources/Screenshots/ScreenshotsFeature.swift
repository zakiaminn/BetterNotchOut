import AppKit
import NotchKit
import Observation
import SwiftUI
import SystemBridge

/// The Screenshots feature's own settings (the shared capture options are in `CaptureSettings`).
enum ScreenshotsSettings {
    /// Which app takes screenshots: `builtIn`, `shottr` or `cleanShot`.
    static let engine = SettingKey<String>("screenshots.engine", default: ScreenshotEngine.builtIn.rawValue)
    /// The file type: `png` or `jpg`.
    static let format = SettingKey<String>("screenshots.format", default: "png")
}

/// What kind of capture to take.
enum CaptureKind: String, CaseIterable, Sendable {
    /// A dragged-out area.
    case area
    /// One window.
    case window
    /// A whole display.
    case screen
    /// An area scrolled and stitched into one tall picture.
    case scrolling
}

/// The app that takes screenshots.
enum ScreenshotEngine: String, CaseIterable, Sendable {
    /// BetterNotchOut itself.
    case builtIn
    /// Shottr, through its URL scheme (turned on in Shottr's Advanced settings).
    case shottr
    /// CleanShot X, through its URL scheme.
    case cleanShot

    /// The app's name, for messages.
    var appName: String {
        // Each one.
        switch self {
        // This app.
        case .builtIn: "BetterNotchOut"
        // Shottr.
        case .shottr: "Shottr"
        // CleanShot X.
        case .cleanShot: "CleanShot X"
        }
    }

    /// The URL that asks the app for a kind of capture, from each app's published URL scheme.
    /// - Parameter kind: The capture.
    func url(for kind: CaptureKind) -> URL? {
        // Each app's commands.
        switch self {
        // Handled here.
        case .builtIn: return nil
        // Shottr has no window command; its area grab lets you click a window.
        case .shottr:
            // The command for each kind.
            let path = [
                "area": "grab/area", "window": "grab/area", "screen": "grab/fullscreen", "scrolling": "grab/scrolling",
            ][kind.rawValue]
            // Built.
            return path.flatMap { URL(string: "shottr://\($0)") }
        // CleanShot X has one for each.
        case .cleanShot:
            // The command for each kind.
            let path = [
                "area": "capture-area", "window": "capture-window", "screen": "capture-fullscreen",
                "scrolling": "scrolling-capture",
            ][kind.rawValue]
            // Built.
            return path.flatMap { URL(string: "cleanshot://\($0)") }
        }
    }
}

/// A saved screenshot listed in the tab.
struct RecentCapture: Codable, Equatable, Identifiable, Sendable {
    /// Its identity.
    var id = UUID()
    /// The file's path.
    var path: String
    /// When it was taken.
    var date: Date

    /// The file's URL.
    var url: URL {
        // A file URL.
        URL(fileURLWithPath: path)
    }
}

/// What the tab shows.
@MainActor
@Observable
final class ScreenshotsModel {
    /// Recent screenshots, newest first.
    var recent: [RecentCapture] = []
    /// Whether Screen Recording is allowed.
    var allowed = true
    /// The last problem, shown until the next capture.
    var problem: String?
    /// Whether a capture is under way.
    var isBusy = false
    /// The scrolling capture's progress, while one runs.
    var scrollingHeight: Int?
    /// Goes up when a file is edited, so thumbnails reload.
    var revision = 0
}

/// What the feature needs from the outside world, so tests can stand in for the screen.
struct ScreenshotsEnvironment {
    /// Takes the pictures.
    var capturer: any ScreenCapturing
    /// Lets the person pick an area, window or display.
    var pick: @MainActor (CapturePickerMode, [CapturableWindow]) async -> CaptureSelection?
    /// Opens a URL; false when no app handles it.
    var openURL: @MainActor (URL) -> Bool
    /// Scrolls the content under a point by some pixels (for scrolling captures); false if not allowed.
    var scroll: @MainActor (CGPoint, Int) -> Bool
    /// The current time.
    var now: @Sendable () -> Date
    /// The app in front's name.
    var frontApp: @MainActor () -> String
    /// Where recent screenshots are listed.
    var recentFile: FeatureDataFile<[RecentCapture]>
    /// How long a scrolling capture waits for the page to draw after each scroll.
    var scrollDelay: Duration = .milliseconds(280)

    /// The real world.
    @MainActor static var live: ScreenshotsEnvironment {
        // Each piece.
        ScreenshotsEnvironment(
            capturer: ScreenCaptureKitCapturer(),
            pick: { mode, windows in await CapturePicker.pick(mode, windows: windows) },
            openURL: { url in
                // Only if some app handles it.
                guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return false }
                // Open it.
                return NSWorkspace.shared.open(url)
            },
            scroll: { point, pixels in ScrollPoster.scroll(at: point, pixels: pixels) },
            now: { Date() },
            frontApp: { NSWorkspace.shared.frontmostApplication?.localizedName ?? "" },
            recentFile: FeatureDataFile(feature: ScreenshotsFeature.id, name: "recent.json"))
    }
}

/// Screenshots of an area, a window or a display, with markup, framing and a watermark.
@MainActor
final class ScreenshotsFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "screenshots"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Screenshots", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Capture an area, a window or the screen, then mark it up, frame it and save it.",
            bundle: .texts)
    }

    /// The area shortcut.
    static let areaShortcut = FeatureShortcut(id, "captureArea")
    /// The window shortcut.
    static let windowShortcut = FeatureShortcut(id, "captureWindow")
    /// The screen shortcut.
    static let screenShortcut = FeatureShortcut(id, "captureScreen")
    /// The scrolling shortcut.
    static let scrollingShortcut = FeatureShortcut(id, "captureScrolling")
    /// How many recent screenshots the tab keeps.
    static let recentLimit = 12
    /// The running instance, for the settings page.
    static weak var running: ScreenshotsFeature?

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    let environment: ScreenshotsEnvironment
    /// What the tab shows.
    let model = ScreenshotsModel()
    /// Captures taken this run, for `{n}`.
    private var counter = 0
    /// The scrolling capture under way, to stop it.
    private var scrollingTask: Task<Void, Never>?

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
    init(context: FeatureContext, environment: ScreenshotsEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Adds the tab, header button and shortcuts, and loads the recent list.
    func start() async throws {
        // Screen Recording, asked for on first use.
        context.permissions.register(.screenRecording)
        // Whether it's allowed now (never prompts).
        model.allowed = environment.capturer.isAllowed()
        // The recent list, without files that are gone.
        model.recent = (environment.recentFile.load() ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
        // The tab.
        context.addTab(
            IslandTab(
                id: "screenshots", title: String(localized: "Capture", bundle: .texts),
                systemImage: "camera.viewfinder", preferredHeight: 150
            ) { [model, weak self] in
                // The tab's view.
                ScreenshotsView(
                    model: model, onCapture: { self?.capture($0) }, onStopScrolling: { self?.stopScrolling() },
                    onEdit: { self?.edit($0) }, onCopy: { self?.copy($0) }, onReveal: { self?.reveal($0) },
                    onDelete: { self?.delete($0) }, onAllow: { self?.requestAccess() })
            })
        // A header button for an area capture.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "screenshots.area", title: String(localized: "Capture an area", bundle: .texts),
                systemImage: "camera.viewfinder"
            ) { [weak self] _ in self?.capture(.area) })
        // The shortcuts.
        context.onShortcut(Self.areaShortcut) { [weak self] in self?.capture(.area) }
        // Window.
        context.onShortcut(Self.windowShortcut) { [weak self] in self?.capture(.window) }
        // Screen.
        context.onShortcut(Self.screenShortcut) { [weak self] in self?.capture(.screen) }
        // Scrolling.
        context.onShortcut(Self.scrollingShortcut) { [weak self] in self?.capture(.scrolling) }
        // A scrolling capture stops with the feature.
        context.resources.track(.task) { [weak self] in
            // Stop it.
            self?.scrollingTask?.cancel()
            // Forget it.
            self?.scrollingTask = nil
        }
        // The settings page can reach this instance.
        Self.running = self
        // Note it.
        context.logger.info("screenshots started with \(self.model.recent.count) recent")
    }

    /// Releases everything.
    func stop() async {
        // Tab, button, shortcuts and tasks.
        context.resources.releaseAll()
        // Gone from the settings page.
        if Self.running === self { Self.running = nil }
        // Note it.
        context.logger.info("screenshots stopped")
    }

    /// Starts a capture.
    /// - Parameter kind: What to capture.
    func capture(_ kind: CaptureKind) {
        // One at a time.
        guard !model.isBusy else { return }
        // Run it.
        let task = Task { await runCapture(kind) }
        // A scrolling capture can be stopped from the tab.
        if kind == .scrolling { scrollingTask = task }
    }

    /// Takes a capture from start to saved file.
    /// - Parameter kind: What to capture.
    func runCapture(_ kind: CaptureKind) async {
        // One at a time.
        guard !model.isBusy else { return }
        // Busy until done.
        model.isBusy = true
        // Whatever happens.
        defer { model.isBusy = false }
        // Clear the last problem.
        model.problem = nil
        // Out of the way of the picture.
        context.closeIsland()
        // Another app takes it.
        let engine = ScreenshotEngine(rawValue: context.settings.value(ScreenshotsSettings.engine)) ?? .builtIn
        // Hand it over.
        if engine != .builtIn {
            // Its command.
            if let url = engine.url(for: kind), environment.openURL(url) { return }
            // Not installed, or its URL scheme is off.
            fail(
                String(
                    localized:
                        "\(engine.appName) didn't respond. Check it's installed and its URL scheme is turned on.",
                    bundle: .texts))
            // Done.
            return
        }
        // Screen Recording is needed.
        guard environment.capturer.isAllowed() else {
            // Remember it for the tab.
            model.allowed = false
            // Ask (the system shows its prompt or opens System Settings).
            await context.permissions.request(.screenRecording)
            // Say why nothing happened.
            fail(
                String(
                    localized: "Allow Screen Recording for BetterNotchOut in System Settings, then try again.",
                    bundle: .texts))
            // Done.
            return
        }
        // Allowed.
        model.allowed = true
        // Windows to pick from (Space switches to them from an area).
        let windows = kind == .screen ? [] : await environment.capturer.windows()
        // How the picker starts.
        let mode: CapturePickerMode = kind == .window ? .window : kind == .screen ? .screen : .area
        // Let the person pick.
        guard let selection = await environment.pick(mode, windows) else { return }
        // Take it.
        do {
            // A scrolling capture of the picked area.
            if kind == .scrolling {
                // Scroll and stitch.
                try await scrollingCapture(selection.frame)
                // Done.
                return
            }
            // The picture.
            let image = try await picture(of: selection)
            // Save and show it.
            try await deliver(image)
        } catch let error as ScreenshotError {
            // Not allowed after all.
            if error == .notAllowed { model.allowed = false }
            // Say what went wrong.
            fail(Self.describe(error))
        } catch {
            // Anything else.
            fail(error.localizedDescription)
        }
    }

    /// Takes the picture of a selection.
    /// - Parameter selection: What was picked.
    private func picture(of selection: CaptureSelection) async throws -> CGImage {
        // Each kind.
        switch selection {
        // An area or a whole display.
        case .area(let rect), .screen(let rect):
            // That area.
            return try await environment.capturer.capture(area: rect)
        // A window on its own.
        case .window(let window):
            // That window.
            return try await environment.capturer.capture(window: window.id)
        }
    }

    /// Saves a picture, adds it to the recent list, copies it if asked and shows its preview.
    /// - Parameter image: The picture.
    func deliver(_ image: CGImage) async throws {
        // The next number.
        counter += 1
        // The file type.
        let fileExtension = context.settings.value(ScreenshotsSettings.format) == "jpg" ? "jpg" : "png"
        // Where it goes.
        let folder = CaptureFiles.folder(setting: context.settings.value(CaptureSettings.folder))
        // Its name.
        let name = CaptureFiles.name(
            pattern: context.settings.value(CaptureSettings.screenshotPattern), date: environment.now(),
            app: environment.frontApp(), counter: counter)
        // A name that's free.
        let url = CaptureFiles.unusedURL(name: name, fileExtension: fileExtension, in: folder)
        // Encoded and written off the main thread.
        let data = try await Self.write(image, to: url, type: ImageFiles.type(forExtension: fileExtension))
        // At the top of the list.
        model.recent.insert(RecentCapture(path: url.path, date: environment.now()), at: 0)
        // Only the newest.
        if model.recent.count > Self.recentLimit { model.recent.removeLast(model.recent.count - Self.recentLimit) }
        // Remember the list (a failed write only loses the list, not the files).
        try? environment.recentFile.save(model.recent)
        // Also on the clipboard, when asked.
        if context.settings.value(CaptureSettings.copyToClipboard) { Self.copyImage(data, url: url) }
        // The preview.
        showPreview(of: url, image: image)
        // Note it (the name only, no contents).
        context.logger.info("saved a screenshot of \(image.width)×\(image.height) pixels")
    }

    /// Encodes and writes a picture.
    /// - Parameters:
    ///   - image: The picture.
    ///   - url: Where.
    ///   - type: The file type.
    /// - Returns: The bytes written.
    nonisolated private static func write(_ image: CGImage, to url: URL, type: String) async throws -> Data {
        // Off the main thread.
        try await Task.detached(priority: .userInitiated) {
            // Encode.
            guard let data = ImageFiles.encode(image, type: type) else { throw ScreenshotError.failed("encode") }
            // The folder may not exist yet.
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Write.
            try data.write(to: url, options: .atomic)
            // Hand back the bytes for the clipboard.
            return data
        }.value
    }

    /// Shows the preview where the settings say.
    /// - Parameters:
    ///   - url: The saved file.
    ///   - image: The picture.
    private func showPreview(of url: URL, image: CGImage) {
        // The choice.
        let placement = CapturePreviewPlacement(rawValue: context.settings.value(CaptureSettings.preview)) ?? .corner
        // Each placement.
        switch placement {
        // A thumbnail in a corner with buttons.
        case .corner:
            // Shown.
            ScreenshotPreview.show(
                image: image, url: url,
                leading: context.settings.value(CaptureSettings.previewCorner) == "bottomLeading",
                seconds: context.settings.value(CaptureSettings.previewSeconds),
                actions: ScreenshotPreview.Actions(
                    edit: { [weak self] in self?.edit(url) }, copy: { [weak self] in self?.copy(url) },
                    reveal: { [weak self] in self?.reveal(url) }, delete: { [weak self] in self?.delete(url) }))
        // A popup from the notch.
        case .notch:
            // A short note.
            context.showPopup(
                IslandPopup(
                    systemImage: "camera.viewfinder", title: String(localized: "Screenshot saved", bundle: .texts),
                    duration: 2))
        // Nothing.
        case .none:
            // Saved quietly.
            break
        }
    }

    /// Stops a scrolling capture early; what's stitched so far is kept.
    func stopScrolling() {
        // Cancelling ends the loop, which saves what it has.
        scrollingTask?.cancel()
    }

    /// Opens a screenshot in the markup editor.
    /// - Parameter url: The file.
    func edit(_ url: URL) {
        // The editor saves back to the same file.
        MarkupEditor.open(url) { [weak self] in
            // Thumbnails reload.
            self?.model.revision += 1
        }
    }

    /// Copies a screenshot to the clipboard.
    /// - Parameter url: The file.
    func copy(_ url: URL) {
        // Its bytes.
        guard let data = try? Data(contentsOf: url) else { return }
        // Onto the clipboard.
        Self.copyImage(data, url: url)
        // Say so.
        context.showPopup(
            IslandPopup(systemImage: "doc.on.doc", title: String(localized: "Copied", bundle: .texts), duration: 1.5))
    }

    /// Shows a screenshot in Finder.
    /// - Parameter url: The file.
    func reveal(_ url: URL) {
        // Selected in its folder.
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Moves a screenshot to the Trash and drops it from the list.
    /// - Parameter url: The file.
    func delete(_ url: URL) {
        // To the Trash, so it can be put back.
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        // Off the list.
        model.recent.removeAll { $0.path == url.path }
        // Remember the list (a failed write only loses the list, not the files).
        try? environment.recentFile.save(model.recent)
    }

    /// Clears the recent list (the files stay).
    func clearRecent() {
        // Empty.
        model.recent = []
        // Forget the file.
        environment.recentFile.remove()
    }

    /// Asks for Screen Recording.
    func requestAccess() {
        // Asynchronously.
        Task {
            // The system's prompt or System Settings.
            await context.permissions.request(.screenRecording)
            // Read the answer.
            model.allowed = environment.capturer.isAllowed()
        }
    }

    /// Shows a problem in the tab and as a popup.
    /// - Parameter message: What went wrong.
    func fail(_ message: String) {
        // In the tab.
        model.problem = message
        // From the notch.
        context.showPopup(IslandPopup(systemImage: "exclamationmark.triangle", title: message, duration: 4))
    }

    /// Words for a capture error.
    /// - Parameter error: The error.
    static func describe(_ error: ScreenshotError) -> String {
        // Each case.
        switch error {
        // Permission.
        case .notAllowed:
            String(
                localized: "Allow Screen Recording for BetterNotchOut in System Settings, then try again.",
                bundle: .texts)
        // Gone.
        case .nothingToCapture: String(localized: "There was nothing to capture there.", bundle: .texts)
        // Anything else.
        case .failed(let reason): String(localized: "The capture failed: \(reason)", bundle: .texts)
        }
    }

    /// Puts picture bytes and the file on the clipboard.
    /// - Parameters:
    ///   - data: PNG or JPEG bytes.
    ///   - url: The file.
    static func copyImage(_ data: Data, url: URL) {
        // The general clipboard.
        let pasteboard = NSPasteboard.general
        // Replace what's there.
        pasteboard.clearContents()
        // The file, for Finder and mail.
        pasteboard.writeObjects([url as NSURL])
        // The picture itself, for documents and chats.
        pasteboard.setData(
            data, forType: url.pathExtension.lowercased() == "png" ? .png : NSPasteboard.PasteboardType("public.jpeg"))
    }
}
