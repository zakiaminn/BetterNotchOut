// AppKit provides the open and save panels.
import AppKit
// SwiftUI provides the view types.
import SwiftUI
// UniformTypeIdentifiers names JSON files.
import UniformTypeIdentifiers

/// What the page about backups, resetting and uninstalling works with.
@MainActor
public struct HousekeepingServices {
    /// Clears, resets and uninstalls.
    public let housekeeper: Housekeeper
    /// Shares settings between Macs.
    public let sync: SettingsSync

    /// Bundles them.
    /// - Parameters:
    ///   - housekeeper: Clears, resets and uninstalls.
    ///   - sync: Shares settings between Macs.
    public init(housekeeper: Housekeeper, sync: SettingsSync) {
        // Kept.
        self.housekeeper = housekeeper
        // Kept.
        self.sync = sync
    }
}

extension CoreSettingsPages {
    /// Backup & Reset: a file with the settings, sharing them between Macs, resetting, and uninstalling (APP-05,
    /// APP-06).
    /// - Parameters:
    ///   - services: What the page works with.
    ///   - settings: Typed preferences.
    static func backup(_ services: HousekeepingServices, settings: SettingsStore) -> SettingsPage {
        // The headings.
        let file = String(localized: "Settings file", bundle: .module)
        // Between Macs.
        let macs = String(localized: "Your other Macs", bundle: .module)
        // Back to the start.
        let reset = String(localized: "Start over", bundle: .module)
        // Away with it.
        let remove = String(localized: "Uninstall", bundle: .module)
        // Shorthand.
        let housekeeper = services.housekeeper
        // Build the page.
        return SettingsPage(
            id: CorePageID.backup, title: String(localized: "Backup & Reset", bundle: .module),
            systemImage: "arrow.counterclockwise.circle", order: 60,
            rows: [
                // Out.
                SettingsRow(
                    id: "export", title: String(localized: "Export settings", bundle: .module), section: file,
                    keywords: ["backup", "save", "copy", "move", "json"]
                ) { ExportRow(housekeeper: housekeeper) },
                // In.
                SettingsRow(
                    id: "import", title: String(localized: "Import settings", bundle: .module), section: file,
                    keywords: ["restore", "backup", "load", "json"]
                ) { ImportRow(housekeeper: housekeeper) },
                // Between Macs.
                SettingsRow(
                    id: "sync", title: String(localized: "Share settings through iCloud Drive", bundle: .module),
                    section: macs, keywords: ["icloud", "sync", "macs", "cloud"]
                ) { SyncRow(settings: settings, sync: services.sync) },
                // The cache.
                SettingsRow(
                    id: "cache", title: String(localized: "Clear cache", bundle: .module), section: reset,
                    keywords: ["space", "temporary", "downloaded"]
                ) { CacheRow(housekeeper: housekeeper) },
                // The settings, or everything.
                SettingsRow(
                    id: "reset", title: String(localized: "Reset BetterNotchOut", bundle: .module), section: reset,
                    keywords: ["defaults", "erase", "factory", "delete", "data"]
                ) { ResetRow(housekeeper: housekeeper) },
                // The app.
                SettingsRow(
                    id: "uninstall", title: String(localized: "Uninstall BetterNotchOut", bundle: .module),
                    section: remove, keywords: ["remove", "delete", "trash", "hooks", "helper"]
                ) { UninstallRow(housekeeper: housekeeper) },
            ])
    }
}

/// Saves the settings to a file.
private struct ExportRow: View {
    /// Collects them.
    let housekeeper: Housekeeper
    /// What went wrong.
    @State private var problem: String?

    /// Label plus button.
    var body: some View {
        // The usual row.
        LabeledContent {
            // Where to?
            Button {
                export()
            } label: {
                Text("Export…", bundle: .module)
            }
        } label: {
            // The label.
            Text("Export settings", bundle: .module)
            // What's in the file, or what went wrong.
            Text(
                problem
                    ?? String(
                        localized: "Everything you set up, as one file. Passwords, keys and histories aren't in it.",
                        bundle: .module))
        }
    }

    /// Asks where to and writes the file.
    private func export() {
        // The settings as they are now.
        guard let data = try? housekeeper.exportSettings(), let backup = try? SettingsBackup(reading: data) else {
            // Shouldn't happen.
            problem = String(localized: "The settings can't be read.", bundle: .module)
            // Nothing to save.
            return
        }
        // macOS's own panel.
        let panel = NSSavePanel()
        // With the day in the name.
        panel.nameFieldStringValue = backup.suggestedFileName
        // Readable anywhere.
        panel.allowedContentTypes = [.json]
        // The user's choice.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Written, or why not.
        do {
            // All at once.
            try data.write(to: url, options: .atomic)
            // Fine.
            problem = nil
        } catch {
            // macOS's words.
            problem = error.localizedDescription
        }
    }
}

/// Brings settings back from a file.
private struct ImportRow: View {
    /// Puts them in place.
    let housekeeper: Housekeeper
    /// The file's content, once it was read, until the user says yes or no.
    @State private var backup: SettingsBackup?
    /// What went wrong.
    @State private var problem: String?

    /// Label plus button.
    var body: some View {
        // The usual row.
        LabeledContent {
            // Which one?
            Button {
                choose()
            } label: {
                Text("Import…", bundle: .module)
            }
        } label: {
            // The label.
            Text("Import settings", bundle: .module)
            // What it does, or what went wrong.
            Text(
                problem
                    ?? String(
                        localized: "Replaces your settings with those in a file and restarts.", bundle: .module))
        }
        // Not without asking.
        .confirmationDialog(
            Text("Replace your settings?", bundle: .module),
            isPresented: Binding(get: { backup != nil }, set: { if !$0 { backup = nil } }), presenting: backup
        ) { backup in
            // Yes.
            Button(role: .destructive) {
                restore(backup)
            } label: {
                // What happens.
                Text("Replace and Restart", bundle: .module)
            }
        } message: { backup in
            // From when, and what doesn't come along.
            Text(
                """
                The file was made on \(backup.created.formatted(date: .long, time: .shortened)). Your histories \
                and passwords stay as they are. Face Unlock, Agent Approvals, Long Commands and the Local API stay \
                as they are too, because you have to turn those on yourself.
                """, bundle: .module)
        }
    }

    /// Asks for a file and reads it.
    private func choose() {
        // macOS's own panel.
        let panel = NSOpenPanel()
        // Only our kind.
        panel.allowedContentTypes = [.json]
        // The user's choice.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Read, or why not.
        do {
            // Checked while reading.
            backup = try SettingsBackup(reading: Data(contentsOf: url))
            // Fine.
            problem = nil
        } catch SettingsBackup.Problem.tooNew {
            // This version doesn't know everything in it.
            problem = String(
                localized: "This file comes from a newer version. Update BetterNotchOut first.", bundle: .module)
        } catch {
            // Anything else.
            problem = String(localized: "This isn't a BetterNotchOut settings file.", bundle: .module)
        }
    }

    /// Puts the settings in place and restarts.
    /// - Parameter backup: What was read.
    private func restore(_ backup: SettingsBackup) {
        // The app starts anew, whether it works or not.
        Task { try? await housekeeper.restoreSettings(from: backup) }
    }
}

/// The switch for sharing settings, and how it's going.
private struct SyncRow: View {
    /// The settings.
    @Bindable var settings: SettingsStore
    /// Shares them.
    let sync: SettingsSync

    /// A toggle with the state under it.
    var body: some View {
        // Bound straight to the store.
        Toggle(isOn: settings.binding(SettingsSync.isOn)) {
            // The label.
            Text("Share settings through iCloud Drive", bundle: .module)
            // How it's going.
            Text(detail)
        }
    }

    /// How it's going, in words.
    private var detail: String {
        // Each state.
        switch sync.status {
        // What it would do.
        case .off:
            String(
                localized: """
                    Your Macs keep the same settings through a folder in your iCloud Drive. Displays, folders and \
                    passwords stay on each Mac.
                    """, bundle: .module)
        // What's missing.
        case .noCloud:
            String(
                localized: "iCloud Drive is off. Turn it on in System Settings, then turn this off and on again.",
                bundle: .module)
        // When.
        case .synced(let date):
            String(
                localized: "Up to date since \(date.formatted(date: .omitted, time: .shortened)).", bundle: .module)
        // Why not.
        case .failed(let reason): reason
        }
    }
}

/// Clears what can be made again, with its size.
private struct CacheRow: View {
    /// Clears it.
    let housekeeper: Housekeeper
    /// How much there is; nil until it was looked up.
    @State private var size: Int?

    /// Label plus button.
    var body: some View {
        // The usual row.
        LabeledContent {
            // Harmless, so nobody asks.
            Button {
                clear()
            } label: {
                Text("Clear", bundle: .module)
            }
            // Nothing to do.
            .disabled(size == 0)
        } label: {
            // The label.
            Text("Clear cache", bundle: .module)
            // How much.
            Text(detail)
        }
        // Looked up when the page opens.
        .task { size = await housekeeper.cacheSize() }
    }

    /// How much there is, in words.
    private var detail: String {
        // Not known yet, or nothing.
        guard let size, size > 0 else {
            // What it is.
            return String(localized: "Downloaded things that can be downloaded again.", bundle: .module)
        }
        // As Finder writes it.
        let amount = Int64(size).formatted(.byteCount(style: .file))
        // With what it is.
        return String(localized: "\(amount) of downloaded things that can be downloaded again.", bundle: .module)
    }

    /// Clears it and looks again.
    private func clear() {
        // Away from the main thread.
        Task {
            // Gone.
            await housekeeper.clearCache()
            // As it is now.
            size = await housekeeper.cacheSize()
        }
    }
}

/// Resets the settings, or everything.
private struct ResetRow: View {
    /// Resets.
    let housekeeper: Housekeeper
    /// Whether the user is asked.
    @State private var isAsking = false
    /// What couldn't be taken back.
    @State private var problems: [String] = []

    /// Label plus button.
    var body: some View {
        // The usual row.
        LabeledContent {
            // Asks first.
            Button(role: .destructive) {
                isAsking = true
            } label: {
                Text("Reset…", bundle: .module)
            }
            // Once.
            .disabled(housekeeper.isWorking)
        } label: {
            // The label.
            Text("Reset BetterNotchOut", bundle: .module)
            // What it does, or what's in the way.
            Text(
                problems.isEmpty
                    ? String(localized: "Back to how it was on the first day.", bundle: .module)
                    : problems.joined(separator: "\n"))
        }
        // How much of it?
        .confirmationDialog(Text("Reset BetterNotchOut?", bundle: .module), isPresented: $isAsking) {
            // The settings.
            Button(role: .destructive) {
                reset(deletesData: false)
            } label: {
                // Without the rest.
                Text("Reset Settings", bundle: .module)
            }
            // Everything.
            Button(role: .destructive) {
                reset(deletesData: true)
            } label: {
                // With the rest.
                Text("Delete Settings and Data", bundle: .module)
            }
        } message: {
            // The difference.
            Text(
                """
                Resetting the settings keeps your clipboard, shelf, histories and passwords. Deleting the data \
                removes those too. Lines the app added to other programs' files are taken out either way. This \
                can't be undone.
                """, bundle: .module)
        }
    }

    /// Resets and restarts.
    /// - Parameter deletesData: Whether histories, saved things and passwords go too.
    private func reset(deletesData: Bool) {
        // The app starts anew if it works.
        Task { problems = await housekeeper.reset(deletesData: deletesData) }
    }
}

/// Opens the sheet that uninstalls the app.
private struct UninstallRow: View {
    /// Uninstalls.
    let housekeeper: Housekeeper
    /// Whether the sheet is open.
    @State private var isOpen = false

    /// Label plus button.
    var body: some View {
        // The usual row.
        LabeledContent {
            // Explains and asks first.
            Button(role: .destructive) {
                isOpen = true
            } label: {
                Text("Uninstall…", bundle: .module)
            }
        } label: {
            // The label.
            Text("Uninstall BetterNotchOut", bundle: .module)
            // Why not just the Trash.
            Text(
                "Removes the app with everything it put on this Mac, which moving it to the Trash doesn't do.",
                bundle: .module)
        }
        // The rest happens there.
        .sheet(isPresented: $isOpen) { UninstallSheet(housekeeper: housekeeper) }
    }
}
