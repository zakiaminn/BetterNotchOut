// AppKit provides running applications' names and icons.
import AppKit
// CoreAudio provides AudioObjectID.
import CoreAudio
// NotchKit provides the feature protocol and tabs.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the tab's view.
import SwiftUI
// SystemBridge provides process taps, the mix and the audio devices.
import SystemBridge

/// One app's row in the mixer.
struct MixerApp: Identifiable, Equatable {
    /// Its bundle ID (the row's key; helpers without one use "pid-<n>").
    let id: String
    /// Its name.
    let name: String
    /// One of its PIDs, for the icon.
    let pid: pid_t
    /// Whether it's playing now.
    let isPlaying: Bool
}

/// The mixer's state, for the tab.
@MainActor
@Observable
final class AppMixerModel {
    /// Apps playing now, or changed by the user.
    var apps: [MixerApp] = []
    /// Each changed app's mix, by row ID.
    var mixes: [String: AudioMix] = [:]
    /// Each app's chosen output UID, by row ID (none means the system's output).
    var outputs: [String: String] = [:]
    /// The output devices to pick from.
    var devices: [AudioDevice] = []
    /// System Audio Recording.
    var access: AudioCaptureAccess = .unknown
    /// Rows whose route failed, with the reason.
    var problems: [String: String] = [:]

    /// The mix for a row.
    /// - Parameter id: The row.
    func mix(for id: String) -> AudioMix {
        // Changed, or neutral.
        mixes[id] ?? .neutral
    }
}

/// Per-app volume, a three-band EQ and per-app output (AUD-07).
///
/// An app is tapped only after the user changes it, so untouched apps play exactly as before.
/// Changes live in memory: stopping the feature or quitting the app removes every tap and
/// device, and Core Audio removes the private ones by itself if the app ends any other way.
@MainActor
final class AppMixerFeature: Feature {
    /// Stable key; also names its tab.
    static let id: FeatureID = "appMixer"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "App Mixer", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Set each app's volume, EQ and speakers from the notch.", bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The audio devices.
    private let audio: any AudioHardware
    /// The audio processes.
    private let processes: any AudioProcessListing
    /// Starts routes.
    private let router: any AppAudioRouting
    /// System Audio Recording.
    private let access: any AudioCaptureAccessChecking
    /// The tab's state.
    let model = AppMixerModel()
    /// Running routes by PID, with what they were started with.
    private var routes: [pid_t: (route: any AppAudioRoute, outputUID: String, row: String)] = [:]

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real system.
        self.init(
            context: context, audio: CoreAudioHardware(), processes: CoreAudioProcessList(), router: ProcessTapRouter(),
            access: AudioCaptureAccessBridge.shared)
    }

    /// Creates the feature with its system pieces (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - audio: The audio devices.
    ///   - processes: The audio processes.
    ///   - router: Starts routes.
    ///   - access: System Audio Recording.
    init(
        context: FeatureContext, audio: any AudioHardware, processes: any AudioProcessListing,
        router: any AppAudioRouting,
        access: any AudioCaptureAccessChecking
    ) {
        // Keep each.
        self.context = context
        // Devices.
        self.audio = audio
        // Processes.
        self.processes = processes
        // Router.
        self.router = router
        // Access.
        self.access = access
    }

    /// Reads the state, follows changes and adds the tab.
    func start() async throws {
        // The grant.
        model.access = await access.access()
        // Processes coming, going, playing.
        let processWatch = processes.observe { [weak self] in self?.refresh() }
        // Devices coming and going.
        let deviceWatch = audio.observe(.devices) { [weak self] in self?.refresh() }
        // The system output changing.
        let defaultWatch = audio.observe(.defaultDevice(.output)) { [weak self] in self?.refresh() }
        // Released with the feature.
        context.resources.track(.observer) {
            // Processes.
            processWatch.cancel()
            // Devices.
            deviceWatch.cancel()
            // Default.
            defaultWatch.cancel()
        }
        // Every route goes on stop.
        context.resources.track(.observer) { [weak self] in self?.removeAllRoutes() }
        // The tab.
        context.addTab(
            IslandTab(
                id: "appMixer", title: String(localized: "Mixer", bundle: .texts), systemImage: "slider.vertical.3",
                preferredHeight: 190
            ) { [model, weak self] in
                // The rows.
                AppMixerView(
                    model: model,
                    onMix: { self?.setMix($1, for: $0) },
                    onOutput: { self?.setOutput($1, for: $0) },
                    onReset: { self?.reset($0) },
                    onAllow: { self?.requestAccess() })
            })
        // The first read.
        refresh()
        // Note the start.
        context.logger.info("app mixer started, access: \(self.model.access.rawValue)")
    }

    /// Removes every route and forgets every change.
    func stop() async {
        // Everything (routes included).
        context.resources.releaseAll()
        // Changes don't outlive the feature.
        model.mixes = [:]
        // Outputs too.
        model.outputs = [:]
        // Note the stop.
        context.logger.info("app mixer stopped")
    }

    /// Changes an app's mix.
    /// - Parameters:
    ///   - mix: The new mix.
    ///   - id: The row.
    func setMix(_ mix: AudioMix, for id: String) {
        // Neutral means unchanged.
        model.mixes[id] = mix == .neutral ? nil : mix
        // Apply.
        reconcile()
    }

    /// Picks an app's output.
    /// - Parameters:
    ///   - uid: The device's UID, or nil for the system's output.
    ///   - id: The row.
    func setOutput(_ uid: String?, for id: String) {
        // Store it.
        model.outputs[id] = uid
        // Apply.
        reconcile()
    }

    /// Puts an app back as it was.
    /// - Parameter id: The row.
    func reset(_ id: String) {
        // No mix.
        model.mixes[id] = nil
        // No output.
        model.outputs[id] = nil
        // Apply.
        reconcile()
    }

    /// Asks for System Audio Recording.
    func requestAccess() {
        // Off the click.
        Task { @MainActor [weak self] in
            // Ask.
            guard let self else { return }
            // The answer.
            _ = await self.access.request()
            // Read back.
            self.model.access = await self.access.access()
            // Apply what was waiting.
            self.reconcile()
        }
    }

    /// Reads the devices and processes, then applies the changes.
    func refresh() {
        // Output devices only.
        let devices = audio.devices().filter(\.hasOutput)
        // Only real changes reach the view.
        if model.devices != devices { model.devices = devices }
        // Apps by row.
        let apps = rows()
        // Only real changes.
        if model.apps != apps { model.apps = apps }
        // Apply.
        reconcile()
    }

    /// The rows: playing apps and changed apps, grouped by bundle.
    private func rows() -> [MixerApp] {
        // The processes.
        let list = processes.processes()
        // Rows by ID.
        var rows: [String: MixerApp] = [:]
        // Each process.
        for process in list {
            // Its row.
            let id = Self.rowID(process)
            // Shown when playing or changed.
            guard process.isPlaying || model.mixes[id] != nil || model.outputs[id] != nil else { continue }
            // Already listed: playing wins.
            if let existing = rows[id], existing.isPlaying || !process.isPlaying { continue }
            // Its name.
            let name = NSRunningApplication(processIdentifier: process.pid)?.localizedName ?? process.bundleID
            // The row.
            rows[id] = MixerApp(id: id, name: name.isEmpty ? id : name, pid: process.pid, isPlaying: process.isPlaying)
        }
        // By name.
        return rows.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A process's row ID.
    /// - Parameter process: The process.
    static func rowID(_ process: AudioProcess) -> String {
        // The bundle, or the PID for helpers without one.
        process.bundleID.isEmpty ? "pid-\(process.pid)" : process.bundleID
    }

    /// Starts, updates and stops routes so they match the changes.
    private func reconcile() {
        // Without the grant, nothing is tapped (a tap would silence the app).
        guard model.access == .granted else {
            // Remove any.
            removeAllRoutes()
            // Done.
            return
        }
        // The system output's UID.
        let systemUID = audio.defaultDevice(.output).flatMap { id in model.devices.first { $0.id == id }?.uid }
        // What each PID should have.
        var wanted: [pid_t: (process: AudioProcess, outputUID: String, mix: AudioMix, row: String)] = [:]
        // Each process.
        for process in processes.processes() {
            // Its row.
            let row = Self.rowID(process)
            // Its chosen output, if still plugged in.
            let chosen = model.outputs[row].flatMap { uid in model.devices.contains { $0.uid == uid } ? uid : nil }
            // Untouched apps are left alone.
            guard model.mixes[row] != nil || chosen != nil else { continue }
            // Where it plays.
            guard let output = chosen ?? systemUID else { continue }
            // Wanted.
            wanted[process.pid] = (process, output, model.mix(for: row), row)
        }
        // Stop routes no longer wanted, or now going elsewhere.
        for (pid, current) in routes where wanted[pid] == nil || wanted[pid]?.outputUID != current.outputUID {
            // Stop it.
            current.route.stop()
            // Forget it.
            routes[pid] = nil
        }
        // Start or update the rest.
        for (pid, target) in wanted {
            // Running: update the mix.
            if let current = routes[pid] {
                // New values.
                current.route.update(target.mix)
                // Next.
                continue
            }
            // Start it.
            do {
                // Tap and play.
                let route = try router.start(target.process, outputUID: target.outputUID, mix: target.mix)
                // Keep it.
                routes[pid] = (route, target.outputUID, target.row)
                // Clear an old problem.
                model.problems[target.row] = nil
            } catch {
                // Say why on the row.
                model.problems[target.row] = String(
                    localized: "This app couldn't be mixed: \(String(describing: error))", bundle: .texts)
                // Note it.
                context.logger.error("mixer route failed: \(String(describing: error))")
            }
        }
    }

    /// Stops every route.
    private func removeAllRoutes() {
        // Each one.
        for current in routes.values {
            // Stop it.
            current.route.stop()
        }
        // Forget them.
        routes = [:]
    }

    /// How many routes are running (tests).
    var routeCount: Int {
        // Counted.
        routes.count
    }
}
