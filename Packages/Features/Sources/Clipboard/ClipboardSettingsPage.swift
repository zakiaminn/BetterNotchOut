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
        let history = String(localized: "History", bundle: .texts)
        // Privacy heading.
        let privacy = String(localized: "Privacy", bundle: .texts)
        // Links heading.
        let links = String(localized: "Links", bundle: .texts)
        // Actions heading.
        let actions = String(localized: "Actions", bundle: .texts)
        // Saved heading.
        let saved = String(localized: "Saved and snippets", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "doc.on.clipboard",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The shortcut.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Open history", bundle: .texts), section: history,
                    keywords: ["shortcut", "hotkey", "control option c"]
                ) {
                    // The recorder.
                    LabeledContent(String(localized: "Open history", bundle: .texts)) {
                        // Records the shortcut.
                        KeyboardShortcuts.Recorder(for: historyShortcut)
                    }
                },
                // Style.
                SettingsRow(
                    id: "style", title: String(localized: "Show history as", bundle: .texts), section: history,
                    keywords: ["panel", "strip", "bottom", "style"], isMore: true
                ) {
                    // Two styles.
                    ChoicePickerRow(
                        settings: settings, key: ClipboardSettings.style,
                        title: String(localized: "Show history as", bundle: .texts),
                        choices: [
                            // The island tab.
                            SettingChoice(.panel, String(localized: "A tab on the island", bundle: .texts)),
                            // The strip.
                            SettingChoice(.strip, String(localized: "A strip along the bottom", bundle: .texts)),
                        ])
                },
                // Limit.
                SettingsRow(
                    id: "historyLimit", title: String(localized: "Keep", bundle: .texts), section: history,
                    keywords: ["limit", "size", "items", "count"]
                ) {
                    // A menu of sizes.
                    ChoicePickerRow(
                        settings: settings, key: ClipboardSettings.historyLimit,
                        title: String(localized: "Keep", bundle: .texts),
                        detail: String(localized: "Pinned and saved items are always kept.", bundle: .texts),
                        choices: ClipboardSettings.historyLimitChoices.map {
                            // "200 items".
                            SettingChoice($0, String(localized: "\($0) items", bundle: .texts))
                        })
                },
                // Paste on pick.
                SettingsRow(
                    id: "pasteOnPick", title: String(localized: "Paste when picking", bundle: .texts),
                    section: history, keywords: ["paste", "accessibility", "1-9", "digits"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.pasteOnPick,
                        title: String(localized: "Paste when picking", bundle: .texts),
                        detail: String(
                            localized:
                                "Picking a clip, or pressing 1–9 while the history is open, pastes it into the app you were using. Needs Accessibility; without it, picks are only copied. ⌥-click pastes plain text.",
                            bundle: .texts))
                },
                // Copy twice.
                SettingsRow(
                    id: "copyTwiceToOpen", title: String(localized: "Copy twice to open", bundle: .texts),
                    section: history, keywords: ["double", "copy", "twice"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.copyTwiceToOpen,
                        title: String(localized: "Copy twice to open", bundle: .texts),
                        detail: String(
                            localized: "Pressing ⌘C twice quickly opens the history.", bundle: .texts))
                },
                // Sound.
                SettingsRow(
                    id: "captureSound", title: String(localized: "Play a sound on copy", bundle: .texts),
                    section: history, keywords: ["sound", "audio"], isMore: true
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.captureSound,
                        title: String(localized: "Play a sound on copy", bundle: .texts))
                },
                // Auto-clear.
                SettingsRow(
                    id: "autoClearAfter", title: String(localized: "Empty the clipboard after", bundle: .texts),
                    section: history, keywords: ["auto", "clear", "empty", "idle", "privacy"], isMore: true
                ) {
                    // Times, or never.
                    TimeoutPickerRow(
                        settings: settings, key: ClipboardSettings.autoClearAfter,
                        title: String(localized: "Empty the clipboard after", bundle: .texts),
                        choices: ClipboardSettings.autoClearChoices)
                },
                // Pause.
                SettingsRow(
                    id: "paused", title: String(localized: "Pause history", bundle: .texts), section: history,
                    keywords: ["pause", "stop", "private"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.paused,
                        title: String(localized: "Pause history", bundle: .texts))
                },
                // Clear and import.
                SettingsRow(
                    id: "manage", title: String(localized: "Clear history", bundle: .texts), section: history,
                    keywords: ["clear", "delete", "import", "maccy", "alfred"]
                ) {
                    // Buttons that act on the running feature.
                    ClipboardManageRow(isEnabled: context.isEnabled)
                },
                // Password managers.
                SettingsRow(
                    id: "ignorePasswordManagers", title: String(localized: "Ignore password managers", bundle: .texts),
                    section: privacy, keywords: ["password", "1password", "bitwarden", "keychain", "secret"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.ignorePasswordManagers,
                        title: String(localized: "Ignore password managers", bundle: .texts),
                        detail: String(
                            localized:
                                "Passwords and other text marked as concealed or temporary are never stored, whatever this says.",
                            bundle: .texts))
                },
                // Generated content.
                SettingsRow(
                    id: "ignoreAutoGenerated", title: String(localized: "Ignore generated content", bundle: .texts),
                    section: privacy, keywords: ["generated", "automatic"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.ignoreAutoGenerated,
                        title: String(localized: "Ignore generated content", bundle: .texts),
                        detail: String(
                            localized: "Skips what apps put on the clipboard by themselves rather than from a copy.",
                            bundle: .texts))
                },
                // Ignored apps.
                SettingsRow(
                    id: "ignoredApps", title: String(localized: "Ignore these apps", bundle: .texts), section: privacy,
                    keywords: ["apps", "exclude", "ignore"], isMore: true
                ) {
                    // The app list.
                    AppListRow(
                        settings: settings, key: ClipboardSettings.ignoredApps,
                        title: String(localized: "Ignore these apps", bundle: .texts))
                },
                // Link cleaning.
                SettingsRow(
                    id: "linkCleaning", title: String(localized: "Clean links", bundle: .texts), section: links,
                    keywords: ["tracking", "utm", "clean", "url"], isMore: true
                ) {
                    // Three choices.
                    ChoicePickerRow(
                        settings: settings, key: ClipboardSettings.linkCleaning,
                        title: String(localized: "Clean links", bundle: .texts),
                        detail: String(
                            localized: "Removes tracking parameters such as utm_source from copied links.",
                            bundle: .texts),
                        choices: [
                            // Off.
                            SettingChoice(.off, String(localized: "Off", bundle: .texts)),
                            // Offer.
                            SettingChoice(.offer, String(localized: "Offer a clean copy", bundle: .texts)),
                            // Automatic.
                            SettingChoice(.automatic, String(localized: "Clean on copy", bundle: .texts)),
                        ])
                },
                // Link previews.
                SettingsRow(
                    id: "linkPreviews", title: String(localized: "Link previews", bundle: .texts), section: links,
                    keywords: ["preview", "title", "favicon", "icon"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.linkPreviews,
                        title: String(localized: "Link previews", bundle: .texts),
                        detail: String(
                            localized:
                                "Shows the page title and icon for copied links. This opens the link's website over HTTPS, without cookies.",
                            bundle: .texts))
                },
                // Smart actions.
                SettingsRow(
                    id: "smartActions", title: String(localized: "Smart actions", bundle: .texts), section: actions,
                    keywords: ["phone", "json", "math", "color", "email", "calculate"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.smartActions,
                        title: String(localized: "Smart actions", bundle: .texts),
                        detail: String(
                            localized:
                                "Offers to call numbers, write to addresses, format JSON, work out sums and convert colors.",
                            bundle: .texts))
                },
                // Rewrite.
                SettingsRow(
                    id: "aiRewrite", title: String(localized: "Rewrite with Apple Intelligence", bundle: .texts),
                    section: actions, keywords: ["ai", "proofread", "rewrite", "apple intelligence"], isMore: true
                ) {
                    // Toggle with availability.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.aiRewrite,
                        title: String(localized: "Rewrite with Apple Intelligence", bundle: .texts),
                        detail: AIRewriter.isAvailable
                            ? String(localized: "Proofreads and rewrites copied text on this Mac.", bundle: .texts)
                            : String(
                                localized: "Needs macOS 26 with Apple Intelligence turned on.", bundle: .texts))
                },
                // Sync.
                SettingsRow(
                    id: "syncSaved", title: String(localized: "Sync through iCloud Drive", bundle: .texts),
                    section: saved, keywords: ["icloud", "sync", "snippets", "lists"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: ClipboardSettings.syncSaved,
                        title: String(localized: "Sync through iCloud Drive", bundle: .texts),
                        detail: SavedSync.defaultFolder == nil
                            ? String(localized: "Turn on iCloud Drive in System Settings first.", bundle: .texts)
                            : String(
                                localized:
                                    "Saved lists and snippets (not history) go to iCloud Drive, so your other Macs see them.",
                                bundle: .texts))
                },
                // Text expansion.
                SettingsRow(
                    id: "textExpansion", title: String(localized: "Text expansion", bundle: .texts), section: saved,
                    keywords: ["abbreviation", "expand", "snippet", "typing", "input monitoring"], isMore: true
                ) {
                    // Toggle, then the permissions it needs.
                    VStack(alignment: .leading, spacing: 6) {
                        // The toggle.
                        SettingToggleRow(
                            settings: settings, key: ClipboardSettings.textExpansion,
                            title: String(localized: "Text expansion", bundle: .texts),
                            detail: String(
                                localized:
                                    "Typing a snippet's abbreviation replaces it with the snippet. Needs Input Monitoring to notice the typing and Accessibility to type the snippet.",
                                bundle: .texts))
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
                Button(String(localized: "Clear History…", bundle: .texts)) { confirmingClear = true }
                    // Needs the feature on.
                    .disabled(!isEnabled)
                // Each importer whose database exists.
                ForEach(ImportSource.allCases.filter { $0.existingPath() != nil }, id: \.self) { source in
                    // Import.
                    Button(String(localized: "Import from \(source.title)", bundle: .texts)) {
                        // Run it.
                        runImport(source)
                    }
                    // Needs the feature on.
                    .disabled(!isEnabled)
                }
            }
            // The count or result.
            if let line = result ?? count.map({ String(localized: "\($0) items stored.", bundle: .texts) }) {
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
            String(localized: "Clear clipboard history?", bundle: .texts), isPresented: $confirmingClear
        ) {
            // Clear.
            Button(String(localized: "Clear History", bundle: .texts), role: .destructive) {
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
            Text("Pinned and saved items stay.", bundle: .texts)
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
                result = String(localized: "Imported \(added) items from \(source.title).", bundle: .texts)
            } catch {
                // Report.
                result = String(localized: "Couldn't read the \(source.title) history.", bundle: .texts)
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
                        Button(String(localized: "Allow…", bundle: .texts)) {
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
