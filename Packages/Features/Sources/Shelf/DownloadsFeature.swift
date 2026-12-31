// AppKit provides NSWorkspace.
import AppKit
// NotchKit provides the Feature protocol, activities and popups.
import NotchKit
// Observation provides @Observable.
import Observation
// SwiftUI provides the views.
import SwiftUI

/// What the downloads activity shows.
@MainActor
@Observable
final class DownloadsModel {
    /// Downloads in progress, oldest first.
    var entries: [DownloadEntry] = []
    /// Cancels a download.
    @ObservationIgnored var cancel: (UUID) -> Void = { _ in }

    /// The combined fraction.
    var overall: Double? {
        // From the entries.
        DownloadMath.overallFraction(entries)
    }

    /// Applies an event; returns the finished file's name when one finished.
    /// - Parameter event: The event.
    @discardableResult
    func apply(_ event: DownloadEvent) -> String? {
        // Per event.
        switch event {
        // New.
        case .started(let entry):
            // Add.
            entries.append(entry)
        // Moved on.
        case .progressed(let id, let fraction, let completed, let total):
            // Find it.
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
            // Update.
            entries[index].fraction = fraction
            // Bytes.
            entries[index].completedBytes = completed
            // Total.
            entries[index].totalBytes = total
        // Done.
        case .ended(let id, let name, let finished):
            // Remove.
            entries.removeAll { $0.id == id }
            // The name when it finished.
            return finished ? name : nil
        }
        // Nothing finished.
        return nil
    }
}

/// Downloads on the island (FILE-11): a live progress activity while files download into the
/// Downloads folder, and a "download finished" popup. Incoming AirDrop files, which land in
/// Downloads too, fly onto the shelf (FILE-02).
///
/// Off for a fresh install: watching Downloads makes macOS ask for access to that folder.
@MainActor
final class DownloadsFeature: Feature {
    /// Stable key; also names its on/off setting `feature.downloads.enabled`.
    static let id: FeatureID = "downloads"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Downloads", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Shows downloads in progress beside the notch and puts AirDrop arrivals on the shelf.",
            bundle: .texts)
    }
    /// Off for a fresh install (macOS asks for the Downloads folder).
    static var isEnabledByDefault: Bool {
        // Off.
        false
    }

    /// The activity's ID.
    static let activityID = "downloads.progress"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the activity shows.
    let model = DownloadsModel()
    /// Follows published progress.
    private var tracker: DownloadTracker?
    /// Files already handed to the shelf, so repeated events don't add twice.
    private var shelved: Set<String> = []
    /// How many rows the posted activity was sized for.
    private var postedRows = 0

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// The Downloads folder.
    static var folder: URL? {
        // The user's.
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }

    /// Starts following downloads and watching for AirDrop arrivals.
    func start() async throws {
        // Needs the folder.
        guard let folder = Self.folder else { return }
        // Events hop to the main actor.
        let tracker = DownloadTracker { [weak self] event in
            // On the main actor.
            Task { @MainActor in
                // Handle.
                self?.handle(event)
            }
        }
        // Keep it.
        self.tracker = tracker
        // Cancel goes through the tracker.
        model.cancel = { [weak tracker] id in tracker?.cancel(id) }
        // Follow.
        tracker.start(folder: folder)
        // Stopped with the feature.
        context.resources.track(.observer) {
            // Unsubscribe.
            tracker.stop()
        }
        // AirDrop arrivals: new files in Downloads, batched over a second.
        let watcher = FolderWatcher(paths: [folder.path]) { [weak self] events in
            // New files.
            let created = events.filter { $0.isFile && $0.isNewOrRenamed && !$0.isRemoved }.map(\.path)
            // Nothing new.
            guard !created.isEmpty else { return }
            // On the main actor.
            Task { @MainActor in
                // Check them.
                self?.filesAppeared(created)
            }
        }
        // Start.
        watcher.start()
        // Stopped with the feature.
        context.resources.track(.observer) {
            // Stop.
            watcher.stop()
        }
        // Note the start.
        context.logger.info("downloads started")
    }

    /// Stops everything (the ledger does the work).
    func stop() async {
        // Observers, watchers and the activity.
        context.resources.releaseAll()
        // Forget the tracker.
        tracker = nil
        // Empty.
        model.entries = []
        // Nothing posted.
        postedRows = 0
        // Note the stop.
        context.logger.info("downloads stopped")
    }

    /// Updates the model and the activity.
    /// - Parameter event: What happened.
    private func handle(_ event: DownloadEvent) {
        // Stopped meanwhile.
        guard tracker != nil else { return }
        // Apply.
        if let finished = model.apply(event) {
            // The popup.
            context.showPopup(
                IslandPopup(
                    systemImage: "checkmark.circle.fill",
                    title: String(localized: "Downloaded \(finished)", bundle: .texts), duration: 2.5,
                    alert: .files))
        }
        // Nothing left.
        guard !model.entries.isEmpty else {
            // Hide.
            context.hideActivity(id: Self.activityID)
            // Nothing posted.
            postedRows = 0
            // Done.
            return
        }
        // Rows shown (at most four).
        let rows = min(model.entries.count, 4)
        // Already posted at this size: the views follow the model.
        guard rows != postedRows else { return }
        // Remember.
        postedRows = rows
        // Post or resize.
        context.showActivity(
            LiveActivity(
                id: Self.activityID, priority: .download, tabID: nil,
                wingWidth: 44, expandedSize: CGSize(width: 360, height: CGFloat(16 + rows * 34)),
                leading: { [model] in DownloadsRing(model: model) },
                trailing: { [model] in DownloadsPercent(model: model) },
                minimal: { [model] in DownloadsRing(model: model) },
                expanded: { [model] in AnyView(DownloadsList(model: model)) }))
    }

    /// New files in Downloads: AirDrop arrivals go onto the shelf.
    /// - Parameter paths: The files.
    private func filesAppeared(_ paths: [String]) {
        // Only when asked to.
        guard context.settings[ShelfSettings.airDropToShelf] else { return }
        // Each new file.
        for path in Set(paths) where !shelved.contains(path) {
            // As a URL.
            let url = URL(fileURLWithPath: path)
            // Skip hidden and unfinished files.
            guard !ScreenshotDetector.isTemporary(url.lastPathComponent) else { continue }
            // AirDrop marks what it receives.
            guard AirDrop.isAirDropAgent(AirDrop.quarantineAgent(of: url)) else { continue }
            // Remember it.
            shelved.insert(path)
            // Onto the shelf.
            ShelfInbox.post([url], source: .airDrop)
        }
    }
}

/// A ring showing overall progress.
struct DownloadsRing: View {
    /// The model.
    let model: DownloadsModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The ring with an arrow.
    var body: some View {
        // Ring over track.
        ZStack {
            // The track.
            Circle().stroke(theme.subtle, lineWidth: 2)
            // The progress.
            Circle()
                // Up to the fraction.
                .trim(from: 0, to: model.overall ?? 0.05)
                // Accent.
                .stroke(theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                // Start at the top.
                .rotationEffect(.degrees(-90))
            // The arrow.
            Image(systemName: "arrow.down")
                // Small.
                .font(.system(size: 8, weight: .bold))
                // Primary.
                .foregroundStyle(theme.primary)
        }
        // Size.
        .frame(width: 16, height: 16)
        // Spoken.
        .accessibilityElement(children: .ignore)
        // "Downloading".
        .accessibilityLabel(Text("Downloading", bundle: .texts))
        // The value.
        .accessibilityValue(Text((model.overall ?? 0).formatted(.percent.precision(.fractionLength(0)))))
    }
}

/// The overall percentage, or the count when unknown.
struct DownloadsPercent: View {
    /// The model.
    let model: DownloadsModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The text.
    var body: some View {
        // Percent when known.
        Group {
            // Known.
            if let overall = model.overall {
                // "45%".
                Text(overall.formatted(.percent.precision(.fractionLength(0))))
            } else {
                // "2 ↓".
                Text("\(model.entries.count) ↓")
            }
        }
        // Pill font.
        .font(theme.font(.pill))
        // Even digits.
        .monospacedDigit()
        // Primary.
        .foregroundStyle(theme.primary)
    }
}

/// The hover view: each download with its bar and a cancel button.
struct DownloadsList: View {
    /// The model.
    let model: DownloadsModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The list.
    var body: some View {
        // Rows.
        VStack(alignment: .leading, spacing: 6) {
            // The first four.
            ForEach(model.entries.prefix(4)) { entry in
                // Name and bar, then cancel.
                HStack(spacing: 8) {
                    // Name over bar.
                    VStack(alignment: .leading, spacing: 2) {
                        // Name and size.
                        HStack {
                            // The name.
                            Text(entry.name).lineLimit(1).truncationMode(.middle)
                            // Push the size right.
                            Spacer()
                            // "12 MB of 40 MB".
                            Text(Self.sizeText(entry)).foregroundStyle(theme.secondary)
                        }
                        // Caption.
                        .font(theme.font(.caption))
                        // The bar.
                        ProgressView(value: entry.fraction ?? 0)
                            // Thin.
                            .progressViewStyle(.linear)
                            // Accent.
                            .tint(theme.accent)
                    }
                    // Cancel.
                    Button {
                        // Ask the app to stop.
                        model.cancel(entry.id)
                    } label: {
                        // A cross.
                        Image(systemName: "xmark.circle.fill")
                    }
                    // Plain.
                    .buttonStyle(.borderless)
                    // Spoken.
                    .accessibilityLabel(Text("Cancel Download", bundle: .texts))
                }
            }
        }
        // Padding.
        .padding(.horizontal, 14)
        // A little at the bottom.
        .padding(.bottom, 8)
        // Island text.
        .foregroundStyle(theme.primary)
    }

    /// "12 MB of 40 MB", or just "12 MB" when the total is unknown.
    /// - Parameter entry: The download.
    static func sizeText(_ entry: DownloadEntry) -> String {
        // Done so far.
        let done = ByteCountFormatter.string(fromByteCount: entry.completedBytes, countStyle: .file)
        // Unknown total.
        guard entry.totalBytes > 0 else { return done }
        // The total.
        let total = ByteCountFormatter.string(fromByteCount: entry.totalBytes, countStyle: .file)
        // Both.
        return String(localized: "\(done) of \(total)", bundle: .texts)
    }
}
