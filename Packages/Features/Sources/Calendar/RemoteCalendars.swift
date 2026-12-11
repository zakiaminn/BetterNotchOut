// Foundation provides URLRequest and JSON coding.
import Foundation
// NotchKit provides web requests and the secret store.
import NotchKit

/// A read-only .ics subscription (CAL-03). Only its name is kept in settings: the link itself can
/// hold a private key (Google's "secret address"), so it lives in the Keychain.
struct ICSSubscription: Codable, Hashable, Sendable, Identifiable {
    /// Stable key; also names its Keychain entry.
    var id: String
    /// The name shown in the agenda and Settings.
    var title: String

    /// The Keychain account holding the link.
    var secretAccount: String {
        // One entry per subscription.
        "calendar.ics.\(id)"
    }
}

/// A CalDAV account (CAL-03). The password lives in the Keychain.
struct CalDAVAccount: Codable, Hashable, Sendable, Identifiable {
    /// Stable key; also names its Keychain entry.
    var id: String
    /// The name shown in Settings.
    var title: String
    /// The server URL the user entered.
    var server: String
    /// The username.
    var username: String

    /// The Keychain account holding the password.
    var secretAccount: String {
        // One entry per account.
        "calendar.caldav.\(id)"
    }
}

/// Encodes and decodes a list of codable values as JSON text for one setting.
enum JSONSetting {
    /// Reads a list; damaged text reads as empty.
    /// - Parameters:
    ///   - type: The element type.
    ///   - text: The saved JSON.
    static func decode<Value: Decodable>(_ type: [Value].Type, from text: String) -> [Value] {
        // Nothing saved.
        guard !text.isEmpty else { return [] }
        // Decode, or empty.
        return (try? JSONDecoder().decode(type, from: Data(text.utf8))) ?? []
    }

    /// Writes a list as JSON text.
    /// - Parameter values: The values.
    static func encode<Value: Encodable>(_ values: [Value]) -> String {
        // Stable output.
        let encoder = JSONEncoder()
        // Sorted keys.
        encoder.outputFormatting = [.sortedKeys]
        // Encode, or empty.
        guard let data = try? encoder.encode(values) else { return "" }
        // UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }
}

/// What a fetch of the remote calendars produced.
struct RemoteCalendarResult: Sendable {
    /// Event occurrences in the window.
    var events: [CalendarEvent] = []
    /// The calendars they came from.
    var calendars: [CalendarInfo] = []
    /// A short error per source that failed, by subscription or account ID.
    var errors: [String: String] = [:]
}

/// Fetches .ics subscriptions and CalDAV accounts (CAL-03). Network happens only here, only for
/// sources the user added, while the Calendar feature is on; nothing else leaves the Mac.
struct RemoteCalendars: Sendable {
    /// Sends the requests.
    let http: any HTTPFetching
    /// Holds the links and passwords.
    let secrets: any SecretStore

    /// The https URL for a subscription link ("webcal://" is plain https for our purposes).
    /// - Parameter link: The link as the user pasted it.
    static func fetchURL(_ link: String) -> URL? {
        // Surrounding spaces from copy and paste.
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        // webcal and webcals are https.
        let normalized = trimmed.replacingOccurrences(
            of: #"^webcals?://"#, with: "https://", options: [.regularExpression, .caseInsensitive])
        // Only web links.
        guard let url = URL(string: normalized), let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http"
        else { return nil }
        // Done.
        return url
    }

    /// Fetches every source in parallel; a failing source doesn't stop the others.
    /// - Parameters:
    ///   - subscriptions: The .ics links.
    ///   - accounts: The CalDAV accounts.
    ///   - interval: The window to fill.
    func fetch(
        subscriptions: [ICSSubscription], accounts: [CalDAVAccount], interval: DateInterval
    ) async -> RemoteCalendarResult {
        // One child task per source.
        await withTaskGroup(of: RemoteCalendarResult.self) { group in
            // Each subscription.
            for subscription in subscriptions {
                // Fetch it.
                group.addTask { await fetch(subscription, interval: interval) }
            }
            // Each account.
            for account in accounts {
                // Fetch it.
                group.addTask { await fetch(account, interval: interval) }
            }
            // Merge the results.
            var merged = RemoteCalendarResult()
            // As they arrive.
            for await result in group {
                // Events.
                merged.events += result.events
                // Calendars.
                merged.calendars += result.calendars
                // Errors.
                merged.errors.merge(result.errors) { first, _ in first }
            }
            // Done.
            return merged
        }
    }

    /// Fetches one .ics subscription.
    /// - Parameters:
    ///   - subscription: The subscription.
    ///   - interval: The window.
    func fetch(_ subscription: ICSSubscription, interval: DateInterval) async -> RemoteCalendarResult {
        // The link, from the Keychain.
        guard let link = secrets.secret(for: subscription.secretAccount), let url = Self.fetchURL(link) else {
            // Missing or bad link.
            return RemoteCalendarResult(
                errors: [
                    subscription.id: String(localized: "The link is missing or isn't a web link.", bundle: .module)
                ])
        }
        // Download and parse.
        do {
            // The file.
            let data = try await http.successfulData(for: URLRequest(url: url))
            // Calendar files start with this line; anything else is probably a login page.
            guard String(decoding: data.prefix(64), as: UTF8.self).uppercased().contains("BEGIN:VCALENDAR") else {
                // Not a calendar.
                throw HTTPError.unreadable(String(localized: "not a calendar file", bundle: .module))
            }
            // Parse it.
            let file = ICSParser.parse(String(decoding: data, as: UTF8.self))
            // The calendar's key.
            let calendarID = "ics:\(subscription.id)"
            // Its entry.
            let info = CalendarInfo(
                id: calendarID, title: subscription.title.isEmpty ? (file.name ?? "") : subscription.title,
                accountTitle: url.host ?? "", colorHex: file.colorHex, source: .ics, allowsNewEvents: false)
            // Its occurrences.
            let events = Self.events(from: [file], calendar: info, interval: interval)
            // Done.
            return RemoteCalendarResult(events: events, calendars: [info])
        } catch {
            // Report it against the subscription.
            return RemoteCalendarResult(errors: [subscription.id: error.localizedDescription])
        }
    }

    /// Fetches one CalDAV account's calendars and events.
    /// - Parameters:
    ///   - account: The account.
    ///   - interval: The window.
    func fetch(_ account: CalDAVAccount, interval: DateInterval) async -> RemoteCalendarResult {
        // The server and password.
        guard let server = Self.fetchURL(account.server), let password = secrets.secret(for: account.secretAccount)
        else {
            // Missing details.
            return RemoteCalendarResult(
                errors: [account.id: String(localized: "The server or password is missing.", bundle: .module)])
        }
        // The client.
        let client = CalDAVClient(serverURL: server, username: account.username, password: password, http: http)
        // Discover and fetch.
        do {
            // The account's calendars.
            let calendars = try await client.calendars()
            // The result so far.
            var result = RemoteCalendarResult()
            // Each calendar's events.
            for calendar in calendars {
                // Its entry.
                let info = CalendarInfo(
                    id: "caldav:\(account.id):\(calendar.url.path)", title: calendar.title, accountTitle: account.title,
                    colorHex: calendar.colorHex, source: .caldav, allowsNewEvents: false)
                // Its files.
                let files = try await client.events(in: calendar, interval: interval)
                // Its occurrences.
                result.events += Self.events(from: files, calendar: info, interval: interval)
                // The calendar.
                result.calendars.append(info)
            }
            // Done.
            return result
        } catch {
            // Report it against the account.
            return RemoteCalendarResult(errors: [account.id: error.localizedDescription])
        }
    }

    /// Turns parsed calendar files into events for one calendar.
    /// - Parameters:
    ///   - files: Parsed files.
    ///   - calendar: The calendar they belong to.
    ///   - interval: The window.
    static func events(from files: [ICSCalendar], calendar: CalendarInfo, interval: DateInterval) -> [CalendarEvent] {
        // Finds Join links.
        let detector = MeetingLinkDetector()
        // Every occurrence of every file.
        return files.flatMap { $0.occurrences(overlapping: interval) }.map { occurrence in
            // The event it comes from.
            let event = occurrence.event
            // Ours.
            return CalendarEvent(
                id: "\(calendar.id):\(event.uid):\(occurrence.start.timeIntervalSince1970)", title: event.summary,
                start: occurrence.start, end: occurrence.end, isAllDay: event.isAllDay, location: event.location,
                notes: event.notes, url: event.url, calendarID: calendar.id, calendarTitle: calendar.title,
                colorHex: calendar.colorHex, source: calendar.source, systemIdentifier: nil, isEditable: false,
                isDeclined: false,
                meetingLink: detector.link(url: event.url, location: event.location, notes: event.notes))
        }
    }
}
