// Foundation provides dates and files.
import Foundation
// NotchKit provides the feature protocol.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws the wings.
import SwiftUI

/// The feature's settings.
enum XcodeBuildsSettings {
    /// Whether builds without a problem are announced as well.
    static let announcesSuccess = SettingKey<Bool>("feature.xcodeBuilds.announcesSuccess", default: true)
}

/// Shows Xcode's builds in the island: a running clock, then the errors and warnings. Off by default.
///
/// It watches the folder Xcode builds in. The build system keeps a journal file there while it works, and
/// Xcode notes the result of each build in a list. Both are only read.
@MainActor
final class XcodeBuildsFeature: Feature {
    /// Stable key; also names its on/off setting.
    static let id: FeatureID = "xcodeBuilds"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // What it's for.
        String(localized: "Xcode Builds", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // What it does.
        String(
            localized: "A clock in the island while Xcode builds, then the number of errors and warnings.",
            bundle: .texts)
    }

    /// The activity's ID.
    static let activityID = "xcodeBuilds.running"
    /// Below calls, agents and commands, above music.
    static let priority = ActivityPriority(rawValue: 410)

    /// What tests change.
    struct Timing: Sendable {
        /// Builds shorter than this aren't shown: there would be nothing to read.
        var shortest: Duration = .seconds(2)
        /// How long changes are collected before we hear about them, in seconds.
        var latency: TimeInterval = 0.3
    }

    /// A build that runs.
    struct Build: Equatable {
        /// When it began.
        var started: Date
        /// Whether it's on the island.
        var isShown = false
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The folder Xcode builds in; asked at each start, since the user can change it.
    private let folder: @MainActor () -> URL
    /// How long things take.
    private let timing: Timing
    /// Tells about changed folders, while the feature runs.
    private var watcher: FolderWatcher?
    /// The builds that run, by project folder.
    private(set) var running: [String: Build] = [:]
    /// The results that were announced already.
    private var announced: Set<String> = []
    /// Older results aren't news.
    private var newest = Date()
    /// Rings when a build has run long enough to be shown.
    private let alarm = DeadlineAlarm()

    /// Stores the context and the user's own folder.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real one.
        self.init(context: context) {
            // From Xcode's settings.
            BuildLogs.derivedData(home: UserHome.directory, custom: BuildLogs.customFolder)
        }
    }

    /// Stores the services; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - timing: How long things take.
    ///   - folder: The folder Xcode builds in.
    init(context: FeatureContext, timing: Timing = Timing(), folder: @escaping @MainActor () -> URL) {
        // Kept.
        self.context = context
        // Kept.
        self.timing = timing
        // Kept.
        self.folder = folder
    }

    /// Starts watching.
    func start() async throws {
        // The system names folders without links in between.
        let real = FolderWatcher.realPath(folder())
        // Everything before now is old.
        newest = Date()
        // The changed folders.
        let watcher = FolderWatcher(
            paths: [real], latency: timing.latency, ignoresOwnChanges: false, namesFoldersOnly: true
        ) { [weak self] events in
            // Only two kinds, each project once. Most of a build's changes end here, off the main thread.
            let changes = Set(
                events.compactMap { event in
                    // Without the slash at the end.
                    let path = event.path.hasSuffix("/") ? String(event.path.dropLast()) : event.path
                    // As text, so that it fits a set.
                    return BuildLogs.place(of: path, in: real).map {
                        [$0.project, $0.place == .state ? "state" : "logs"]
                    }
                })
            // Nothing for us.
            guard !changes.isEmpty else { return }
            // Whether each project's journal is there, and its list of results.
            let news = Set(changes.map { $0[0] }).map { project in
                // The project's folder.
                let base = URL(fileURLWithPath: real).appendingPathComponent(project)
                // While it's there, the build system works.
                let journal = base.appendingPathComponent("Build/Intermediates.noindex/XCBuildData/build.db-journal")
                // The list, if it may have changed.
                let list = base.appendingPathComponent("Logs/Build/LogStoreManifest.plist")
                // Together.
                return News(
                    project: project, isBuilding: FileManager.default.fileExists(atPath: journal.path),
                    results: (try? Data(contentsOf: list)).map(BuildLogs.results(in:)) ?? [])
            }
            // On the main thread.
            Task { @MainActor in self?.receive(news) }
        }
        // From now on; the folder may appear later.
        watcher.start()
        // Kept.
        self.watcher = watcher
    }

    /// Stops watching.
    func stop() async {
        // No more changes.
        watcher?.stop()
        // Gone.
        watcher = nil
        // No waiting.
        alarm.cancel()
        // Forgotten.
        (running, announced) = ([:], [])
        // Everything registered.
        context.resources.releaseAll()
    }

    /// What's new about a project.
    struct News: Sendable {
        /// Its folder's name.
        var project: String
        /// Whether the build system works now.
        var isBuilding: Bool
        /// Its results, oldest first.
        var results: [BuildResult]
    }

    /// Takes in what's new.
    /// - Parameter news: One entry for each project.
    private func receive(_ news: [News]) {
        // The feature stopped meanwhile.
        guard watcher != nil else { return }
        // Each.
        for item in news {
            // A new result.
            let fresh = item.results.filter { $0.ended > newest && !announced.contains($0.id) }
            // By whether it goes on.
            if !item.isBuilding {
                // It has ended.
                running[item.project] = nil
            } else if running[item.project] == nil {
                // It has begun; close enough, since we hear about it within moments.
                running[item.project] = Build(started: Date())
            }
            // Announced once.
            announced.formUnion(fresh.map(\.id))
            // Only the last one, if several came together.
            if let result = fresh.last { announce(result) }
        }
        // As it is now.
        updateIsland()
    }

    /// Shows the builds that have run long enough, and wakes up for the next one.
    private func updateIsland() {
        // Now.
        let now = Date()
        // How long is long enough.
        let shortest = timing.shortest.timeInterval
        // Those that aren't yet.
        let waiting = running.values.map { $0.started.addingTimeInterval(shortest) }.filter { $0 > now }
        // The next one of them.
        if let next = waiting.min() {
            // Just after it.
            alarm.arm(at: .now + .seconds(next.timeIntervalSince(now) + 0.02)) { [weak self] in self?.updateIsland() }
        } else {
            // None.
            alarm.cancel()
        }
        // The one that began last.
        let shown = running.filter { $0.value.started.addingTimeInterval(shortest) <= now }
            .max { $0.value.started < $1.value.started }
        // None.
        guard let (project, build) = shown else { return context.hideActivity(id: Self.activityID) }
        // A clock.
        context.showActivity(
            LiveActivity(
                id: Self.activityID, priority: Self.priority, wingWidth: 64,
                expandedSize: CGSize(width: 260, height: 34),
                leading: { BuildIcon() }, trailing: { BuildClock(started: build.started) }, minimal: { BuildIcon() },
                expanded: { AnyView(BuildDetails(name: BuildLogs.projectName(project))) }))
    }

    /// Says how a build ended.
    /// - Parameter result: The result.
    private func announce(_ result: BuildResult) {
        // How long it took.
        let seconds = result.ended.timeIntervalSince(result.started)
        // Too short to have been shown, unless something's wrong.
        guard
            !result.isSuccess
                || (seconds >= timing.shortest.timeInterval && context.settings[XcodeBuildsSettings.announcesSuccess])
        else { return }
        // Said.
        context.showPopup(
            IslandPopup(
                systemImage: result.isSuccess ? "checkmark.circle.fill" : "xmark.circle.fill",
                title: Self.title(result),
                duration: result.isSuccess ? 4 : 6, alert: .builds))
    }

    /// A result in words.
    /// - Parameter result: The result.
    static func title(_ result: BuildResult) -> String {
        // Errors first, then warnings.
        var parts = [result.name]
        // With their number.
        if result.errors > 0 {
            // One, or more.
            parts.append(
                result.errors == 1
                    ? String(localized: "1 error", bundle: .texts)
                    : String(localized: "\(result.errors) errors", bundle: .texts))
        }
        // With their number.
        if result.warnings > 0 {
            // One, or more.
            parts.append(
                result.warnings == 1
                    ? String(localized: "1 warning", bundle: .texts)
                    : String(localized: "\(result.warnings) warnings", bundle: .texts))
        }
        // Stopped, or failed without a number.
        if !result.isSuccess, result.errors == 0 { parts.append(String(localized: "failed", bundle: .texts)) }
        // How long it took, if there's nothing worse to say.
        if result.isSuccess {
            // Rounded.
            let time = Duration.seconds(result.ended.timeIntervalSince(result.started).rounded())
            // Two units at most.
            parts.append(
                time.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)))
        }
        // Together.
        return parts.joined(separator: " · ")
    }
}

/// The icon beside the notch.
struct BuildIcon: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A hammer.
    var body: some View {
        // In the island's color.
        Image(systemName: "hammer.fill").font(theme.font(.pill)).foregroundStyle(theme.accent)
    }
}

/// How long a build has been running.
struct BuildClock: View {
    /// When it began.
    let started: Date
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Minutes and seconds.
    var body: some View {
        // The system counts, once a second and only while it's on screen.
        Text(timerInterval: started...Date.distantFuture, countsDown: false)
            .font(theme.font(.pill)).monospacedDigit().foregroundStyle(theme.primary)
            .multilineTextAlignment(.trailing).lineLimit(1)
    }
}

/// The project under the pointer.
struct BuildDetails: View {
    /// Its name.
    let name: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One line.
    var body: some View {
        // What's being built.
        Text("Building \(name)", bundle: .texts).font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.horizontal, 18)
    }
}

/// The Xcode Builds page in Settings.
extension XcodeBuildsFeature {
    /// The page: the switch and what's announced.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // How it works.
        let how = String(localized: "How it works", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "hammer",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch first.
                context.enabledRow(),
                // Good news.
                SettingsRow(
                    id: "announcesSuccess", title: String(localized: "Say when a build worked", bundle: .texts),
                    keywords: ["popup", "success", "result", "warnings"]
                ) {
                    // Its switch.
                    SettingToggleRow(
                        settings: settings, key: XcodeBuildsSettings.announcesSuccess,
                        title: String(localized: "Say when a build worked", bundle: .texts),
                        detail: String(localized: "Builds that failed are always announced.", bundle: .texts))
                },
                // How it works.
                SettingsRow(id: "how", title: how, section: how, keywords: ["deriveddata", "xcodebuild", "logs"]) {
                    // In words.
                    Text(
                        "It reads the notes Xcode leaves in its DerivedData folder and changes nothing there. Projects that build in a folder of their own aren't seen. For xcodebuild in a terminal, use Long Commands.",
                        bundle: .texts
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                },
            ])
    }
}
