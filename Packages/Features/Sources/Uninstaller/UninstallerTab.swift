// AppKit provides app icons and Finder.
import AppKit
// NotchKit provides reading texts.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Uninstall tab: the apps, then the chosen app's files.
struct UninstallerTab: View {
    /// What to show.
    @Bindable var model: UninstallerModel
    /// Reads the apps.
    let onOpen: @MainActor () async -> Void
    /// Chooses an app, or goes back.
    let onPick: @MainActor (AppIdentity?) -> Void
    /// Moves the chosen files to the Trash.
    let onTrash: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One of the two lists.
    var body: some View {
        // In one place.
        Group {
            // An app was chosen.
            if let app = model.selected {
                // Its files.
                files(of: app)
            } else {
                // Every app.
                apps
            }
        }
        // As every tab.
        .islandTabLayout()
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Read when it opens.
        .task { await onOpen() }
    }

    /// The search field over the apps.
    private var apps: some View {
        // Under each other.
        VStack(spacing: 6) {
            // What to find.
            IslandSearchField(text: $model.query, prompt: String(localized: "Find an app", bundle: .module))
            // Any number of them.
            ScrollView {
                // Only the ones on screen are drawn.
                LazyVStack(spacing: 4) {
                    // Each app.
                    ForEach(model.shownApps, id: \.path) { app in
                        // The whole row is the button.
                        Button {
                            // Its files.
                            onPick(app)
                        } label: {
                            // Icon, name, version.
                            HStack(spacing: 8) {
                                // Its icon.
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
                                    // Small.
                                    .frame(width: 18, height: 18)
                                // Its name.
                                Text(app.name)
                                // Apart.
                                Spacer()
                                // Its version.
                                Text(app.version).foregroundStyle(theme.secondary)
                            }
                            // The space between takes clicks too.
                            .contentShape(Rectangle())
                        }
                        // Bare.
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// An app's files with checkboxes, and the button that moves them.
    /// - Parameter app: The app.
    private func files(of app: AppIdentity) -> some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 6) {
            // Back, name, move.
            HStack(spacing: 8) {
                // Back to the list.
                Button {
                    // None chosen.
                    onPick(nil)
                } label: {
                    // As everywhere.
                    Image(systemName: "chevron.left")
                }
                // Bare.
                .buttonStyle(.plain)
                // For VoiceOver.
                .accessibilityLabel(Text("Back to all apps", bundle: .module))
                // Which app.
                Text(app.name).font(theme.font(.header))
                // Apart.
                Spacer()
                // Moves them.
                Button(
                    String(localized: "Move to Trash (\(ReadingText.data(model.chosenSize)))", bundle: .module)
                ) { onTrash() }
                // The thing to do.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
                // Once, and only with something chosen.
                .disabled(model.isMoving || model.chosen.isEmpty)
            }
            // Some were refused.
            if !model.refused.isEmpty {
                // Why, and the way out.
                IslandNote(
                    Text(
                        "These need an administrator or are in use. Click one to show it in Finder and move it there.",
                        bundle: .module))
            }
            // Found.
            if let leftovers = model.leftovers {
                // Any number of them.
                ScrollView {
                    // Under each other.
                    VStack(spacing: 4) {
                        // Each file.
                        ForEach(leftovers) { row($0) }
                    }
                }
            } else {
                // A moment.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
    }

    /// One file's row.
    /// - Parameter file: The file.
    private func row(_ file: Leftover) -> some View {
        // Checkbox, path, size.
        HStack(spacing: 8) {
            // Whether it goes.
            Toggle(
                isOn: Binding(
                    get: { model.chosen.contains(file.id) },
                    set: { if $0 { model.chosen.insert(file.id) } else { model.chosen.remove(file.id) } })
            ) {
                // For VoiceOver.
                Text(verbatim: Self.short(file.path))
            }
            // Only the box.
            .toggleStyle(.checkbox).labelsHidden()
            // The path opens Finder.
            Button {
                // Selected there.
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
            } label: {
                // Its end tells most.
                Text(verbatim: Self.short(file.path)).lineLimit(1).truncationMode(.head)
            }
            // Bare.
            .buttonStyle(.plain)
            // Apart.
            Spacer(minLength: 4)
            // How big.
            Text(ReadingText.data(file.size)).monospacedDigit().foregroundStyle(theme.secondary)
        }
    }

    /// A path with the home folder as "~".
    /// - Parameter path: The path.
    static func short(_ path: String) -> String {
        // As in a terminal.
        (path as NSString).abbreviatingWithTildeInPath
    }
}
