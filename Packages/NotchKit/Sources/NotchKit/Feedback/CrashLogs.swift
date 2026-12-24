// Foundation provides files.
import Foundation
// MetricKit hands the app macOS's reports about its own crashes.
import MetricKit
// Observation lets the page follow the list.
import Observation

/// Whether crash reports are kept.
enum FeedbackSettings {
    /// They stay on this Mac either way.
    static let keepsCrashLogs = SettingKey<Bool>("feedback.keepsCrashLogs", default: true)
}

/// One report about a crash or a hang.
struct CrashLog: Identifiable, Equatable, Sendable {
    /// The file.
    let file: URL
    /// When macOS handed it over, usually at the start after the crash.
    let date: Date

    /// The file is what tells them apart.
    var id: URL { file }
}

/// Keeps macOS's reports about crashes and hangs of this app, on this Mac only (APP-09).
///
/// macOS collects them anyway and hands them to the app they're about, at most once a day. Nothing is ever sent:
/// the user can look at them and add one to an issue by hand. Costs nothing until macOS has something.
@MainActor
@Observable
public final class CrashLogs {
    /// How many are kept.
    static let limit = 5
    /// How their files' names begin.
    private static let prefix = "crash-"

    /// The reports, newest first.
    private(set) var logs: [CrashLog] = []

    /// Where they're kept.
    @ObservationIgnored private let folder: URL
    /// Typed preferences.
    @ObservationIgnored private let settings: SettingsStore
    /// Listens to macOS while the app runs.
    @ObservationIgnored private var receiver: CrashReceiver?

    /// Creates the store.
    /// - Parameters:
    ///   - folder: Where to keep them; nil for the app's own folder.
    ///   - settings: Typed preferences.
    public init(folder: URL? = nil, settings: SettingsStore) {
        // The app's own, or a test's.
        self.folder = folder ?? AppPlaces.current.support.appendingPathComponent("feedback", isDirectory: true)
        // Kept.
        self.settings = settings
    }

    /// Starts listening to macOS. Safe to call twice.
    public func start() {
        // Once.
        guard receiver == nil else { return }
        // Arrives on a queue of macOS's own.
        let receiver = CrashReceiver { [weak self] reports in
            // Kept from the main thread.
            Task { @MainActor in
                // One file each.
                for report in reports { self?.add(report) }
            }
        }
        // Kept, because macOS doesn't.
        self.receiver = receiver
        // From now on.
        MXMetricManager.shared.add(receiver)
    }

    /// Stops listening.
    public func stop() {
        // Nobody listens.
        guard let receiver else { return }
        // Out of macOS's list.
        MXMetricManager.shared.remove(receiver)
        // Forgotten.
        self.receiver = nil
    }

    /// Reads which reports there are.
    func refresh() {
        // Everything in the folder.
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // Ours.
        logs = files.compactMap { file in
            // The time is in the name.
            guard file.lastPathComponent.hasPrefix(Self.prefix), file.pathExtension == "json",
                let seconds = TimeInterval(
                    file.deletingPathExtension().lastPathComponent.dropFirst(Self.prefix.count))
            else { return nil }
            // With its time.
            return CrashLog(file: file, date: Date(timeIntervalSince1970: seconds))
        }
        // The newest first.
        .sorted { $0.date > $1.date }
    }

    /// Keeps a report, if the user wants that, and lets go of the oldest ones.
    /// - Parameters:
    ///   - report: macOS's report as JSON.
    ///   - date: When it came.
    func add(_ report: Data, date: Date = .now) {
        // Not wanted.
        guard settings[FeedbackSettings.keepsCrashLogs] else { return }
        // Without the user's name, should a path be in it. JSON writes slashes with a backslash.
        let text = String(decoding: report, as: UTF8.self)
        // Both ways to write them.
        let home = NSHomeDirectory()
        // The shortened text.
        let safe = Diagnostics.withoutHome(
            Diagnostics.withoutHome(text, home: home.replacingOccurrences(of: "/", with: "\\/")), home: home)
        // Whole seconds are enough, unless two come at once.
        var seconds = Int(date.timeIntervalSince1970)
        // A free name.
        while FileManager.default.fileExists(atPath: file(seconds).path) { seconds += 1 }
        // The folder may be new.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Without a report, nothing's lost but the report.
        try? Data(safe.utf8).write(to: file(seconds), options: .atomic)
        // What there is now.
        refresh()
        // The oldest go.
        for log in logs.dropFirst(Self.limit) { try? FileManager.default.removeItem(at: log.file) }
        // Without them.
        refresh()
    }

    /// Deletes all of them.
    func deleteAll() {
        // Each one.
        for log in logs { try? FileManager.default.removeItem(at: log.file) }
        // None.
        refresh()
    }

    /// The file for a time.
    /// - Parameter seconds: Seconds since 1970.
    private func file(_ seconds: Int) -> URL {
        // The name says when.
        folder.appendingPathComponent("\(Self.prefix)\(seconds).json")
    }
}

/// Takes macOS's reports, on whatever queue they come.
private final class CrashReceiver: NSObject, MXMetricManagerSubscriber {
    /// Takes the reports as JSON.
    private let receive: @Sendable ([Data]) -> Void

    /// Creates a receiver.
    /// - Parameter receive: Takes the reports.
    init(receive: @escaping @Sendable ([Data]) -> Void) {
        // Kept.
        self.receive = receive
        // NSObject's initializer.
        super.init()
    }

    /// macOS has reports about crashes, hangs and the like.
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        // Only those with a crash or a hang in them; reports about disk writes don't help here.
        let useful = payloads.filter {
            // Either.
            !($0.crashDiagnostics ?? []).isEmpty || !($0.hangDiagnostics ?? []).isEmpty
        }
        // As text.
        receive(useful.map { $0.jsonRepresentation() })
    }
}
