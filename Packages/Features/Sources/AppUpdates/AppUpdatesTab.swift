// AppKit provides app icons.
import AppKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Updates tab: a row per app with its versions, source and a button.
struct AppUpdatesTab: View {
    /// What to show.
    let model: AppUpdatesModel
    /// The tab opened.
    let onOpen: @MainActor () -> Void
    /// Look now.
    let onCheck: @MainActor () -> Void
    /// Update an app.
    let onUpdate: @MainActor (AppUpdate) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The state over the list.
    var body: some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 6) {
            // How many, and looking again.
            HStack(spacing: 8) {
                // In words.
                Text(headline).font(theme.font(.header)).foregroundStyle(theme.primary)
                // Looking.
                if model.isChecking { ProgressView().controlSize(.small) }
                // Apart.
                Spacer()
                // Look now.
                Button(String(localized: "Check Now", bundle: .module)) { onCheck() }
                    // A pill.
                    .buttonStyle(IslandPillButtonStyle())
                    // Once at a time.
                    .disabled(model.isChecking)
            }
            // Any number of them.
            ScrollView {
                // Under each other.
                VStack(spacing: 6) {
                    // Each update.
                    ForEach(model.updates ?? []) { row($0) }
                }
            }
        }
        // As every tab.
        .islandTabLayout()
        // Look when the list is old.
        .onAppear { onOpen() }
    }

    /// The state in a few words.
    private var headline: String {
        // Not looked yet.
        guard let updates = model.updates else {
            // Looking, or about to.
            return String(localized: "Looking for updates…", bundle: .module)
        }
        // None, one or how many.
        switch updates.count {
        // None.
        case 0: return String(localized: "Everything is up to date", bundle: .module)
        // One.
        case 1: return String(localized: "1 update", bundle: .module)
        // Several.
        default: return String(localized: "\(updates.count) updates", bundle: .module)
        }
    }

    /// One update's row.
    /// - Parameter update: The update.
    private func row(_ update: AppUpdate) -> some View {
        // Icon, name, versions, button.
        HStack(spacing: 8) {
            // The app's icon.
            Image(nsImage: NSWorkspace.shared.icon(forFile: update.path)).resizable().frame(width: 20, height: 20)
                // The name says it.
                .accessibilityHidden(true)
            // The name over the versions, or what went wrong.
            VStack(alignment: .leading, spacing: 0) {
                // The name.
                Text(update.name).foregroundStyle(theme.primary)
                // From, to, and where from.
                Text(
                    model.problems[update.id]
                        ?? "\(update.installed) → \(update.latest) · \(Self.name(of: update.source))"
                )
                // Dim.
                .foregroundStyle(theme.secondary)
            }
            // Apart.
            Spacer(minLength: 4)
            // Being updated.
            if model.installing == update.id {
                // A moment.
                ProgressView().controlSize(.small)
            } else {
                // Each source updates its own way.
                Button(Self.action(for: update.source)) { onUpdate(update) }
                    // Homebrew updates right here.
                    .buttonStyle(IslandPillButtonStyle(isProminent: update.source == .homebrew))
                    // One at a time.
                    .disabled(model.installing != nil && update.source == .homebrew)
            }
        }
        // One line each.
        .lineLimit(1)
        // Small.
        .font(theme.font(.caption))
    }

    /// A source's name.
    /// - Parameter source: The source.
    static func name(of source: UpdateSource) -> String {
        // As people know them.
        switch source {
        // Apple's.
        case .appStore: String(localized: "App Store", bundle: .module)
        // The app's own.
        case .sparkle: String(localized: "Own updater", bundle: .module)
        // Homebrew's.
        case .homebrew: String(localized: "Homebrew", bundle: .module)
        }
    }

    /// What the button does.
    /// - Parameter source: The source.
    static func action(for source: UpdateSource) -> String {
        // Only Homebrew updates in place.
        switch source {
        // The page has the button.
        case .appStore: String(localized: "App Store", bundle: .module)
        // The app asks by itself.
        case .sparkle: String(localized: "Open App", bundle: .module)
        // Here.
        case .homebrew: String(localized: "Update", bundle: .module)
        }
    }
}
