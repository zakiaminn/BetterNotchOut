import AppKit
import NotchKit
import NotchUI
import Observation
import SwiftUI
import SystemBridge

/// The recorder's settings (the folder and file name are the shared capture options).
enum ScreenRecorderSettings {
    /// Record what the Mac plays.
    static let systemAudio = SettingKey<Bool>("screenRecorder.systemAudio", default: false)
    /// Record the microphone (macOS 15 and later).
    static let microphone = SettingKey<Bool>("screenRecorder.microphone", default: false)
    /// Draw the pointer.
    static let showCursor = SettingKey<Bool>("screenRecorder.showCursor", default: true)
    /// Draw clicks (macOS 15 and later).
    static let showClicks = SettingKey<Bool>("screenRecorder.showClicks", default: false)
    /// Frames per second: 30 or 60.
    static let frameRate = SettingKey<Int>("screenRecorder.frameRate", default: 60)
}

/// What the tab and timer show.
@MainActor
@Observable
final class ScreenRecorderModel {
    /// Whether a recording is running.
    var isRecording = false
    /// Whether one is starting or finishing.
    var isBusy = false
    /// When the running recording started.
    var startedAt: Date?
    /// The last saved recording.
    var lastFile: URL?
    /// Whether Screen Recording is allowed.
    var allowed = true
    /// The last problem.
    var problem: String?
}

/// What the recorder needs from the outside world, so tests can stand in for the screen.
struct ScreenRecorderEnvironment {
    /// Records the screen.
    var recorder: any ScreenRecording
    /// Lets the person pick an area or display.
    var pick: @MainActor (CapturePickerMode) async -> CaptureSelection?
    /// The current time.
    var now: @Sendable () -> Date
    /// The app in front's name, for `{app}`.
    var frontApp: @MainActor () -> String
    /// Where movies are written while recording.
    var scratchFolder: URL

    /// The real world.
    @MainActor static var live: ScreenRecorderEnvironment {
        // Each piece.
        ScreenRecorderEnvironment(
            recorder: ScreenCaptureKitRecorder(),
            pick: { mode in
                // Windows can be picked from an area with Space; recording uses their frame.
                let windows = mode == .screen ? [] : await ScreenCaptureKitCapturer().windows()
                // The picker.
                return await CapturePicker.pick(mode, windows: windows)
            },
            now: { Date() }, frontApp: { NSWorkspace.shared.frontmostApplication?.localizedName ?? "" },
            scratchFolder: FileManager.default.temporaryDirectory)
    }
}

/// Records the screen or an area, started and stopped from the notch, with a timer beside it.
@MainActor
final class ScreenRecorderFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "screenRecorder"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Screen Recorder", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Record the screen or an area from the notch, with a timer beside it.", bundle: .texts)
    }
    /// Starts or stops a recording of the whole screen.
    static let screenShortcut = FeatureShortcut(id, "recordScreen")
    /// Starts a recording of an area, or stops one.
    static let areaShortcut = FeatureShortcut(id, "recordArea")
    /// The timer's identifier.
    static let activityID = "screenRecorder.timer"

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    private let environment: ScreenRecorderEnvironment
    /// What the tab shows.
    let model = ScreenRecorderModel()
    /// Recordings saved this run, for `{n}`.
    private var counter = 0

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
    init(context: FeatureContext, environment: ScreenRecorderEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Adds the tab, the header button and the shortcuts.
    func start() async throws {
        // Asked for on first use.
        context.permissions.register(.screenRecording)
        // Asked for only when the microphone is turned on.
        context.permissions.register(.microphone)
        // Whether it's allowed now (never prompts).
        model.allowed = environment.recorder.isAllowed()
        // The tab.
        context.addTab(
            IslandTab(
                id: "screenRecorder", title: String(localized: "Record", bundle: .texts), systemImage: "record.circle",
                preferredHeight: 130
            ) {
                [model, settings = context.settings, weak self] in
                // The tab's view.
                ScreenRecorderView(
                    model: model, settings: settings, onRecord: { self?.toggle($0) }, onStop: { self?.stopRecording() },
                    onReveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
                    onOpen: { NSWorkspace.shared.open($0) }, onAllow: { self?.requestAccess() })
            })
        // Start or stop from the header.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "screenRecorder.toggle", title: String(localized: "Record the Screen", bundle: .texts),
                systemImage: "record.circle", activeSystemImage: "stop.circle.fill",
                isActive: { [model] _ in model.isRecording }
            ) { [weak self] _ in self?.toggle(.screen) })
        // The screen shortcut.
        context.onShortcut(Self.screenShortcut) { [weak self] in self?.toggle(.screen) }
        // The area shortcut.
        context.onShortcut(Self.areaShortcut) { [weak self] in self?.toggle(.area) }
        // Note it.
        context.logger.info("screen recorder started")
    }

    /// Stops a running recording (keeping it) and releases everything.
    func stop() async {
        // A recording in progress is saved, not lost.
        if model.isRecording { await finishRecording() }
        // Tab, button and shortcuts.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("screen recorder stopped")
    }

    /// Starts a recording, or stops the one running.
    /// - Parameter mode: Area or whole screen, when starting.
    func toggle(_ mode: CapturePickerMode) {
        // Not while starting or finishing.
        guard !model.isBusy else { return }
        // Stop if running, else start.
        Task { model.isRecording ? await finishRecording() : await startRecording(mode) }
    }

    /// Stops the running recording.
    func stopRecording() {
        // Only while running.
        guard model.isRecording, !model.isBusy else { return }
        // Finish it.
        Task { await finishRecording() }
    }

    /// Picks what to record and starts.
    /// - Parameter mode: Area or whole screen.
    func startRecording(_ mode: CapturePickerMode) async {
        // Not twice.
        guard !model.isRecording, !model.isBusy else { return }
        // Busy until started or refused.
        model.isBusy = true
        // Whatever happens.
        defer { model.isBusy = false }
        // Clear the last problem.
        model.problem = nil
        // Out of the way.
        context.closeIsland()
        // Screen Recording is needed.
        guard environment.recorder.isAllowed() else {
            // Remember it.
            model.allowed = false
            // Ask.
            await context.permissions.request(.screenRecording)
            // Say why.
            fail(
                String(
                    localized: "Allow Screen Recording for BetterNotchOut in System Settings, then try again.",
                    bundle: .texts))
            // Done.
            return
        }
        // Allowed.
        model.allowed = true
        // The options.
        var options = ScreenRecordingOptions(
            frameRate: context.settings.value(ScreenRecorderSettings.frameRate) == 30 ? 30 : 60,
            showsCursor: context.settings.value(ScreenRecorderSettings.showCursor),
            showsClicks: context.settings.value(ScreenRecorderSettings.showClicks),
            systemAudio: context.settings.value(ScreenRecorderSettings.systemAudio),
            microphone: context.settings.value(ScreenRecorderSettings.microphone)
                && ScreenRecordingOptions.supportsMicrophoneAndClicks)
        // The microphone needs its own permission.
        if options.microphone, context.permissions.state(of: .microphone) != .granted {
            // Ask (the prompt shows only the first time).
            await context.permissions.request(.microphone)
            // Read the answer.
            await context.permissions.refresh()
            // Still not: record without it and say so.
            if context.permissions.state(of: .microphone) != .granted {
                // Off for this one.
                options.microphone = false
                // Noted.
                model.problem = String(
                    localized: "Recording without the microphone: it isn't allowed in System Settings.", bundle: .texts
                )
            }
        }
        // What to record.
        guard let selection = await environment.pick(mode) else { return }
        // A scratch file.
        let file = environment.scratchFolder.appendingPathComponent("BetterNotchOut recording \(UUID().uuidString).mov")
        // Start.
        do {
            // Recording.
            try await environment.recorder.start(area: selection.frame, options: options, file: file)
        } catch {
            // Say why.
            fail(Self.describe(error))
            // Done.
            return
        }
        // Running.
        model.isRecording = true
        // From now.
        model.startedAt = environment.now()
        // The timer beside the notch.
        context.showActivity(Self.timerActivity(model: model))
        // Note it.
        context.logger.info("screen recording started at \(options.frameRate) fps")
    }

    /// Stops the recording and moves the movie into the capture folder.
    func finishRecording() async {
        // Only while running.
        guard model.isRecording else { return }
        // Busy until saved.
        model.isBusy = true
        // Whatever happens.
        defer { model.isBusy = false }
        // Not running.
        model.isRecording = false
        // The timer goes.
        context.hideActivity(id: Self.activityID)
        // The scratch movie.
        let scratch: URL
        // Stop.
        do {
            // Finished.
            scratch = try await environment.recorder.stop()
        } catch {
            // Say why.
            fail(Self.describe(error))
            // Done.
            return
        }
        // The next number.
        counter += 1
        // Where it goes.
        let folder = CaptureFiles.folder(setting: context.settings.value(CaptureSettings.folder))
        // Its name.
        let name = CaptureFiles.name(
            pattern: context.settings.value(CaptureSettings.recordingPattern),
            date: model.startedAt ?? environment.now(),
            app: environment.frontApp(), counter: counter)
        // A free name.
        let destination = CaptureFiles.unusedURL(name: name, fileExtension: "mov", in: folder)
        // Moved there.
        do {
            // The folder may not exist yet.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Moved.
            try FileManager.default.moveItem(at: scratch, to: destination)
        } catch {
            // Kept where it is, and said.
            model.lastFile = scratch
            // Why.
            fail(
                String(
                    localized: "The recording couldn't be moved to the folder: \(error.localizedDescription)",
                    bundle: .texts))
            // Done.
            return
        }
        // Remembered for the tab.
        model.lastFile = destination
        // Not running.
        model.startedAt = nil
        // Said.
        context.showPopup(
            IslandPopup(
                systemImage: "record.circle", title: String(localized: "Recording saved", bundle: .texts), duration: 2)
        )
        // Note it.
        context.logger.info("screen recording saved")
    }

    /// Asks for Screen Recording.
    func requestAccess() {
        // Asynchronously.
        Task {
            // The system's prompt or System Settings.
            await context.permissions.request(.screenRecording)
            // Read the answer.
            model.allowed = environment.recorder.isAllowed()
        }
    }

    /// Shows a problem in the tab and as a popup.
    /// - Parameter message: What went wrong.
    private func fail(_ message: String) {
        // In the tab.
        model.problem = message
        // From the notch.
        context.showPopup(IslandPopup(systemImage: "exclamationmark.triangle", title: message, duration: 4))
    }

    /// Words for a recording error.
    /// - Parameter error: The error.
    static func describe(_ error: any Error) -> String {
        // Ours have their own words.
        guard let error = error as? ScreenRecordingError else { return error.localizedDescription }
        // Each case.
        switch error {
        // Permission.
        case .notAllowed:
            return String(
                localized: "Allow Screen Recording for BetterNotchOut in System Settings, then try again.",
                bundle: .texts)
        // Off screen.
        case .noDisplay: return String(localized: "That area isn't on a display.", bundle: .texts)
        // Twice.
        case .wrongState: return String(localized: "A recording is already starting or stopping.", bundle: .texts)
        // Too short.
        case .empty: return String(localized: "Nothing was recorded.", bundle: .texts)
        // Anything else.
        case .failed(let reason): return String(localized: "The recording failed: \(reason)", bundle: .texts)
        }
    }

    /// The timer beside the notch: a red dot and the time so far; tapping opens the tab with Stop.
    /// - Parameter model: The model with the start time.
    static func timerActivity(model: ScreenRecorderModel) -> LiveActivity {
        // Red, like a recording light.
        LiveActivity(
            id: activityID, priority: ActivityPriority(rawValue: 800), tabID: "screenRecorder",
            accent: RGBAColor(red: 1, green: 0.23, blue: 0.19),
            leading: {
                // The dot.
                Image(systemName: "record.circle.fill").foregroundStyle(Color(red: 1, green: 0.23, blue: 0.19))
            },
            trailing: {
                // The time.
                RecordingClock(model: model)
            },
            minimal: {
                // Just the dot.
                Image(systemName: "record.circle.fill").foregroundStyle(Color(red: 1, green: 0.23, blue: 0.19))
            })
    }
}

/// The time since the recording started, ticking once a second only while shown.
struct RecordingClock: View {
    /// The model with the start time.
    let model: ScreenRecorderModel

    /// The view.
    var body: some View {
        // Redrawn each second.
        TimelineView(.periodic(from: model.startedAt ?? .now, by: 1)) { timeline in
            // Seconds so far.
            let seconds = max(0, Int(timeline.date.timeIntervalSince(model.startedAt ?? timeline.date)))
            // Minutes and seconds.
            Text(verbatim: String(format: "%d:%02d", seconds / 60, seconds % 60))
                // Digits that don't jump.
                .monospacedDigit()
                // White on the notch.
                .foregroundStyle(.white)
        }
    }
}
