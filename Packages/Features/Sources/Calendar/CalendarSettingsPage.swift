// AppKit provides NSWorkspace.
import AppKit
// NotchKit provides the settings page and row types, the Keychain and the fetcher.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// The Calendar page in Settings.
extension CalendarFeature {
    /// The page: the switch, sources, the agenda, the island, the alert and the menu bar.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // Headings.
        let sources = String(localized: "Calendars", bundle: .module)
        // The agenda heading.
        let agenda = String(localized: "Agenda", bundle: .module)
        // The island heading.
        let island = String(localized: "Before a meeting", bundle: .module)
        // The alert heading.
        let alert = String(localized: "Full-screen alert", bundle: .module)
        // The menu bar heading.
        let menuBar = String(localized: "Menu bar", bundle: .module)
        // Minutes, for the pickers.
        let minutes: (Int) -> String = { count in
            // "At the start" for zero.
            count == 0
                ? String(localized: "At the start", bundle: .module)
                : String(localized: "\(count) min before", bundle: .module)
        }
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "calendar",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Access.
                SettingsRow(
                    id: "access", title: String(localized: "Access", bundle: .module), section: sources,
                    keywords: ["permission", "privacy", "allow", "reminders"]
                ) {
                    // Calendars and Reminders.
                    CalendarAccessSettingsRow(permissions: context.permissions)
                },
                // Which calendars show.
                SettingsRow(
                    id: "calendars", title: String(localized: "Shown calendars", bundle: .module), section: sources,
                    keywords: ["google", "outlook", "exchange", "icloud", "hide", "accounts"]
                ) {
                    // Toggles per calendar.
                    CalendarListSettingsRow(settings: settings)
                },
                // .ics links.
                SettingsRow(
                    id: "subscriptions", title: String(localized: "Calendar links (.ics)", bundle: .module),
                    section: sources, keywords: ["ics", "webcal", "subscribe", "link", "url"]
                ) {
                    // List and add form.
                    SubscriptionSettingsRow(settings: settings)
                },
                // CalDAV.
                SettingsRow(
                    id: "caldav", title: String(localized: "CalDAV accounts", bundle: .module), section: sources,
                    keywords: ["caldav", "fastmail", "nextcloud", "server", "account"]
                ) {
                    // List and add form.
                    CalDAVSettingsRow(settings: settings)
                },
                // Agenda length.
                SettingsRow(
                    id: "agendaDays", title: String(localized: "Days in the agenda", bundle: .module), section: agenda,
                    keywords: ["week", "days", "agenda"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: CalendarSettings.agendaDays,
                        title: String(localized: "Days in the agenda", bundle: .module),
                        choices: [1, 3, 5, 7, 14].map {
                            SettingChoice($0, String(localized: "\($0) days", bundle: .module))
                        })
                },
                // Reminders inline.
                SettingsRow(
                    id: "showReminders", title: String(localized: "Show due reminders", bundle: .module),
                    section: agenda, keywords: ["reminders", "todo", "due"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: CalendarSettings.showReminders,
                        title: String(localized: "Show due reminders", bundle: .module),
                        detail: String(localized: "Reminders due today appear above today's events.", bundle: .module))
                },
                // Declined events.
                SettingsRow(
                    id: "showDeclined", title: String(localized: "Show declined events", bundle: .module),
                    section: agenda, keywords: ["declined", "rsvp"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: CalendarSettings.showDeclined,
                        title: String(localized: "Show declined events", bundle: .module),
                        detail: String(localized: "Declined events never count down or alert.", bundle: .module))
                },
                // Default calendar.
                SettingsRow(
                    id: "defaultCalendar", title: String(localized: "New events go to", bundle: .module),
                    section: agenda, keywords: ["default", "calendar", "new event"]
                ) {
                    // The writable calendars.
                    DefaultCalendarSettingsRow(settings: settings)
                },
                // Default length.
                SettingsRow(
                    id: "defaultDuration", title: String(localized: "New event length", bundle: .module),
                    section: agenda, keywords: ["duration", "length"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: CalendarSettings.defaultDuration,
                        title: String(localized: "New event length", bundle: .module),
                        choices: [15, 30, 45, 60, 90, 120].map {
                            SettingChoice($0, CalendarFormatting.duration(minutes: $0))
                        })
                },
                // The countdown.
                SettingsRow(
                    id: "islandEnabled", title: String(localized: "Count down on the island", bundle: .module),
                    section: island, keywords: ["countdown", "upcoming", "island", "live activity"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: CalendarSettings.islandEnabled,
                        title: String(localized: "Count down on the island", bundle: .module),
                        detail: String(
                            localized: "The next meeting shows beside the notch, with a ring while it runs.",
                            bundle: .module))
                },
                // Lead time.
                SettingsRow(
                    id: "islandLead", title: String(localized: "Start the countdown", bundle: .module),
                    section: island, keywords: ["lead", "minutes", "before"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: CalendarSettings.islandLeadMinutes,
                        title: String(localized: "Start the countdown", bundle: .module),
                        choices: CalendarSettings.islandLeadChoices.map { SettingChoice($0, minutes($0)) })
                },
                // When it goes.
                SettingsRow(
                    id: "islandEnd", title: String(localized: "Take it off the island", bundle: .module),
                    section: island, keywords: ["dismiss", "end", "stay"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: CalendarSettings.islandEnd,
                        title: String(localized: "Take it off the island", bundle: .module),
                        choices: [
                            // At the start.
                            SettingChoice(.atStart, String(localized: "When it starts", bundle: .module)),
                            // At the end.
                            SettingChoice(.atEnd, String(localized: "When it ends", bundle: .module)),
                            // By hand.
                            SettingChoice(
                                .untilDismissed, String(localized: "When I join or dismiss it", bundle: .module)),
                        ])
                },
                // The alert.
                SettingsRow(
                    id: "alertEnabled", title: String(localized: "Full-screen meeting alert", bundle: .module),
                    section: alert, keywords: ["alert", "full screen", "takeover", "join"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: CalendarSettings.alertEnabled,
                        title: String(localized: "Full-screen meeting alert", bundle: .module),
                        detail: String(
                            localized: "Covers every display with a Join button when a meeting is about to start.",
                            bundle: .module))
                },
                // Only with a link.
                SettingsRow(
                    id: "alertOnlyWithLink", title: String(localized: "Only for online meetings", bundle: .module),
                    section: alert, keywords: ["link", "zoom", "meet", "teams"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: CalendarSettings.alertOnlyWithLink,
                        title: String(localized: "Only for online meetings", bundle: .module),
                        detail: String(localized: "Skip events without a meeting link.", bundle: .module))
                },
                // Timing.
                SettingsRow(
                    id: "alertTiming", title: String(localized: "Show the alert", bundle: .module), section: alert,
                    keywords: ["timing", "minutes", "before"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: CalendarSettings.alertMinutesBefore,
                        title: String(localized: "Show the alert", bundle: .module),
                        choices: CalendarSettings.alertChoices.map { SettingChoice($0, minutes($0)) })
                },
                // Preview.
                SettingsRow(
                    id: "alertPreview", title: String(localized: "Preview the alert", bundle: .module), section: alert,
                    keywords: ["preview", "test"]
                ) {
                    // A button.
                    LabeledContent(String(localized: "Preview the alert", bundle: .module)) {
                        // Show it with a sample meeting.
                        Button(String(localized: "Preview", bundle: .module)) {
                            // Show it.
                            CalendarFeature.previewAlert(settings: settings)
                        }
                    }
                },
                // The menu bar item.
                SettingsRow(
                    id: "menuBarEnabled", title: String(localized: "Calendar in the menu bar", bundle: .module),
                    section: menuBar, keywords: ["menu bar", "status item", "next meeting"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: CalendarSettings.menuBarEnabled,
                        title: String(localized: "Calendar in the menu bar", bundle: .module),
                        detail: String(
                            localized: "The next meeting and a month view, one click away.", bundle: .module))
                },
                // Its style.
                SettingsRow(
                    id: "menuBarStyle", title: String(localized: "Menu bar shows", bundle: .module), section: menuBar,
                    keywords: ["date", "icon", "style"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: CalendarSettings.menuBarStyle,
                        title: String(localized: "Menu bar shows", bundle: .module),
                        choices: [
                            // The meeting.
                            SettingChoice(.nextMeeting, String(localized: "Next meeting", bundle: .module)),
                            // The date.
                            SettingChoice(.dateIcon, String(localized: "Today's date", bundle: .module)),
                            // Both.
                            SettingChoice(.both, String(localized: "Both", bundle: .module)),
                        ])
                },
                // Days in its menu.
                SettingsRow(
                    id: "menuBarDays", title: String(localized: "Days in the menu", bundle: .module),
                    section: menuBar, keywords: ["days", "menu"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: CalendarSettings.menuBarDays,
                        title: String(localized: "Days in the menu", bundle: .module),
                        choices: [1, 2, 3, 5, 7].map {
                            SettingChoice($0, String(localized: "\($0) days", bundle: .module))
                        })
                },
                // Shortcuts.
                SettingsRow(
                    id: "shortcuts", title: String(localized: "Shortcuts", bundle: .module), section: menuBar,
                    keywords: ["shortcut", "hotkey", "join", "open"]
                ) {
                    // Two recorders.
                    VStack(alignment: .leading) {
                        // Join.
                        FeatureShortcutRow(
                            name: joinShortcut, title: String(localized: "Join the next meeting", bundle: .module))
                        // Open.
                        FeatureShortcutRow(
                            name: openShortcut, title: String(localized: "Open the next event", bundle: .module))
                    }
                },
            ])
    }
}

/// Calendar and Reminders access, with the button that fits each state.
struct CalendarAccessSettingsRow: View {
    /// Permission states and requests.
    let permissions: PermissionsCenter

    /// One line per permission.
    var body: some View {
        // Calendars, then Reminders.
        VStack(alignment: .leading, spacing: 6) {
            // Calendars.
            line(.calendars, title: String(localized: "Calendars", bundle: .module))
            // Reminders.
            line(.reminders, title: String(localized: "Reminders", bundle: .module))
        }
        // Make sure both can be asked for, even while the feature is off.
        .onAppear {
            // Calendars.
            permissions.register(.calendars)
            // Reminders.
            permissions.register(.reminders)
        }
    }

    /// One permission's state and button.
    /// - Parameters:
    ///   - permission: The permission.
    ///   - title: Its name.
    private func line(_ permission: Permission, title: String) -> some View {
        // Label, state, button.
        LabeledContent(title) {
            // State and button.
            HStack {
                // The state.
                switch permissions.state(of: permission) {
                // Allowed.
                case .granted:
                    // A green tick.
                    Label(String(localized: "Allowed", bundle: .module), systemImage: "checkmark.circle.fill")
                        // Green.
                        .foregroundStyle(.green)
                // Refused.
                case .denied:
                    // Only System Settings can change it.
                    Button(String(localized: "Open System Settings", bundle: .module)) {
                        // The pane.
                        permissions.openSystemSettings(for: permission)
                    }
                // Not asked.
                case .unknown:
                    // macOS's prompt.
                    Button(String(localized: "Allow Access", bundle: .module)) {
                        // Ask.
                        Task { await permissions.request(permission) }
                    }
                }
            }
        }
    }
}

/// A toggle for each calendar, grouped by account, plus the Internet Accounts link (CAL-03).
struct CalendarListSettingsRow: View {
    /// Typed preferences.
    let settings: SettingsStore

    /// The list.
    var body: some View {
        // Toggles, then the link.
        VStack(alignment: .leading, spacing: 6) {
            // The running feature's calendars.
            if let model = CalendarFeature.liveModel, !model.allCalendars.isEmpty {
                // Grouped by account, in first-seen order.
                let accounts = model.allCalendars.map(\.accountTitle).reduce(into: [String]()) { list, title in
                    // Each account once.
                    if !list.contains(title) { list.append(title) }
                }
                // Each account.
                ForEach(accounts, id: \.self) { account in
                    // Its name.
                    Text(account).font(.caption).foregroundStyle(.secondary)
                    // Its calendars.
                    ForEach(model.allCalendars.filter { $0.accountTitle == account }) { calendar in
                        // Shown or hidden.
                        Toggle(isOn: shown(calendar.id)) {
                            // Color and name.
                            HStack(spacing: 6) {
                                // The color.
                                Circle()
                                    // Its color.
                                    .fill(CalendarColor.color(calendar.colorHex, fallback: .accentColor))
                                    // Small.
                                    .frame(width: 8, height: 8)
                                // The name.
                                Text(calendar.title)
                            }
                        }
                    }
                }
            } else {
                // Nothing to list yet.
                Text(
                    "Calendars appear here once Calendar is on and has access, or once a link or account is added.",
                    bundle: .module
                )
                // Small.
                .font(.caption)
                // Secondary.
                .foregroundStyle(.secondary)
            }
            // Google, Outlook and Exchange come in through macOS.
            Button(String(localized: "Add Google, Outlook or Exchange Account…", bundle: .module)) {
                // Internet Accounts.
                CalendarActions.openInternetAccounts()
            }
        }
    }

    /// Whether a calendar shows, as a toggle binding over the hidden list.
    /// - Parameter id: The calendar.
    private func shown(_ id: String) -> Binding<Bool> {
        // Read and write the hidden list.
        Binding(
            get: { !settings[CalendarSettings.hiddenCalendars].contains(id) },
            set: { isShown in
                // The list.
                var hidden = settings[CalendarSettings.hiddenCalendars]
                // Remove or add.
                if isShown { hidden.removeAll { $0 == id } } else if !hidden.contains(id) { hidden.append(id) }
                // Save.
                settings[CalendarSettings.hiddenCalendars] = hidden
            })
    }
}

/// The calendar new events go to.
struct DefaultCalendarSettingsRow: View {
    /// Typed preferences.
    let settings: SettingsStore

    /// A menu of writable calendars.
    var body: some View {
        // Needs the running feature's list.
        if let model = CalendarFeature.liveModel, !model.writableCalendars.isEmpty {
            // The menu.
            Picker(
                String(localized: "New events go to", bundle: .module),
                selection: settings.binding(CalendarSettings.defaultCalendar)
            ) {
                // macOS's default.
                Text("Calendar's default", bundle: .module).tag("")
                // Each writable calendar.
                ForEach(model.writableCalendars) { calendar in
                    // "Work (Google)".
                    Text("\(calendar.title) (\(calendar.accountTitle))").tag(calendar.id)
                }
            }
        } else {
            // Not yet.
            LabeledContent(String(localized: "New events go to", bundle: .module)) {
                // macOS's default.
                Text("Calendar's default", bundle: .module).foregroundStyle(.secondary)
            }
        }
    }
}

/// The .ics links: listed with Remove, and a form to add one (CAL-03). Links go to the Keychain,
/// since many carry a private key.
struct SubscriptionSettingsRow: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// The name being typed.
    @State private var name = ""
    /// The link being typed.
    @State private var link = ""
    /// Why the last add failed.
    @State private var error: String?

    /// The list and the form.
    var body: some View {
        // List, then form.
        VStack(alignment: .leading, spacing: 6) {
            // The saved links.
            ForEach(subscriptions) { subscription in
                // Name and Remove.
                HStack {
                    // The name.
                    Label(subscription.title, systemImage: "link")
                    // Push Remove right.
                    Spacer()
                    // Remove.
                    Button(String(localized: "Remove", bundle: .module)) { remove(subscription) }
                }
            }
            // The form.
            HStack {
                // Name.
                TextField(
                    String(localized: "Name", bundle: .module), text: $name, prompt: Text("Name", bundle: .module)
                )
                // Narrow.
                .frame(width: 120)
                // Link.
                TextField(
                    String(localized: "webcal:// or https:// link", bundle: .module), text: $link,
                    prompt: Text("webcal:// or https:// link", bundle: .module))
                // Add.
                Button(String(localized: "Add", bundle: .module)) { add() }
                    // Needs a link.
                    .disabled(link.isEmpty)
            }
            // Bordered fields with their hints inside, not as form labels.
            .textFieldStyle(.roundedBorder)
            // The hints say what each field is.
            .labelsHidden()
            // The error.
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            // Where to find links.
            Text(
                "Google: Settings → your calendar → Secret address in iCal format. Outlook: Settings → Shared calendars → Publish.",
                bundle: .module
            )
            // Small.
            .font(.caption)
            // Secondary.
            .foregroundStyle(.secondary)
        }
    }

    /// The saved subscriptions.
    private var subscriptions: [ICSSubscription] {
        // Decode the setting.
        JSONSetting.decode([ICSSubscription].self, from: settings[CalendarSettings.subscriptions])
    }

    /// Adds the typed link.
    private func add() {
        // It must be a web link.
        guard RemoteCalendars.fetchURL(link) != nil else {
            // Explain.
            error = String(localized: "That isn't a calendar link.", bundle: .module)
            // Not added.
            return
        }
        // A new subscription.
        let subscription = ICSSubscription(
            id: UUID().uuidString,
            title: name.isEmpty ? String(localized: "Calendar", bundle: .module) : name)
        // The link goes to the Keychain.
        KeychainStore().setSecret(link.trimmingCharacters(in: .whitespaces), for: subscription.secretAccount)
        // The rest to the settings (which starts the fetch).
        settings[CalendarSettings.subscriptions] = JSONSetting.encode(subscriptions + [subscription])
        // Clear the form.
        name = ""
        // The link too.
        link = ""
        // No error.
        error = nil
    }

    /// Removes a subscription and its link.
    /// - Parameter subscription: The subscription.
    private func remove(_ subscription: ICSSubscription) {
        // Out of the Keychain.
        KeychainStore().setSecret(nil, for: subscription.secretAccount)
        // Out of the settings.
        settings[CalendarSettings.subscriptions] = JSONSetting.encode(subscriptions.filter { $0 != subscription })
        // Its calendar can't be hidden any more.
        settings[CalendarSettings.hiddenCalendars].removeAll { $0 == "ics:\(subscription.id)" }
    }
}

/// CalDAV accounts: listed with Remove, and a form that checks the account before adding it
/// (CAL-03). Passwords go to the Keychain.
struct CalDAVSettingsRow: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// The name being typed.
    @State private var name = ""
    /// The server being typed.
    @State private var server = ""
    /// The username being typed.
    @State private var username = ""
    /// The password being typed.
    @State private var password = ""
    /// Whether the check is running.
    @State private var isChecking = false
    /// Why the last add failed.
    @State private var error: String?

    /// The list and the form.
    var body: some View {
        // List, then form.
        VStack(alignment: .leading, spacing: 6) {
            // The saved accounts.
            ForEach(accounts) { account in
                // Name and Remove.
                HStack {
                    // Name and user.
                    Label("\(account.title) (\(account.username))", systemImage: "server.rack")
                    // Push Remove right.
                    Spacer()
                    // Remove.
                    Button(String(localized: "Remove", bundle: .module)) { remove(account) }
                }
            }
            // The form.
            Grid(alignment: .leading) {
                // Name and server.
                GridRow {
                    // Name.
                    TextField(
                        String(localized: "Name", bundle: .module), text: $name, prompt: Text("Name", bundle: .module))
                    // Server.
                    TextField(
                        String(localized: "https://caldav.example.com", bundle: .module), text: $server,
                        prompt: Text("https://caldav.example.com", bundle: .module))
                }
                // Username and password.
                GridRow {
                    // Username.
                    TextField(
                        String(localized: "Username", bundle: .module), text: $username,
                        prompt: Text("Username", bundle: .module))
                    // Password, hidden.
                    SecureField(
                        String(localized: "App password", bundle: .module), text: $password,
                        prompt: Text("App password", bundle: .module))
                }
            }
            // Bordered fields with their hints inside, not as form labels.
            .textFieldStyle(.roundedBorder)
            // The hints say what each field is.
            .labelsHidden()
            // Add, after checking.
            HStack {
                // Add.
                Button(String(localized: "Add Account", bundle: .module)) { add() }
                    // Needs everything.
                    .disabled(server.isEmpty || username.isEmpty || password.isEmpty || isChecking)
                // Busy.
                if isChecking { ProgressView().controlSize(.small) }
            }
            // The error.
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }

    /// The saved accounts.
    private var accounts: [CalDAVAccount] {
        // Decode the setting.
        JSONSetting.decode([CalDAVAccount].self, from: settings[CalendarSettings.caldavAccounts])
    }

    /// Checks the account by listing its calendars, then saves it.
    private func add() {
        // The server's address.
        guard let url = URL(string: server.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else {
            // Explain.
            error = String(localized: "Enter the server's https:// address.", bundle: .module)
            // Not added.
            return
        }
        // Busy.
        isChecking = true
        // What was typed.
        let (title, user, secret) = (name, username, password)
        // Check in the background.
        Task {
            // The client.
            let client = CalDAVClient(serverURL: url, username: user, password: secret, http: URLSessionFetcher())
            // List the calendars.
            do {
                // Any answer with calendars works.
                let calendars = try await client.calendars()
                // None is suspicious.
                guard !calendars.isEmpty else {
                    // Explain.
                    error = String(localized: "The account has no calendars.", bundle: .module)
                    // Not busy.
                    isChecking = false
                    // Not added.
                    return
                }
                // The account.
                let account = CalDAVAccount(
                    id: UUID().uuidString, title: title.isEmpty ? url.host() ?? "CalDAV" : title,
                    server: url.absoluteString, username: user)
                // The password to the Keychain.
                KeychainStore().setSecret(secret, for: account.secretAccount)
                // The rest to the settings (which starts the fetch).
                settings[CalendarSettings.caldavAccounts] = JSONSetting.encode(accounts + [account])
                // Clear the form.
                (name, server, username, password) = ("", "", "", "")
                // No error.
                error = nil
            } catch {
                // Explain.
                self.error = error.localizedDescription
            }
            // Not busy.
            isChecking = false
        }
    }

    /// Removes an account and its password.
    /// - Parameter account: The account.
    private func remove(_ account: CalDAVAccount) {
        // Out of the Keychain.
        KeychainStore().setSecret(nil, for: account.secretAccount)
        // Out of the settings.
        settings[CalendarSettings.caldavAccounts] = JSONSetting.encode(accounts.filter { $0 != account })
    }
}
