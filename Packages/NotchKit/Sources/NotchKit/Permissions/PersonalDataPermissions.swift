// Contacts provides the contacts authorization status.
import Contacts
// EventKit provides the calendars and reminders authorization status.
import EventKit
// Foundation provides URL.
import Foundation

/// Permissions for the user's own data: calendars, reminders and contacts.
extension Permission {
    /// Privacy & Security → Calendars (full access): the Calendar tab, alerts and Up Next.
    public static let calendars = Permission("calendars")
    /// Privacy & Security → Reminders (full access): due reminders and quick-add.
    public static let reminders = Permission("reminders")
    /// Privacy & Security → Contacts: picking who a quick message goes to.
    public static let contacts = Permission("contacts")
}

/// Descriptors for the personal-data permissions. A feature whose page has a row for one names it in
/// `Feature.permissionDescriptors`; the others register theirs when they start (registering twice is
/// harmless). So the Permissions page lists only what's in use.
extension PermissionDescriptor {
    /// The fallback when a System Settings link can't be built.
    private static let systemSettings = URL(fileURLWithPath: "/System/Applications/System Settings.app")

    /// Calendars: read events, and add or change the ones the user edits from the notch.
    public static let calendars = PermissionDescriptor(
        permission: .calendars,
        title: String(localized: "Calendars", bundle: .texts),
        reason: String(
            localized:
                "Shows your events from the accounts in System Settings → Internet Accounts, and adds or changes events you edit from the notch.",
            bundle: .texts),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
            ?? systemSettings,
        suggestsRestartAfterGrant: false,
        check: {
            // Only full access lets us read events; not asked yet stays unknown.
            eventKitState(await EventKitAccess.shared.status(for: .event))
        },
        request: {
            // macOS's own prompt, remembered so the next check is right.
            await EventKitAccess.shared.request(.event)
        }
    )

    /// Reminders: show due reminders and add or complete them.
    public static let reminders = PermissionDescriptor(
        permission: .reminders,
        title: String(localized: "Reminders", bundle: .texts),
        reason: String(
            localized: "Shows reminders that are due and lets you add and complete them from the notch.",
            bundle: .texts),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")
            ?? systemSettings,
        suggestsRestartAfterGrant: false,
        check: {
            // Only full access lets us read reminders; not asked yet stays unknown.
            eventKitState(await EventKitAccess.shared.status(for: .reminder))
        },
        request: {
            // macOS's own prompt, remembered so the next check is right.
            await EventKitAccess.shared.request(.reminder)
        }
    )

    /// Contacts: find who a quick message goes to.
    public static let contacts = PermissionDescriptor(
        permission: .contacts,
        title: String(localized: "Contacts", bundle: .texts),
        reason: String(
            localized:
                "Finds the person you type when sending a quick message, and shows the name and picture of who calls or writes to you. Nothing is copied or sent anywhere.",
            bundle: .texts),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")
            ?? systemSettings,
        // Allowing it in macOS's question counts at once.
        suggestsRestartAfterGrant: false,
        // But the Contacts framework remembers a "no" as long as the app runs, and asking again returns the same
        // (macOS 26.3). It doesn't remember "never asked".
        keepsRefusalUntilRestart: true,
        check: {
            // Authorized is enough to search; not asked yet stays unknown.
            contactsState(CNContactStore.authorizationStatus(for: .contacts))
        },
        request: {
            // macOS's own prompt.
            _ = try? await CNContactStore().requestAccess(for: .contacts)
        }
    )

    /// Reads an EventKit status: full access is granted, never asked is unknown (so the app can show
    /// macOS's prompt), and anything else (refused, restricted, add-only) is denied.
    /// - Parameter status: The status EventKit reports.
    /// - Returns: The matching state.
    static func eventKitState(_ status: EKAuthorizationStatus) -> PermissionState {
        // One case per answer.
        switch status {
        // Reading needs full access.
        case .fullAccess: .granted
        // Never asked: the prompt can still be shown.
        case .notDetermined: .unknown
        // Refused, restricted or add-only: only System Settings can change it.
        default: .denied
        }
    }

    /// Reads a Contacts status: authorized is granted, never asked is unknown, anything else is denied.
    /// - Parameter status: The status Contacts reports.
    /// - Returns: The matching state.
    static func contactsState(_ status: CNAuthorizationStatus) -> PermissionState {
        // One case per answer.
        switch status {
        // Searching needs access.
        case .authorized: .granted
        // Never asked: the prompt can still be shown.
        case .notDetermined: .unknown
        // Refused or restricted: only System Settings can change it.
        default: .denied
        }
    }
}
