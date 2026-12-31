// AppKit opens the licenses.
import AppKit
// Foundation provides Bundle and URL.
import Foundation
// KeyboardShortcuts provides the shortcut recorder.
import KeyboardShortcuts
// SwiftUI provides the view types.
import SwiftUI

/// Stable IDs of the core Settings pages, for deep links (`settingsWindow.show(pageID:)`).
public enum CorePageID {
    /// General: login item, recovery, and the way to the pages that aren't in the sidebar.
    public static let general = "general"
    /// 12 or 24 hours, and the app's language if it has more than one (APP-04).
    public static let language = "language"
    /// Behavior: opening, closing, hiding, privacy, gestures and displays.
    public static let island = "island"
    /// Appearance: shape, size, materials, fill, clock, panel, type, motion (LOOK-*).
    public static let appearance = "appearance"
    /// Tabs: favorites, placement, sizes, shortcuts and header buttons (CORE-06…08).
    public static let tabs = "tabs"
    /// Shortcuts: the recordable shortcuts.
    public static let shortcuts = "shortcuts"
    /// Guide: things people want, each with the way to its setting (APP-03).
    public static let guide = "guide"
    /// Turned On: the features that are on. The others are on the pages of their groups (`FeatureGroup.pageID`).
    public static let features = "features"
    /// Permissions: the permissions center.
    public static let permissions = "permissions"
    /// Updates: whether and how to look for them (APP-07).
    public static let updates = "updates"
    /// Backup & Reset: the settings file, iCloud Drive, resetting and uninstalling (APP-05, APP-06).
    public static let backup = "backup"
    /// Feedback: an issue for GitHub and the crash reports on this Mac (APP-09).
    public static let feedback = "feedback"
    /// About: version, license, privacy.
    public static let about = "about"
}

/// The services the core pages read and change.
@MainActor
public struct CoreSettingsServices {
    /// Typed preferences.
    public let settings: SettingsStore
    /// Feature switches.
    public let features: FeatureRegistry
    /// Permission states.
    public let permissions: PermissionsCenter
    /// Open at login.
    public let loginItem: LoginItemController
    /// The island's tabs, buttons and look.
    public let island: IslandServices
    /// Connected displays.
    public let displays: DisplayDirectory
    /// Backups, resetting and uninstalling; nil leaves their page out.
    public let housekeeping: HousekeepingServices?
    /// Looks for updates; nil leaves the page out.
    public let updates: UpdateController?
    /// Shows the tour; nil leaves the guide out.
    public let welcome: WelcomeController?
    /// The crash reports; nil leaves the feedback page out.
    public let crashLogs: CrashLogs?

    /// Bundles the services.
    /// - Parameters:
    ///   - settings: Typed preferences.
    ///   - features: Feature switches.
    ///   - permissions: Permission states.
    ///   - loginItem: Open at login.
    ///   - island: The island's tabs, buttons and look.
    ///   - displays: Connected displays.
    ///   - housekeeping: Backups, resetting and uninstalling.
    ///   - updates: Looks for updates.
    ///   - welcome: Shows the tour.
    ///   - crashLogs: The crash reports.
    public init(
        settings: SettingsStore,
        features: FeatureRegistry,
        permissions: PermissionsCenter,
        loginItem: LoginItemController,
        island: IslandServices,
        displays: DisplayDirectory,
        housekeeping: HousekeepingServices? = nil,
        updates: UpdateController? = nil,
        welcome: WelcomeController? = nil,
        crashLogs: CrashLogs? = nil
    ) {
        // Store the settings.
        self.settings = settings
        // Store the registry.
        self.features = features
        // Store the permissions center.
        self.permissions = permissions
        // Store the login item.
        self.loginItem = loginItem
        // Store the island services.
        self.island = island
        // Store the displays.
        self.displays = displays
        // Store the housekeeping.
        self.housekeeping = housekeeping
        // Store the updates.
        self.updates = updates
        // Store the tour.
        self.welcome = welcome
        // Store the crash reports.
        self.crashLogs = crashLogs
    }
}

/// Builds and registers the core Settings pages. Later milestones add their own pages the same way.
@MainActor
public enum CoreSettingsPages {
    /// Position of the first page about features; the groups follow it.
    static let featuresOrder = 40
    /// The heading above the pages about features in the sidebar.
    static var featuresHeading: String { String(localized: "Features", bundle: .texts) }

    /// Registers every core page.
    /// - Parameters:
    ///   - catalog: Where pages go.
    ///   - services: What the pages read and change.
    public static func register(in catalog: SettingsCatalog, services: CoreSettingsServices) {
        // What somebody needs now and then, so General lists it and the sidebar stays short: first what's set up once.
        var setup: [SettingsPage] = []
        // The guide, when there's a tour to show.
        if let welcome = services.welcome {
            // Its goals lead to all the other pages.
            setup.append(SettingsGuide.page(welcome: welcome, actions: services.island.actions).tinted(.orange))
        }
        // The time format (with the language, if there are several), the shortcuts and the permissions.
        setup += [language().tinted(.blue), shortcuts(), permissions(services).tinted(.blue)]
        // Then what keeps the app going.
        var care: [SettingsPage] = []
        // Updates, where there's a real updater behind it.
        if let updates = services.updates { care.append(self.updates(updates, settings: services.settings)) }
        // Backup, reset and uninstall.
        if let housekeeping = services.housekeeping {
            // Only where there's something real behind it.
            care.append(backup(housekeeping, settings: services.settings))
        }
        // Feedback, with the crash reports.
        if let crashLogs = services.crashLogs { care.append(feedback(crashLogs, services: services)) }
        // About.
        care.append(about())
        // Each of them.
        for var page in setup + care {
            // Back leads to General.
            page.parentID = CorePageID.general
            // Known to the search and to links, like every page.
            catalog.register(page)
        }
        // General, which leads to all of those.
        catalog.register(general(services, setup: setup, care: care))
        // Appearance.
        catalog.register(appearance(services).tinted(.cyan))
        // Island behavior.
        catalog.register(island(services).tinted(.blue))
        // Tabs and header buttons.
        catalog.register(tabs(services).tinted(.indigo))
        // Each feature's own page, and the groups that list them.
        FeatureSettingsPages.register(in: catalog, services: services)
        // Above the groups: what's on.
        catalog.register(features(services, featurePages: catalog.pages))
    }

    /// General: open at login, the pages that aren't in the sidebar, and recovery (CORE-11, CORE-12).
    /// - Parameters:
    ///   - services: The shared services.
    ///   - setup: The pages for setting the app up.
    ///   - care: The pages for looking after it.
    static func general(
        _ services: CoreSettingsServices, setup: [SettingsPage], care: [SettingsPage]
    ) -> SettingsPage {
        // The heading above the first pages.
        let settingUp = String(localized: "Setting it up", bundle: .texts)
        // The heading above the others.
        let lookingAfter = String(localized: "Looking after it", bundle: .texts)
        // The "Recovery" heading.
        let recovery = String(localized: "Recovery", bundle: .texts)
        // Build the page.
        return SettingsPage(
            id: CorePageID.general,
            title: String(localized: "General", bundle: .texts),
            systemImage: "gearshape",
            order: 0,
            rows: [
                // Open at login.
                SettingsRow(
                    id: "loginItem", title: String(localized: "Open at login", bundle: .texts),
                    keywords: ["startup", "launch", "boot", "login item"]
                ) {
                    // Toggle plus notes.
                    LoginItemRow(loginItem: services.loginItem)
                }
            ]
                // The pages, each in a row.
                + setup.map { .link(to: $0, section: settingUp) } + care.map { .link(to: $0, section: lookingAfter) }
                + [
                    // The emergency shortcut switch.
                    SettingsRow(
                        id: "emergencyShortcut", title: String(localized: "Emergency quit shortcut", bundle: .texts),
                        section: recovery, keywords: ["escape", "panic", "kill", "stuck", "force quit"]
                    ) {
                        // Toggle with explanation.
                        SettingToggleRow(
                            settings: services.settings, key: CoreSettings.emergencyShortcutEnabled,
                            title: String(localized: "Emergency quit shortcut", bundle: .texts),
                            detail: String(
                                localized: "Press ⌃⌥⌘⎋ to quit BetterNotchOut at once if it ever gets in your way.",
                                bundle: .texts))
                    },
                    // Restart.
                    SettingsRow(
                        id: "restart", title: String(localized: "Restart BetterNotchOut", bundle: .texts),
                        section: recovery, keywords: ["relaunch", "reload"]
                    ) {
                        // Label plus button.
                        LabeledContent(String(localized: "Restart BetterNotchOut", bundle: .texts)) {
                            // Quit and reopen.
                            Button {
                                // Relaunch.
                                AppLifecycle.restart()
                            } label: {
                                // Label.
                                Text("Restart", bundle: .texts)
                            }
                        }
                    },
                    // Force quit.
                    SettingsRow(
                        id: "forceQuit", title: String(localized: "Force quit BetterNotchOut", bundle: .texts),
                        section: recovery, keywords: ["kill", "stop", "exit"]
                    ) {
                        // Label plus button.
                        LabeledContent(String(localized: "Force quit BetterNotchOut", bundle: .texts)) {
                            // Quit without cleanup.
                            Button(role: .destructive) {
                                // End the process.
                                AppLifecycle.forceQuit()
                            } label: {
                                // Label.
                                Text("Force Quit", bundle: .texts)
                            }
                        }
                    },
                ], settingPrefixes: ["app."])
    }

    /// Island: how it opens and closes (CORE-04, CORE-05).
    /// - Parameter services: The shared services.
    static func island(_ services: CoreSettingsServices) -> SettingsPage {
        // Shorthand for the store.
        let settings = services.settings
        // The "Opening" heading.
        let opening = String(localized: "Opening", bundle: .texts)
        // The "Closing" heading.
        let closing = String(localized: "Closing", bundle: .texts)
        // Build the page.
        return SettingsPage(
            id: CorePageID.island,
            title: String(localized: "Behavior", bundle: .texts),
            systemImage: "rectangle.topthird.inset.filled",
            order: 10,
            rows: [
                // Hover to open.
                SettingsRow(
                    id: "openOnHover", title: String(localized: "Open when hovering", bundle: .texts),
                    section: opening, keywords: ["hover", "mouse", "pointer", "peek"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: CoreSettings.openOnHover,
                        title: String(localized: "Open when hovering", bundle: .texts),
                        detail: String(
                            localized: "You can always click the island or press the shortcut to open it.",
                            bundle: .texts))
                },
                // Hover delay.
                SettingsRow(
                    id: "hoverOpenDelay", title: String(localized: "Hover delay", bundle: .texts),
                    section: opening, keywords: ["hover", "delay", "wait", "speed"], isMore: true
                ) {
                    // Seconds slider.
                    SecondsSliderRow(
                        settings: settings, key: CoreSettings.hoverOpenDelay,
                        title: String(localized: "Hover delay", bundle: .texts),
                        range: CoreSettings.hoverOpenDelayRange)
                },
                // Close on pointer exit.
                SettingsRow(
                    id: "closeOnPointerExit",
                    title: String(localized: "Close when the pointer leaves", bundle: .texts),
                    section: closing, keywords: ["leave", "exit", "mouse", "auto"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: CoreSettings.closeOnPointerExit,
                        title: String(localized: "Close when the pointer leaves", bundle: .texts))
                },
                // Exit delay.
                SettingsRow(
                    id: "pointerExitCloseDelay", title: String(localized: "Close delay", bundle: .texts),
                    section: closing, keywords: ["leave", "exit", "delay"], isMore: true
                ) {
                    // Seconds slider.
                    SecondsSliderRow(
                        settings: settings, key: CoreSettings.pointerExitCloseDelay,
                        title: String(localized: "Close delay", bundle: .texts),
                        range: CoreSettings.pointerExitCloseDelayRange)
                },
                // Idle timeout.
                SettingsRow(
                    id: "idleCloseTimeout", title: String(localized: "Close after inactivity", bundle: .texts),
                    section: closing, keywords: ["idle", "timeout", "inactive", "never"], isMore: true
                ) {
                    // Picker.
                    TimeoutPickerRow(
                        settings: settings, key: CoreSettings.idleCloseTimeout,
                        title: String(localized: "Close after inactivity", bundle: .texts),
                        choices: CoreSettings.idleCloseTimeoutChoices)
                },
                // Click outside.
                SettingsRow(
                    id: "closeOnClickOutside",
                    title: String(localized: "Close when clicking elsewhere", bundle: .texts),
                    section: closing, keywords: ["click", "outside", "elsewhere"], isMore: true
                ) {
                    // Toggle with a note about Esc.
                    SettingToggleRow(
                        settings: settings, key: CoreSettings.closeOnClickOutside,
                        title: String(localized: "Close when clicking elsewhere", bundle: .texts),
                        detail: String(localized: "Esc always closes the open island.", bundle: .texts))
                },
            ] + behaviorRows(services),
            settingPrefixes: ["island.", "beh.", "display.*.enabled", "displays.popupsFollowPointer", "activities."])
    }

    /// Shortcuts: the recordable ones (INP-01; more arrive with later features).
    static func shortcuts() -> SettingsPage {
        // Build the page.
        SettingsPage(
            id: CorePageID.shortcuts,
            title: String(localized: "Shortcuts", bundle: .texts),
            systemImage: "keyboard",
            order: 30,
            rows: [
                // Toggle shortcut recorder.
                SettingsRow(
                    id: "toggleIsland", title: String(localized: "Open or close the island", bundle: .texts),
                    keywords: ["hotkey", "keyboard", "control option n", "⌃⌥N"]
                ) {
                    // Label plus recorder.
                    LabeledContent(String(localized: "Open or close the island", bundle: .texts)) {
                        // KeyboardShortcuts stores the user's choice itself.
                        KeyboardShortcuts.Recorder(for: .toggleIsland)
                    }
                },
                // Hide shortcut recorder (BEH-06).
                SettingsRow(
                    id: "hideIsland", title: String(localized: "Hide or show the island", bundle: .texts),
                    keywords: ["hotkey", "keyboard", "option space", "⌥Space", "hide"]
                ) {
                    // Label plus recorder.
                    LabeledContent(String(localized: "Hide or show the island", bundle: .texts)) {
                        // KeyboardShortcuts stores the user's choice itself.
                        KeyboardShortcuts.Recorder(for: .hideIsland)
                    }
                },
                // Where per-tab shortcuts live.
                SettingsRow(
                    id: "tabShortcutsInfo", title: String(localized: "Tab shortcuts", bundle: .texts),
                    keywords: ["tab", "hotkey", "open on"]
                ) {
                    // Explanation.
                    Text("Give each tab its own shortcut in Tabs.", bundle: .texts)
                        // Dimmed.
                        .foregroundStyle(.secondary)
                },
                // The fixed emergency shortcut, for reference.
                SettingsRow(
                    id: "emergencyShortcutInfo", title: String(localized: "Emergency quit", bundle: .texts),
                    keywords: ["escape", "panic", "force quit"]
                ) {
                    // Label plus the key combination.
                    LabeledContent {
                        // The keys.
                        Text(verbatim: "⌃⌥⌘⎋")
                            // Monospaced reads like keycaps.
                            .monospaced()
                    } label: {
                        // Title.
                        Text("Emergency quit", bundle: .texts)
                        // Where to turn it off.
                        Text("Turn it on or off in General → Recovery.", bundle: .texts)
                    }
                },
            ], settingPrefixes: ["\(AppTraces.shortcutPrefix)toggleIsland", "\(AppTraces.shortcutPrefix)hideIsland"])
    }

    /// Turned On: the features that are on, from all groups. Its ID is still "features", because that's where links,
    /// the guide and the tour have always led.
    /// - Parameters:
    ///   - services: The shared services.
    ///   - featurePages: The features' own pages.
    static func features(_ services: CoreSettingsServices, featurePages: [SettingsPage]) -> SettingsPage {
        // Every feature, by name.
        let items = FeatureListItem.sorted(services.features.featureTypes).map {
            // What its row shows.
            FeatureListItem(type: $0, featurePages: featurePages)
        }
        // Build the page.
        var page = SettingsPage(
            id: CorePageID.features, title: String(localized: "Turned On", bundle: .texts), systemImage: "switch.2",
            order: featuresOrder, rows: [])
        // Its rows change with the switches.
        page.liveContent = { AnyView(TurnedOnList(items: items, registry: services.features)) }
        // With the groups.
        page.heading = featuresHeading
        // The color of a switch that's on.
        page.tint = .green
        // Ready.
        return page
    }

    /// Permissions: the permissions center (APP-02).
    /// - Parameter services: The shared services.
    static func permissions(_ services: CoreSettingsServices) -> SettingsPage {
        // One row per registered permission.
        var rows = services.permissions.descriptors.map { descriptor in
            // The permission's row.
            SettingsRow(
                id: "permission.\(descriptor.permission.id)", title: descriptor.title,
                keywords: ["privacy", "security", "allow", "grant", descriptor.permission.id]
            ) {
                // Which features can't run without it.
                let needing = services.features.featureTypes.filter {
                    // It's among those they need.
                    $0.requiredPermissions.contains(descriptor.permission)
                }
                // State, reason, actions and steps.
                PermissionRow(
                    descriptor: descriptor, center: services.permissions, neededBy: needing.map { $0.displayName })
            }
        }
        // Before everything else, when nothing else helps.
        if AppCopy.current.place == .translocated {
            // The note.
            rows.insert(
                SettingsRow(
                    id: "moveToApplications", title: String(localized: "Move to Applications", bundle: .texts)
                ) { MoveToApplicationsNote() }, at: 0)
        }
        // How the app asks for the rest.
        rows.append(
            SettingsRow(
                id: "permissionsPolicy", title: String(localized: "Other permissions", bundle: .texts),
                keywords: ["camera", "microphone", "screen recording", "privacy"]
            ) {
                // Explanation.
                Text(
                    "BetterNotchOut asks for other permissions only when you turn on a feature that needs one, and says why.",
                    bundle: .texts
                )
                // Dimmed.
                .foregroundStyle(.secondary)
            })
        // For somebody who wants to help.
        rows.append(
            SettingsRow(
                id: "diagnostics", title: String(localized: "Diagnostics", bundle: .texts),
                keywords: ["copy", "report", "problem", "support", "version", "help"]
            ) { DiagnosticsRow(permissions: services.permissions, features: services.features) })
        // Build the page.
        return SettingsPage(
            id: CorePageID.permissions,
            title: String(localized: "Permissions", bundle: .texts),
            systemImage: "lock.shield",
            order: 50,
            rows: rows)
    }

    /// About: version, license and privacy.
    static func about() -> SettingsPage {
        // The marketing version from Info.plist.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        // The build number from Info.plist.
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        // Build the page.
        return SettingsPage(
            id: CorePageID.about,
            title: String(localized: "About", bundle: .texts),
            systemImage: "info.circle",
            order: 90,
            rows: [
                // Version.
                SettingsRow(id: "version", title: String(localized: "Version", bundle: .texts), keywords: ["build"]) {
                    // Label plus value.
                    LabeledContent(String(localized: "Version", bundle: .texts)) {
                        // e.g. "0.1.0 (1)".
                        Text(verbatim: "\(version) (\(build))")
                            // Selectable for bug reports.
                            .textSelection(.enabled)
                    }
                },
                // License.
                SettingsRow(
                    id: "license", title: String(localized: "License", bundle: .texts),
                    keywords: ["gpl", "open source", "free"]
                ) {
                    // Label plus value.
                    LabeledContent(String(localized: "License", bundle: .texts)) {
                        // The license name.
                        Text("Free and open source under GPL-3.0", bundle: .texts)
                    }
                },
                // The libraries' licenses, which ask to come along with the app.
                SettingsRow(
                    id: "licenses", title: String(localized: "Licenses of the libraries", bundle: .texts),
                    keywords: ["credits", "acknowledgements", "legal", "mit", "sparkle"]
                ) {
                    // Label plus button.
                    LabeledContent {
                        // In the user's text editor.
                        Button {
                            // Only the app has the file; tests don't.
                            if let file = Bundle.main.url(forResource: "Licenses", withExtension: "txt") {
                                // Opened as any other text.
                                NSWorkspace.shared.open(file)
                            }
                        } label: {
                            // Label.
                            Text("Show", bundle: .texts)
                        }
                    } label: {
                        // Label.
                        Text("Licenses of the libraries", bundle: .texts)
                    }
                },
                // Privacy.
                SettingsRow(
                    id: "privacy", title: String(localized: "Privacy", bundle: .texts),
                    keywords: ["telemetry", "analytics", "tracking", "network"]
                ) {
                    // Label plus statement.
                    LabeledContent {
                        // The statement.
                        Text(
                            "No telemetry. Nothing leaves your Mac unless you turn on a feature that needs the network.",
                            bundle: .texts
                        )
                        // Wrap.
                        .multilineTextAlignment(.trailing)
                    } label: {
                        // Label.
                        Text("Privacy", bundle: .texts)
                    }
                },
                // Source code.
                SettingsRow(
                    id: "source", title: String(localized: "Source code", bundle: .texts),
                    keywords: ["github", "issues", "feedback"]
                ) {
                    // Only when the URL parses (it always does; this avoids a force unwrap).
                    if let url = URL(string: "https://github.com/zakiaminn/BetterNotchOut") {
                        // Opens in the browser.
                        Link(destination: url) {
                            // Label.
                            Text("Source code on GitHub", bundle: .texts)
                        }
                    }
                },
            ])
    }
}
