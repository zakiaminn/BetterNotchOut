// AppKit provides the disk notifications.
import AppKit
// NotchKit provides the feature protocol, cards and commands.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's view.
import SwiftUI

/// The disks, for the card.
@MainActor
@Observable
final class DiskSpaceModel {
    /// Every disk, the boot disk first.
    var volumes: [DiskVolume] = []
    /// The disk being ejected.
    var ejecting: String?
}

/// How full the boot disk and every external disk is, live, with a button to eject (SYS-05).
@MainActor
final class DiskSpaceFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "diskSpace"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Disk Space", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "See how full your disks are, and eject external ones.", bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Lists and ejects.
    private let disks: any VolumeReading
    /// What the card shows.
    let model = DiskSpaceModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The Mac's disks.
        self.init(context: context, disks: SystemVolumes())
    }

    /// Creates the feature with its reader (tests pass a double).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - disks: Lists and ejects.
    init(context: FeatureContext, disks: any VolumeReading) {
        // Kept.
        self.context = context
        // Kept.
        self.disks = disks
    }

    /// Adds the card and the eject commands, and follows disks coming and going.
    func start() async throws {
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "diskSpace.card", title: String(localized: "Disks", bundle: .texts), systemImage: "internaldrive",
                order: 104, defaultSpan: .wide
            ) { [weak self, model] span in
                // The list, read again while it's open.
                DiskSpaceCard(model: model, span: span, onUpdate: { await self?.update() }) { self?.eject($0) }
            })
        // The workspace's news.
        let center = NSWorkspace.shared.notificationCenter
        // A disk came, went or got another name.
        for name in [
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ] {
            // Read again.
            context.resources.observe(name, in: center) { [weak self] in
                // Off the main thread.
                self?.context.resources.task { await self?.update() }
            }
        }
        // Eject from the palette.
        context.addCommands { [weak self] in
            // The disks as they are now.
            await self?.update()
            // One each.
            return (self?.model.volumes ?? []).filter(\.isEjectable).map { volume in
                // Ejects it.
                IslandCommand(
                    id: "diskSpace.eject.\(volume.path)",
                    title: String(localized: "Eject \(volume.name)", bundle: .texts), systemImage: "eject",
                    keywords: ["disk", "drive", "unmount"]
                ) { self?.eject(volume) }
            }
        }
        // The first list.
        await update()
        // Note the start.
        context.logger.info("disk space started with \(self.model.volumes.count) disks")
    }

    /// Removes the card and the observers.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("disk space stopped")
    }

    /// Reads the disks again.
    func update() async {
        // Off the main thread.
        let volumes = await disks.volumes()
        // Only real changes reach the view.
        if model.volumes != volumes { model.volumes = volumes }
    }

    /// Ejects a disk and says how it went.
    /// - Parameter volume: The disk.
    func eject(_ volume: DiskVolume) {
        // One at a time.
        guard model.ejecting == nil else { return }
        // Busy.
        model.ejecting = volume.id
        // It can take a while.
        Task { @MainActor [weak self, disks] in
            // Whether it worked.
            let worked: Bool
            // Try.
            do {
                // Done when this returns.
                try await disks.eject(volume)
                // Safe to unplug.
                worked = true
            } catch {
                // Something on it is in use.
                worked = false
            }
            // Free again.
            self?.model.ejecting = nil
            // As it is now.
            await self?.update()
            // Said.
            self?.context.showPopup(
                IslandPopup(
                    systemImage: worked ? "eject.fill" : "exclamationmark.triangle",
                    title: worked
                        ? String(localized: "\(volume.name) can be unplugged", bundle: .texts)
                        : String(localized: "\(volume.name) is in use", bundle: .texts), duration: 3))
        }
    }

    /// The page: the switch is all there is.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "internaldrive",
            order: FeatureSettingsPages.order, rows: [context.enabledRow()])
    }
}

/// The Home card: a row per disk with its name, what's free and how full it is.
struct DiskSpaceCard: View {
    /// The disks.
    let model: DiskSpaceModel
    /// The card's size.
    let span: HomeCardSpan
    /// Reads the disks again.
    let onUpdate: @MainActor () async -> Void
    /// Ejects a disk.
    let onEject: @MainActor (DiskVolume) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// As many disks as fit.
    var body: some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 6) {
            // Two for each row of card height.
            ForEach(model.volumes.prefix(span.rows * 2)) { volume in
                // The line over the bar.
                VStack(spacing: 3) {
                    // Name, free space, eject.
                    HStack(spacing: 6) {
                        // A narrow card has only room for the words.
                        if span.columns > 1 {
                            // Inside or outside.
                            Image(systemName: volume.isBoot ? "internaldrive" : "externaldrive").frame(width: 16)
                        }
                        // Its name, shortened first.
                        Text(volume.name).layoutPriority(-1)
                        // Apart.
                        Spacer(minLength: 4)
                        // What's left.
                        Text("\(ReadingText.data(volume.free)) free", bundle: .texts).monospacedDigit()
                            // Dim.
                            .foregroundStyle(theme.secondary)
                        // Only what can be unplugged.
                        if volume.isEjectable {
                            // Ejects it.
                            Button {
                                // Off it goes.
                                onEject(volume)
                            } label: {
                                // As in Finder.
                                Image(systemName: "eject.fill")
                            }
                            // Bare.
                            .buttonStyle(.plain)
                            // One at a time.
                            .disabled(model.ejecting != nil)
                            // For VoiceOver.
                            .accessibilityLabel(Text("Eject \(volume.name)", bundle: .texts))
                        }
                    }
                    // One line.
                    .lineLimit(1)
                    // How full.
                    IslandMeter(level: volume.usedShare)
                }
            }
        }
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Live while it's open.
        .whileVisible(every: .seconds(5)) { await onUpdate() }
    }
}
