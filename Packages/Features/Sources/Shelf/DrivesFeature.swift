// AppKit provides NSWorkspace for ejecting and running apps.
import AppKit
// NotchKit provides the Feature protocol, activities and popups.
import NotchKit
// Observation provides @Observable.
import Observation
// SwiftUI provides the views.
import SwiftUI

/// One mounted drive on the island.
struct DriveState: Identifiable, Equatable {
    /// What the drive is.
    var info: DriveInfo
    /// Apps on a disk image that could be installed.
    var apps: [URL] = []
    /// What's happening, shown under the name; nil when idle.
    var status: String?
    /// Whether an eject or install is running.
    var isBusy = false

    /// The BSD name.
    var id: String {
        // Stable while attached.
        info.bsdName
    }
}

/// What the drive activities show.
@MainActor
@Observable
final class DrivesModel {
    /// Shown drives by BSD name.
    var drives: [String: DriveState] = [:]
    /// Ejects a drive.
    @ObservationIgnored var eject: (String) -> Void = { _ in }
    /// Installs an app from a drive.
    @ObservationIgnored var install: (String, URL) -> Void = { _, _ in }
}

/// Drives on the island (FILE-12): a mounted drive or disk image appears beside the notch with
/// an Eject button, says when it's safe to unplug, warns when it was pulled out without
/// ejecting, and offers to install apps from disk images.
@MainActor
final class DrivesFeature: Feature {
    /// Stable key; also names its on/off setting `feature.drives.enabled`.
    static let id: FeatureID = "drives"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Drives", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Shows drives and disk images as you connect them, with Eject and app install.",
            bundle: .texts)
    }
    /// On for a fresh install: DiskArbitration needs no permission and costs nothing idle.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// How long a drive stays on the island after mounting.
    static let showFor: Duration = .seconds(30)
    /// Between Now Playing and downloads.
    static let priority = ActivityPriority(rawValue: 350)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the activities show.
    let model = DrivesModel()
    /// Watches disks.
    private var monitor: DriveMonitor?
    /// Each drive's hide timer.
    private var hideTokens: [String: ResourceLedger.Token] = [:]

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Starts watching disks.
    func start() async throws {
        // Buttons call back here.
        model.eject = { [weak self] bsdName in self?.eject(bsdName) }
        // Install.
        model.install = { [weak self] bsdName, app in self?.install(app, from: bsdName) }
        // Events hop to the main actor.
        let monitor = DriveMonitor { [weak self] event in
            // On the main actor.
            Task { @MainActor in
                // Handle.
                self?.handle(event)
            }
        }
        // Keep it.
        self.monitor = monitor
        // Watch.
        monitor.start()
        // Stopped with the feature.
        context.resources.track(.observer) {
            // Unregister.
            monitor.stop()
        }
        // Note the start.
        context.logger.info("drives started")
    }

    /// Stops watching (the ledger does the work).
    func stop() async {
        // The monitor, timers and activities.
        context.resources.releaseAll()
        // Forget it.
        monitor = nil
        // Forget timers.
        hideTokens = [:]
        // Empty.
        model.drives = [:]
        // Note the stop.
        context.logger.info("drives stopped")
    }

    /// The activity ID for a drive.
    /// - Parameter bsdName: The drive.
    static func activityID(_ bsdName: String) -> String {
        // Prefixed.
        "drives.\(bsdName)"
    }

    /// Handles a disk event.
    /// - Parameter event: What happened.
    private func handle(_ event: DriveEvent) {
        // Stopped meanwhile.
        guard monitor != nil else { return }
        // Per event.
        switch event {
        // Drives already mounted at start stay quiet.
        case .mounted(_, existing: true):
            // Nothing.
            return
        // A new drive.
        case .mounted(let info, existing: false):
            // Show it.
            mounted(info)
        // Unmounted (ejected here or in Finder).
        case .unmounted(let bsdName, let name):
            // Was it shown, and a real drive.
            let wasDrive = model.drives[bsdName].map { !$0.info.isDiskImage } ?? true
            // Take it off.
            hide(bsdName)
            // Real drives: say it's safe.
            if wasDrive {
                // The popup.
                context.showPopup(
                    IslandPopup(
                        systemImage: "checkmark.circle",
                        title: String(localized: "\(name) can be unplugged", bundle: .texts), duration: 2.5))
            }
        // Pulled out while mounted.
        case .removed(let bsdName, let name, let wasMounted):
            // Whether it was a disk image.
            let wasImage = model.drives[bsdName]?.info.isDiskImage ?? false
            // Take it off.
            hide(bsdName)
            // Warn for real drives.
            if wasMounted, !wasImage {
                // The popup.
                context.showPopup(
                    IslandPopup(
                        systemImage: "exclamationmark.triangle",
                        title: String(localized: "\(name) wasn't ejected", bundle: .texts), duration: 3,
                        alert: .devices, importance: .urgent))
            }
        }
    }

    /// Shows a newly mounted drive.
    /// - Parameter info: The drive.
    private func mounted(_ info: DriveInfo) {
        // The state.
        model.drives[info.bsdName] = DriveState(info: info)
        // Post the activity.
        post(info.bsdName)
        // Hide later.
        scheduleHide(info.bsdName)
        // Disk images: look for apps to install.
        guard info.isDiskImage, context.settings[ShelfSettings.offerInstall], let volume = info.volumePath else {
            return
        }
        // Off the main thread.
        context.resources.task { [weak self] in
            // Read the top level.
            let apps = await Task.detached { DiskImageInstaller.installableApps(in: volume) }.value
            // None.
            guard !apps.isEmpty else { return }
            // Still shown.
            guard self?.model.drives[info.bsdName] != nil else { return }
            // Offer them.
            self?.model.drives[info.bsdName]?.apps = apps
            // Resize.
            self?.post(info.bsdName)
        }
    }

    /// Posts (or resizes) a drive's activity.
    /// - Parameter bsdName: The drive.
    private func post(_ bsdName: String) {
        // Needs the state.
        guard let state = model.drives[bsdName] else { return }
        // Taller with install buttons.
        let height: CGFloat = 64 + CGFloat(min(state.apps.count, 2)) * 28
        // The activity.
        context.showActivity(
            LiveActivity(
                id: Self.activityID(bsdName), priority: Self.priority, tabID: nil,
                wingWidth: 80, expandedSize: CGSize(width: 360, height: height),
                leading: { [model] in DriveWing(model: model, bsdName: bsdName) },
                trailing: { [model] in DriveName(model: model, bsdName: bsdName) },
                minimal: { [model] in DriveWing(model: model, bsdName: bsdName) },
                expanded: { [model] in AnyView(DriveCard(model: model, bsdName: bsdName)) }))
    }

    /// Hides a drive's activity after a while.
    /// - Parameter bsdName: The drive.
    private func scheduleHide(_ bsdName: String) {
        // Replace an earlier timer.
        if let token = hideTokens[bsdName] { context.resources.release(token) }
        // A ledger task.
        hideTokens[bsdName] = context.resources.task { [weak self] in
            // Wait, with leeway.
            try? await Task.sleep(for: Self.showFor, tolerance: .seconds(2))
            // Replaced or stopped.
            guard !Task.isCancelled else { return }
            // Not while something's running.
            guard self?.model.drives[bsdName]?.isBusy != true else { return }
            // Hide the activity but remember the drive.
            self?.context.hideActivity(id: Self.activityID(bsdName))
        }
    }

    /// Takes a drive off the island and forgets it.
    /// - Parameter bsdName: The drive.
    private func hide(_ bsdName: String) {
        // The activity.
        context.hideActivity(id: Self.activityID(bsdName))
        // The timer.
        if let token = hideTokens.removeValue(forKey: bsdName) { context.resources.release(token) }
        // The state.
        model.drives[bsdName] = nil
    }

    /// Ejects a drive (the Eject button).
    /// - Parameter bsdName: The drive.
    func eject(_ bsdName: String) {
        // Needs a mount point.
        guard let path = model.drives[bsdName]?.info.volumePath else { return }
        // Busy.
        model.drives[bsdName]?.isBusy = true
        // Say so.
        model.drives[bsdName]?.status = String(localized: "Ejecting…", bundle: .texts)
        // Off the main thread (unmounting can take a while).
        context.resources.task { [weak self] in
            // Unmount and eject.
            let failed = await Task.detached { () -> Bool in
                // Ask macOS.
                do {
                    // Eject.
                    try NSWorkspace.shared.unmountAndEjectDevice(at: path)
                    // Fine.
                    return false
                } catch {
                    // In use.
                    return true
                }
            }.value
            // Success: the unmounted event hides it.
            guard failed else { return }
            // Not busy.
            self?.model.drives[bsdName]?.isBusy = false
            // Explain.
            self?.model.drives[bsdName]?.status = String(
                localized: "In use; quit apps using it and try again.", bundle: .texts)
        }
    }

    /// Installs an app from a disk image into Applications, then ejects the image.
    /// - Parameters:
    ///   - app: The app on the image.
    ///   - bsdName: The image.
    func install(_ app: URL, from bsdName: String) {
        // Busy.
        model.drives[bsdName]?.isBusy = true
        // Say so.
        model.drives[bsdName]?.status = String(localized: "Installing…", bundle: .texts)
        // Apps running now (never replaced).
        let running = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL.path })
        // The Applications folder.
        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        // Off the main thread.
        context.resources.task { [weak self] in
            // Copy.
            let result = await Task.detached {
                // Install.
                Result {
                    // Into Applications, skipping running apps.
                    try DiskImageInstaller.install(app, into: applications) {
                        // Running.
                        running.contains($0.standardizedFileURL.path)
                    }
                }
            }.value
            // The outcome.
            switch result {
            // Installed.
            case .success(let installed):
                // Tell the user.
                self?.context.showPopup(
                    IslandPopup(
                        systemImage: "checkmark.circle.fill",
                        title: String(
                            localized: "Installed \(installed.deletingPathExtension().lastPathComponent)",
                            bundle: .texts), duration: 2.5))
                // Eject the image.
                self?.eject(bsdName)
            // Failed.
            case .failure(let error):
                // Not busy.
                self?.model.drives[bsdName]?.isBusy = false
                // Explain.
                self?.model.drives[bsdName]?.status =
                    (error as? DiskImageInstaller.InstallError) == .running
                    ? String(localized: "Quit the app first, then try again.", bundle: .texts)
                    : String(localized: "Couldn't copy the app to Applications.", bundle: .texts)
            }
        }
    }
}

/// The drive's icon.
struct DriveWing: View {
    /// The model.
    let model: DrivesModel
    /// The drive.
    let bsdName: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The icon.
    var body: some View {
        // The kind's symbol.
        Image(systemName: model.drives[bsdName]?.info.systemImage ?? "externaldrive")
            // Accent.
            .foregroundStyle(theme.accent)
    }
}

/// The drive's name on the right wing.
struct DriveName: View {
    /// The model.
    let model: DrivesModel
    /// The drive.
    let bsdName: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The name.
    var body: some View {
        // The volume name.
        Text(model.drives[bsdName]?.info.name ?? "")
            // One line.
            .lineLimit(1)
            // Pill font.
            .font(theme.font(.pill))
            // Primary.
            .foregroundStyle(theme.primary)
    }
}

/// The hover card: name, space, Eject, and Install for apps on disk images.
struct DriveCard: View {
    /// The model.
    let model: DrivesModel
    /// The drive.
    let bsdName: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The card.
    var body: some View {
        // Gone.
        if let state = model.drives[bsdName] {
            // Rows.
            VStack(alignment: .leading, spacing: 6) {
                // Name, space, Eject.
                HStack(spacing: 10) {
                    // The icon.
                    Image(systemName: state.info.systemImage)
                        // Larger.
                        .font(.system(size: 20))
                    // Name over space or status.
                    VStack(alignment: .leading, spacing: 1) {
                        // Name.
                        Text(state.info.name).font(theme.font(.body)).lineLimit(1)
                        // Status, or free space.
                        Text(state.status ?? Self.spaceText(state.info))
                            // Caption.
                            .font(theme.font(.caption))
                            // Dim.
                            .foregroundStyle(theme.secondary)
                            // One line.
                            .lineLimit(1)
                    }
                    // Push the button right.
                    Spacer()
                    // Eject.
                    Button {
                        // Eject.
                        model.eject(bsdName)
                    } label: {
                        // The eject symbol.
                        Label(String(localized: "Eject", bundle: .texts), systemImage: "eject.fill")
                    }
                    // Off while busy.
                    .disabled(state.isBusy)
                }
                // Install buttons for the first two apps.
                ForEach(state.apps.prefix(2), id: \.self) { app in
                    // Install.
                    Button {
                        // Copy it in.
                        model.install(bsdName, app)
                    } label: {
                        // "Install Foo".
                        Label(
                            String(
                                localized: "Install \(app.deletingPathExtension().lastPathComponent)", bundle: .texts),
                            systemImage: "square.and.arrow.down")
                    }
                    // Off while busy.
                    .disabled(state.isBusy)
                }
            }
            // Small controls.
            .controlSize(.small)
            // Padding.
            .padding(.horizontal, 14)
            // A little at the bottom.
            .padding(.bottom, 8)
            // Island text.
            .foregroundStyle(theme.primary)
        }
    }

    /// "12 GB free of 64 GB".
    /// - Parameter info: The drive.
    static func spaceText(_ info: DriveInfo) -> String {
        // Free space unknown.
        guard let free = info.freeBytes else {
            // The total, or nothing.
            return info.totalBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
        }
        // Free.
        let freeText = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        // No total.
        guard let total = info.totalBytes else {
            // "12 GB free".
            return String(localized: "\(freeText) free", bundle: .texts)
        }
        // Both.
        let totalText = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        // "12 GB free of 64 GB".
        return String(localized: "\(freeText) free of \(totalText)", bundle: .texts)
    }
}
