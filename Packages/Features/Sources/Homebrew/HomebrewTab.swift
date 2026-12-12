// AppKit provides the pasteboard.
import AppKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Homebrew tab: a search field over what's installed or what was found (SYS-11).
struct HomebrewTab: View {
    /// What to show.
    @Bindable var model: HomebrewModel
    /// The package whose removal waits for a second click.
    @State private var removing: String?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The field, the list and what's going on.
    var body: some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 6) {
            // No Homebrew, no lists.
            if model.isAvailable {
                // What to find, and updating everything.
                HStack(spacing: 8) {
                    // The field.
                    IslandSearchField(text: $model.query, prompt: String(localized: "Search Homebrew", bundle: .module))
                    // Only when there's something to update.
                    if model.outdatedCount > 0 {
                        // All of them.
                        Button(String(localized: "Update All (\(model.outdatedCount))", bundle: .module)) {
                            // One job.
                            model.upgradeAll()
                        }
                        // The thing to do.
                        .buttonStyle(IslandPillButtonStyle(isProminent: true))
                        // One job at a time.
                        .disabled(model.job != nil)
                    }
                }
                // What's going on, or what went wrong.
                status
                // The packages.
                list
            } else {
                // Where to get it.
                IslandNote(Text("Homebrew isn't installed on this Mac. You can get it from brew.sh.", bundle: .module))
            }
        }
        // As every tab.
        .islandTabLayout()
        // Read when it opens.
        .task { await model.load() }
    }

    /// The running job with Homebrew's last line, or why the last one didn't work.
    @ViewBuilder private var status: some View {
        // Something is being done.
        if let job = model.job {
            // One line.
            HStack(spacing: 8) {
                // Busy.
                ProgressView().controlSize(.small)
                // What.
                Text(job.title).foregroundStyle(theme.primary)
                // How far.
                Text(job.line).foregroundStyle(theme.secondary).truncationMode(.middle)
                // Apart.
                Spacer(minLength: 4)
                // Stops it.
                Button(String(localized: "Stop", bundle: .module)) { model.cancel() }
                    // A pill.
                    .buttonStyle(IslandPillButtonStyle())
            }
            // One line each.
            .lineLimit(1)
            // Small.
            .font(theme.font(.caption))
        } else if let failure = model.failure {
            // By reason.
            switch failure {
            // Only a terminal can ask for the password.
            case .needsTerminal(let command):
                // Why, and the way out.
                HStack(spacing: 8) {
                    // Why.
                    IslandNote(Text("This one asks for your password. Run it in Terminal:", bundle: .module))
                    // The command.
                    Button(String(localized: "Copy Command", bundle: .module)) {
                        // Emptied.
                        NSPasteboard.general.clearContents()
                        // Ready to paste.
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                    // A pill.
                    .buttonStyle(IslandPillButtonStyle())
                }
            // Homebrew's own words.
            case .said(let reason): IslandNote(Text(verbatim: reason)).lineLimit(2)
            }
        }
    }

    /// What was found, or what's installed.
    @ViewBuilder private var list: some View {
        // Still looking.
        if model.isSearching || (model.found == nil && model.installed == nil) {
            // A moment.
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        } else {
            // Results win over what's installed.
            let packages = model.found ?? model.installed ?? []
            // Nothing.
            if packages.isEmpty {
                // Say so.
                IslandNote(Text("Nothing found.", bundle: .module))
            } else {
                // Any number of them.
                ScrollView {
                    // Only the ones on screen are drawn.
                    LazyVStack(spacing: 6) {
                        // Each package.
                        ForEach(packages) { row($0) }
                    }
                }
            }
        }
    }

    /// One package's row.
    /// - Parameter package: The package.
    private func row(_ package: BrewPackage) -> some View {
        // Names, versions, actions.
        HStack(spacing: 8) {
            // An app or a tool.
            Image(systemName: package.kind == .cask ? "macwindow" : "terminal").frame(width: 16)
                // Dim.
                .foregroundStyle(theme.secondary)
            // The name over the description.
            VStack(alignment: .leading, spacing: 0) {
                // The name.
                Text(package.title).foregroundStyle(theme.primary)
                // What it is.
                if !package.summary.isEmpty { Text(package.summary).foregroundStyle(theme.secondary) }
            }
            // Apart.
            Spacer(minLength: 4)
            // From one version to the next, or just the one.
            Text(verbatim: Self.versions(package)).monospacedDigit().foregroundStyle(theme.secondary)
            // What can be done.
            actions(for: package)
        }
        // One line each.
        .lineLimit(1)
        // Small.
        .font(theme.font(.caption))
        // One job at a time.
        .disabled(model.job != nil)
    }

    /// A package's buttons.
    /// - Parameter package: The package.
    @ViewBuilder private func actions(for package: BrewPackage) -> some View {
        // Not there yet.
        if package.installed == nil {
            // Get it.
            Button(String(localized: "Install", bundle: .module)) { model.install(package) }
                // A pill.
                .buttonStyle(IslandPillButtonStyle())
        } else {
            // A newer one exists.
            if package.isOutdated {
                // Get it.
                Button(String(localized: "Update", bundle: .module)) { model.upgrade(package) }
                    // The thing to do.
                    .buttonStyle(IslandPillButtonStyle(isProminent: true))
            }
            // The second click removes it.
            if removing == package.id {
                // Sure.
                Button(String(localized: "Remove", bundle: .module)) {
                    // Not asked any more.
                    removing = nil
                    // Off it goes.
                    model.uninstall(package)
                }
                // A pill.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
            } else {
                // The first click asks.
                Button {
                    // Ask.
                    removing = package.id
                } label: {
                    // A bin.
                    Image(systemName: "trash")
                }
                // Bare.
                .buttonStyle(.plain)
                // Dim.
                .foregroundStyle(theme.secondary)
                // For VoiceOver.
                .accessibilityLabel(Text("Remove \(package.title)…", bundle: .module))
            }
        }
    }

    /// A package's versions: "1.2 → 1.3", or the one there is.
    /// - Parameter package: The package.
    static func versions(_ package: BrewPackage) -> String {
        // From and to.
        if package.isOutdated, let installed = package.installed { return "\(installed) → \(package.latest)" }
        // What's there, or what there is.
        return package.installed ?? package.latest
    }
}
