// KeyboardShortcuts provides the shortcut recorder.
import KeyboardShortcuts
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Clipboard page in Settings.
extension ClipboardFeature {
    /// The page: history, privacy, links, actions, saved snippets and permissions.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // Headings.
        let history = String(localized: "History", bundle: .module)
        // Privacy heading.
        let privacy = String(localized: "Privacy", bundle: .module)
        // Links heading.
        let links = String(localized: "Links", bundle: .module)
        // Actions heading.
        let actions = String(localized: "Actions", bundle: .module)
        // Saved heading.
        let saved = String(localized: "Saved and snippets", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "doc.on.clipboard",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The shortcut.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Open history", bundle: .module), section: history,
                    keywords: ["shortcut", "hotkey", "control option c"]
                ) {
                    // The recorder.
                    LabeledContent(String(localized: "Open history", bundle: .module)) {
                        // Records the shortcut.
                        KeyboardShortcuts.Recorder(for: historyShortcut)
                    }
                },
                // Style.
                SettingsRow(
                    id: "style", title: String(localized: "Show history as", bundle: .module), section: history,
                    keywords: ["panel", "strip", "bottom", "style"]
                ) {
                    // Two styles.
                    ChoicePickerRow(
                        settings: settings, key: ClipboardSettings.style,
                        title: String(localized: "Show history as", bundle: .module),
                        choices: [
                            // The island tab.
                            SettingChoice(.panel, String(localized: "A tab on the island", bundle: .module)),
                            // The strip.
                            SettingChoice(.strip, String(localized: "A strip along the bottom", bundle: .module)),
                        ])
                },
                // Limit.
                SettingsRow(
                    id: "historyLimit", title: String(localized: "Keep", bundle: .module), section: history,
                    keywords: ["limit", "size", "items", "count"]
                ) {
                    // A menu of sizes.
                    ChoicePickerRow(
                        settings: settings, key: ClipboardSettings.historyLimit,
                        title: String(localized: "Keep", bundle: .module),
                        detail: String(localized: "Pinned and saved items are always kept.", bundle: .module),
                        choices: ClipboardSettings.historyLimitChoices.map {
                            // "200 items".
                            SettingChoice($0, String(localized: "\($0) items", bundle: .module))
                        })
                },
                // Paste on pick.
                SettingsRow(
                    id: "pasteOnPick", title: String(localized: "Paste when picking", bundle: .module),
                    section: history, keywords: ["paste", "accessibility", "1-9", "digits"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.pasteOnPick,
                        title: String(localized: "Paste when picking", bundle: .module),
                        detail: String(
                            localized:
                                "Picking a clip, or pressing 1–9 while the history is open, pastes it into the app you were using. Needs Accessibility; without it, picks are only copied. ⌥-click pastes plain text.",
                            bundle: .module))
                },
                // Copy twice.
                SettingsRow(
                    id: "copyTwiceToOpen", title: String(localized: "Copy twice to open", bundle: .module),
                    section: history, keywords: ["double", "copy", "twice"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.copyTwiceToOpen,
                        title: String(localized: "Copy twice to open", bundle: .module),
                        detail: String(
                            localized: "Pressing ⌘C twice quickly opens the history.", bundle: .module))
                },
                // Sound.
                SettingsRow(
                    id: "captureSound", title: String(localized: "Play a sound on copy", bundle: .module),
                    section: history, keywords: ["sound", "audio"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.captureSound,
                        title: String(localized: "Play a sound on copy", bundle: .module))
                },
                // Auto-clear.
                SettingsRow(
                    id: "autoClearAfter", title: String(localized: "Empty the clipboard after", bundle: .module),
                    section: history, keywords: ["auto", "clear", "empty", "idle", "privacy"]
                ) {
                    // Times, or never.
                    TimeoutPickerRow(
                        settings: settings, key: ClipboardSettings.autoClearAfter,
                        title: String(localized: "Empty the clipboard after", bundle: .module),
                        choices: ClipboardSettings.autoClearChoices)
                },
                // Pause.
                SettingsRow(
                    id: "paused", title: String(localized: "Pause history", bundle: .module), section: history,
                    keywords: ["pause", "stop", "private"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.paused,
                        title: String(localized: "Pause history", bundle: .module))
                },
                // Clear and import.
                SettingsRow(
                    id: "manage", title: String(localized: "Clear history", bundle: .module), section: history,
                    keywords: ["clear", "delete", "import", "maccy", "alfred"]
                ) {
                    // Buttons that act on the running feature.
                    ClipboardManageRow(isEnabled: context.isEnabled)
                },
                // Password managers.
                SettingsRow(
                    id: "ignorePasswordManagers", title: String(localized: "Ignore password managers", bundle: .module),
                    section: privacy, keywords: ["password", "1password", "bitwarden", "keychain", "secret"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.ignorePasswordManagers,
                        title: String(localized: "Ignore password managers", bundle: .module),
                        detail: String(
                            localized:
                                "Passwords and other text marked as concealed or temporary are never stored, whatever this says.",
                            bundle: .module))
                },
                // Generated content.
                SettingsRow(
                    id: "ignoreAutoGenerated", title: String(localized: "Ignore generated content", bundle: .module),
                    section: privacy, keywords: ["generated", "automatic"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.ignoreAutoGenerated,
                        title: String(localized: "Ignore generated content", bundle: .module),
                        detail: String(
                            localized: "Skips what apps put on the clipboard by themselves rather than from a copy.",
                            bundle: .module))
                },
                // Ignored apps.
                SettingsRow(
                    id: "ignoredApps", title: String(localized: "Ignore these apps", bundle: .module), section: privacy,
                    keywords: ["apps", "exclude", "ignore"]
                ) {
                    // The app list.
                    AppListRow(
                        settings: settings, key: ClipboardSettings.ignoredApps,
                        title: String(localized: "Ignore these apps", bundle: .module))
                },
                // Link cleaning.
                SettingsRow(
                    id: "linkCleaning", title: String(localized: "Clean links", bundle: .module), section: links,
                    keywords: ["tracking", "utm", "clean", "url"]
                ) {
                    // Three choices.
                    ChoicePickerRow(
                        settings: settings, key: ClipboardSettings.linkCleaning,
                        title: String(localized: "Clean links", bundle: .module),
                        detail: String(
                            localized: "Removes tracking parameters such as utm_source from copied links.",
                            bundle: .module),
                        choices: [
                            // Off.
                            SettingChoice(.off, String(localized: "Off", bundle: .module)),
                            // Offer.
                            SettingChoice(.offer, String(localized: "Offer a clean copy", bundle: .module)),
                            // Automatic.
                            SettingChoice(.automatic, String(localized: "Clean on copy", bundle: .module)),
                        ])
                },
                // Link previews.
                SettingsRow(
                    id: "linkPreviews", title: String(localized: "Link previews", bundle: .module), section: links,
                    keywords: ["preview", "title", "favicon", "icon"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.linkPreviews,
                        title: String(localized: "Link previews", bundle: .module),
                        detail: String(
                            localized:
                                "Shows the page title and icon for copied links. This opens the link's website over HTTPS, without cookies.",
                            bundle: .module))
                },
                // Smart actions.
                SettingsRow(
                    id: "smartActions", title: String(localized: "Smart actions", bundle: .module), section: actions,
                    keywords: ["phone", "json", "math", "color", "email", "calculate"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.smartActions,
                        title: String(localized: "Smart actions", bundle: .module),
                        detail: String(
                            localized:
                                "Offers to call numbers, write to addresses, format JSON, work out sums and convert colors.",
                            bundle: .module))
                },
                // Rewrite.
                SettingsRow(
                    id: "aiRewrite", title: String(localized: "Rewrite with Apple Intelligence", bundle: .module),
                    section: actions, keywords: ["ai", "proofread", "rewrite", "apple intelligence"]
                ) {
                    // Toggle with availability.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.aiRewrite,
                        title: String(localized: "Rewrite with Apple Intelligence", bundle: .module),
                        detail: AIRewriter.isAvailable
                            ? String(localized: "Proofreads and rewrites copied text on this Mac.", bundle: .module)
                            : String(
                                localized: "Needs macOS 26 with Apple Intelligence turned on.", bundle: .module))
                },
                // Sync.
                SettingsRow(
                    id: "syncSaved", title: String(localized: "Sync through iCloud Drive", bundle: .module),
                    section: saved, keywords: ["icloud", "sync", "snippets", "lists"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.syncSaved,
                        title: String(localized: "Sync through iCloud Drive", bundle: .module),
                        detail: SavedSync.defaultFolder == nil
                            ? String(localized: "Turn on iCloud Drive in System Settings first.", bundle: .module)
                            : String(
                                localized:
                                    "Saved lists and snippets (not history) go to iCloud Drive, so your other Macs see them.",
                                bundle: .module))
                },
                // Text expansion.
                SettingsRow(
                    id: "textExpansion", title: String(localized: "Text expansion", bundle: .module), section: saved,
                    keywords: ["abbreviation", "expand", "snippet", "typing", "input monitoring"]
                ) {
                    // Toggle, then the permissions it needs.
                    VStack(alignment: .leading, spacing: 6) {
                        // The toggle.
                        SettingToggleRow(
                            settings: settings, key: ClipboardSettings.textExpansion,
                            title: String(localized: "Text expansion", bundle: .module),
                            detail: String(
                                localized:
                                    "Typing a snippet's abbreviation replaces it with the snippet. Needs Input Monitoring to notice the typing and Accessibility to type the snippet.",
                                bundle: .module))
                        // The permissions.
                        ClipboardPermissionStatus(
                            permissions: context.permissions,
                            needed: [Permission.accessibility, ClipboardFeature.inputMonitoring])
                    }
                },
            ])
    }
}

/// Clear history and import buttons; they act on the running feature.
struct ClipboardManageRow: View {
    /// Whether the feature is on.
    let isEnabled: Bool
    /// How many clips are stored, once counted.
    @State private var count: Int?
    /// A result line after an action.
    @State private var result: String?
    /// Whether the clear confirmation is up.
    @State private var confirmingClear = false

    /// The row.
    var body: some View {
        // Buttons, then a result line.
        VStack(alignment: .leading, spacing: 6) {
            // Buttons.
            HStack {
                // Clear.
                Button(String(localized: "Clear History…", bundle: .module)) { confirmingClear = true }
                    // Needs the feature on.
                    .disabled(!isEnabled)
                // Each importer whose database exists.
                ForEach(ImportSource.allCases.filter { $0.existingPath() != nil }, id: \.self) { source in
                    // Import.
                    Button(String(localized: "Import from \(source.title)", bundle: .module)) {
                        // Run it.
                        runImport(source)
                    }
                    // Needs the feature on.
                    .disabled(!isEnabled)
                }
            }
            // The count or result.
            if let line = result ?? count.map({ String(localized: "\($0) items stored.", bundle: .module) }) {
                // Show it.
                Text(line)
                    // Small.
                    .font(.caption)
                    // Dim.
                    .foregroundStyle(.secondary)
            }
        }
        // Count on appear.
        .task { count = await ClipboardFeature.running?.historyCount() }
        // Confirm before clearing.
        .confirmationDialog(
            String(localized: "Clear clipboard history?", bundle: .module), isPresented: $confirmingClear
        ) {
            // Clear.
            Button(String(localized: "Clear History", bundle: .module), role: .destructive) {
                // Run it.
                Task {
                    // Clear.
                    await ClipboardFeature.running?.clearHistory()
                    // Recount.
                    count = await ClipboardFeature.running?.historyCount()
                    // Say so.
                    result = nil
                }
            }
        } message: {
            // What stays.
            Text("Pinned and saved items stay.", bundle: .module)
        }
    }

    /// Imports from another manager and reports the count.
    /// - Parameter source: Maccy or Alfred.
    private func runImport(_ source: ImportSource) {
        // Off the click.
        Task {
            // Import.
            do {
                // The number added.
                let added = try await ClipboardFeature.running?.importHistory(from: source) ?? 0
                // Report.
                result = String(localized: "Imported \(added) items from \(source.title).", bundle: .module)
            } catch {
                // Report.
                result = String(localized: "Couldn't read the \(source.title) history.", bundle: .module)
            }
            // Recount.
            count = await ClipboardFeature.running?.historyCount()
        }
    }
}

/// Live status of the permissions a setting needs, with a button to grant each missing one.
struct ClipboardPermissionStatus: View {
    /// The permissions center.
    let permissions: PermissionsCenter
    /// What's needed.
    let needed: [Permission]

    /// The rows.
    var body: some View {
        // One line each.
        VStack(alignment: .leading, spacing: 4) {
            // Each permission with a descriptor.
            ForEach(needed.compactMap { permissions.descriptor(for: $0) }) { descriptor in
                // Name, state, button.
                HStack(spacing: 6) {
                    // Granted or not.
                    let granted = permissions.state(of: descriptor.permission) == .granted
                    // Icon.
                    Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                        // Green or orange.
                        .foregroundStyle(granted ? .green : .orange)
                    // Name.
                    Text(descriptor.title)
                    // Button when missing.
                    if !granted {
                        // Ask macOS, then open the pane.
                        Button(String(localized: "Allow…", bundle: .module)) {
                            // The prompt where one exists.
                            Task { await permissions.request(descriptor.permission) }
                            // And the pane.
                            permissions.openSystemSettings(for: descriptor.permission)
                        }
                        // Small.
                        .controlSize(.small)
                    }
                }
                // Small text.
                .font(.caption)
            }
        }
    }
}

/// Display names for import sources.
extension ImportSource {
    /// The app's name.
    var title: String {
        // Per source; app names aren't translated.
        switch self {
        // Maccy.
        case .maccy: return "Maccy"
        // Alfred.
        case .alfred: return "Alfred"
        }
    }
}
