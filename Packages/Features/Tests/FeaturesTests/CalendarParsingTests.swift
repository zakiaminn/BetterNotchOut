// Foundation provides dates and time zones.
import Foundation
// NotchKit provides the fixture fetcher.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Calendar

/// Calendar files, CalDAV answers, meeting links and typed dates (CAL-01, CAL-02, CAL-03).
@Suite("Calendar parsing")
struct CalendarParsingTests {
    /// A Gregorian calendar in a zone, for building expected dates.
    /// - Parameter zone: The zone's identifier.
    func calendar(_ zone: String) -> Calendar {
        // Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        // In the zone (UTC if unknown, which never happens for these names).
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        // Done.
        return calendar
    }

    /// A date from parts in a zone.
    /// - Parameters:
    ///   - zone: The zone's identifier.
    ///   - year: Year.
    ///   - month: Month.
    ///   - day: Day.
    ///   - hour: Hour.
    ///   - minute: Minute.
    func date(_ zone: String, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        // Build it; the parts are always valid here.
        calendar(zone).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
            ?? Date.distantPast
    }

    /// A feed in the style Google Calendar exports: a weekly meeting with a deleted and a moved
    /// occurrence, folded lines, escaped text, an alarm, an all-day event and a cancelled one.
    static let googleFeed = """
        BEGIN:VCALENDAR\r
        PRODID:-//Google Inc//Google Calendar 70.9054//EN\r
        VERSION:2.0\r
        X-WR-CALNAME:Work\r
        X-APPLE-CALENDAR-COLOR:#1BADF8FF\r
        BEGIN:VTIMEZONE\r
        TZID:America/New_York\r
        END:VTIMEZONE\r
        BEGIN:VEVENT\r
        DTSTART;TZID=America/New_York:20261102T090000\r
        DTEND;TZID=America/New_York:20261102T093000\r
        RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=6\r
        EXDATE;TZID=America/New_York:20261116T090000\r
        UID:standup@example.com\r
        SUMMARY:Standup\\, team A\r
        DESCRIPTION:Join here: https://meet.google.com/abc-defg-hij\\nAgenda follows\r
          in the doc.\r
        BEGIN:VALARM\r
        ACTION:DISPLAY\r
        SUMMARY:Alarm text that must not replace the title\r
        TRIGGER:-PT10M\r
        END:VALARM\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        DTSTART;TZID=America/New_York:20261124T140000\r
        DTEND;TZID=America/New_York:20261124T143000\r
        RECURRENCE-ID;TZID=America/New_York:20261123T090000\r
        UID:standup@example.com\r
        SUMMARY:Standup (moved)\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        DTSTART;VALUE=DATE:20261126\r
        DTEND;VALUE=DATE:20261127\r
        UID:holiday@example.com\r
        SUMMARY:Thanksgiving\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        DTSTART:20261125T150000Z\r
        DURATION:PT45M\r
        UID:cancelled@example.com\r
        STATUS:CANCELLED\r
        SUMMARY:Cancelled call\r
        END:VEVENT\r
        END:VCALENDAR\r

        """

    /// A feed in the style Outlook publishes: Windows time zone names and a monthly rule.
    static let outlookFeed = """
        BEGIN:VCALENDAR
        METHOD:PUBLISH
        PRODID:Microsoft Exchange Server 2010
        VERSION:2.0
        X-WR-CALNAME:Calendar
        BEGIN:VEVENT
        UID:040000008200E00074C5B7101A82E008
        SUMMARY:Monthly review
        DTSTART;TZID=W. Europe Standard Time:20261208T160000
        DTEND;TZID=W. Europe Standard Time:20261208T170000
        RRULE:FREQ=MONTHLY;BYDAY=2TU;UNTIL=20270301T000000Z
        LOCATION:Microsoft Teams Meeting
        DESCRIPTION:Join: https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0?context=x
        END:VEVENT
        END:VCALENDAR
        """

    /// The Google-style feed: name, color, title unescaping, alarm text ignored, folded notes.
    @Test func readsGoogleFeed() {
        // Parse in New York so dates are predictable.
        let parsed = ICSParser.parse(Self.googleFeed, defaultTimeZone: TimeZone(identifier: "America/New_York") ?? .gmt)
        // The calendar's name.
        #expect(parsed.name == "Work")
        // Its color without alpha.
        #expect(parsed.colorHex == "#1BADF8")
        // Four VEVENTs (master, change, holiday, cancelled).
        #expect(parsed.events.count == 4)
        // The master event.
        let standup = parsed.events[0]
        // The escaped comma is undone and the alarm didn't overwrite the title.
        #expect(standup.summary == "Standup, team A")
        // The folded description is joined and \n is a newline.
        #expect(standup.notes == "Join here: https://meet.google.com/abc-defg-hij\nAgenda follows in the doc.")
        // The repeat rule.
        #expect(standup.rule?.frequency == .weekly && standup.rule?.count == 6)
        // Thirty minutes long.
        #expect(standup.duration == 1_800)
    }

    /// Weekly occurrences: six in all, one deleted, one moved to another day and time.
    @Test func expandsWeeklyWithExceptions() {
        // New York.
        let zone = TimeZone(identifier: "America/New_York") ?? .gmt
        // Parse.
        let parsed = ICSParser.parse(Self.googleFeed, defaultTimeZone: zone)
        // November and December.
        let window = DateInterval(
            start: date("America/New_York", 2026, 11, 1), end: date("America/New_York", 2027, 1, 1))
        // Expand.
        let occurrences = parsed.occurrences(overlapping: window, defaultTimeZone: zone)
        // The standups only.
        let standups = occurrences.filter { $0.event.uid == "standup@example.com" }
        // Six by COUNT, minus the deleted 16th = five, the 23rd replaced by the moved one.
        #expect(
            standups.map(\.start) == [
                // 2 Nov at 9:00, the day after US daylight saving ended.
                date("America/New_York", 2026, 11, 2, 9),
                // 9 Nov.
                date("America/New_York", 2026, 11, 9, 9),
                // The moved 23rd: Tuesday the 24th at 14:00.
                date("America/New_York", 2026, 11, 24, 14),
                // 30 Nov.
                date("America/New_York", 2026, 11, 30, 9),
                // 7 Dec, the sixth by count.
                date("America/New_York", 2026, 12, 7, 9),
            ])
        // The moved one carries its own title.
        #expect(standups[2].event.summary == "Standup (moved)")
        // The cancelled call is gone.
        #expect(!occurrences.contains { $0.event.summary == "Cancelled call" })
        // The all-day holiday is there, starting at local midnight and lasting a day.
        let holiday = occurrences.first { $0.event.summary == "Thanksgiving" }
        // Present.
        #expect(holiday?.event.isAllDay == true)
        // Midnight on the 26th.
        #expect(holiday?.start == date("America/New_York", 2026, 11, 26))
        // Until midnight on the 27th.
        #expect(holiday?.end == date("America/New_York", 2026, 11, 27))
    }

    /// Daylight saving keeps the wall-clock time: a daily 9:00 meeting stays at 9:00 across the
    /// November change.
    @Test func keepsWallClockAcrossDaylightSaving() {
        // A daily event from 30 Oct for five days.
        let text = """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:daily
            DTSTART;TZID=America/New_York:20261030T090000
            DTEND;TZID=America/New_York:20261030T091500
            RRULE:FREQ=DAILY;COUNT=5
            SUMMARY:Daily
            END:VEVENT
            END:VCALENDAR
            """
        // Parse.
        let parsed = ICSParser.parse(text)
        // A wide window.
        let window = DateInterval(start: date("UTC", 2026, 10, 1), end: date("UTC", 2026, 12, 1))
        // Expand.
        let starts = parsed.occurrences(overlapping: window).map(\.start)
        // Every one at 9:00 New York time.
        let hours = starts.map { calendar("America/New_York").component(.hour, from: $0) }
        // Five, all at nine.
        #expect(hours == [9, 9, 9, 9, 9])
    }

    /// The Outlook-style feed: Windows zone names map to real zones and "second Tuesday" monthly
    /// rules stop at UNTIL.
    @Test func readsOutlookFeed() {
        // Parse.
        let parsed = ICSParser.parse(Self.outlookFeed)
        // One event.
        #expect(parsed.events.count == 1)
        // Its zone is Berlin's.
        #expect(parsed.events[0].timeZone?.identifier == "Europe/Berlin")
        // A wide window.
        let window = DateInterval(start: date("UTC", 2026, 12, 1), end: date("UTC", 2027, 6, 1))
        // Expand.
        let starts = parsed.occurrences(overlapping: window).map(\.start)
        // Second Tuesdays at 16:00 Berlin: 8 Dec, 12 Jan, 9 Feb; March's (9th) is after UNTIL (1 Mar).
        #expect(
            starts == [
                // December.
                date("Europe/Berlin", 2026, 12, 8, 16),
                // January.
                date("Europe/Berlin", 2027, 1, 12, 16),
                // February.
                date("Europe/Berlin", 2027, 2, 9, 16),
            ])
    }

    /// Monthly by day number skips short months; last-day and yearly rules work.
    @Test func monthlyAndYearlyRules() {
        // The 31st every month, the last day every month, and a yearly birthday.
        let text = """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:thirty-first
            DTSTART:20270131T120000Z
            RRULE:FREQ=MONTHLY;COUNT=3
            SUMMARY:31st
            END:VEVENT
            BEGIN:VEVENT
            UID:last-day
            DTSTART:20270131T120000Z
            RRULE:FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=3
            SUMMARY:Last day
            END:VEVENT
            BEGIN:VEVENT
            UID:birthday
            DTSTART;VALUE=DATE:20250304
            RRULE:FREQ=YEARLY
            SUMMARY:Birthday
            END:VEVENT
            END:VCALENDAR
            """
        // Parse in UTC.
        let parsed = ICSParser.parse(text, defaultTimeZone: .gmt)
        // Most of 2027.
        let window = DateInterval(start: date("UTC", 2027, 1, 1), end: date("UTC", 2027, 12, 31))
        // Expand.
        let occurrences = parsed.occurrences(overlapping: window, defaultTimeZone: .gmt)
        // The 31st: January, March and May (February and April have none).
        #expect(
            occurrences.filter { $0.event.uid == "thirty-first" }.map(\.start) == [
                // January.
                date("UTC", 2027, 1, 31, 12),
                // March.
                date("UTC", 2027, 3, 31, 12),
                // May.
                date("UTC", 2027, 5, 31, 12),
            ])
        // The last day: 31 Jan, 28 Feb, 31 Mar.
        #expect(
            occurrences.filter { $0.event.uid == "last-day" }.map(\.start) == [
                // January.
                date("UTC", 2027, 1, 31, 12),
                // February.
                date("UTC", 2027, 2, 28, 12),
                // March.
                date("UTC", 2027, 3, 31, 12),
            ])
        // The birthday once in 2027.
        #expect(occurrences.filter { $0.event.uid == "birthday" }.map(\.start) == [date("UTC", 2027, 3, 4)])
    }

    /// Durations, escapes and odd time zone names.
    @Test func smallParsers() {
        // An hour and a half.
        #expect(ICSParser.duration("PT1H30M") == 5_400)
        // A day.
        #expect(ICSParser.duration("P1D") == 86_400)
        // A negative quarter hour (alarm style).
        #expect(ICSParser.duration("-PT15M") == -900)
        // Garbage.
        #expect(ICSParser.duration("1H") == nil)
        // Backslashes and semicolons.
        #expect(ICSParser.unescape(#"a\;b\\c\Nd"#) == "a;b\\c\nd")
        // A Mozilla-style prefixed zone.
        #expect(ICSParser.timeZone(named: "/mozilla.org/20050126_1/Europe/Paris")?.identifier == "Europe/Paris")
        // Quoted parameters may hold colons.
        let property = ICSParser.property(from: #"ATTENDEE;CN="Doe: Jane":mailto:jane@example.com"#)
        // The name.
        #expect(property?.name == "ATTENDEE")
        // The quoted parameter.
        #expect(property?.parameters["CN"] == "Doe: Jane")
        // The value keeps its own colon.
        #expect(property?.value == "mailto:jane@example.com")
    }

    /// Join links are found in the URL, location or notes, and only for meeting services.
    @Test func findsMeetingLinks() {
        // A detector.
        let detector = MeetingLinkDetector()
        // Zoom in the notes.
        let zoom = detector.link(url: nil, location: "Room 4", notes: "Dial in: https://us02web.zoom.us/j/123456?pwd=x")
        // Found.
        #expect(zoom?.service == .zoom)
        // The URL field wins over the notes.
        let meet = detector.link(
            url: URL(string: "https://meet.google.com/abc-defg-hij"), location: nil,
            notes: "https://zoom.us/j/999")
        // Meet.
        #expect(meet?.service == .meet)
        // Teams from Outlook's notes.
        let teams = detector.link(url: nil, location: nil, notes: Self.outlookFeed)
        // Teams.
        #expect(teams?.service == .teams)
        // Webex personal rooms.
        #expect(
            MeetingLinkDetector.classify(URL(string: "https://acme.webex.com/meet/jane") ?? URL(fileURLWithPath: "/"))?
                .service == .webex)
        // An ordinary page isn't a meeting.
        #expect(detector.link(url: URL(string: "https://example.com/agenda"), location: nil, notes: nil) == nil)
        // Zoom's home page isn't a meeting.
        #expect(
            MeetingLinkDetector.classify(URL(string: "https://zoom.us/pricing") ?? URL(fileURLWithPath: "/")) == nil)
    }

    /// Typed events: title, time, length, and all-day when no time is given.
    @Test func parsesTypedEvents() throws {
        // A fixed "now": Thursday 10 Dec 2026, 10:00 local.
        let now = date(TimeZone.current.identifier, 2026, 12, 10, 10)
        // Tomorrow at 1pm for 90 minutes.
        let lunch = try #require(NaturalLanguageEvent.parse("Lunch with Sam tomorrow at 1pm for 90 min", now: now))
        // The title keeps only the words.
        #expect(lunch.title == "Lunch with Sam")
        // A timed event.
        #expect(!lunch.isAllDay)
        // At 13:00.
        #expect(Calendar.current.component(.hour, from: lunch.start) == 13)
        // Ninety minutes long.
        #expect(lunch.end.timeIntervalSince(lunch.start) == 5_400)
        // A day with no time is all-day.
        let dentist = try #require(NaturalLanguageEvent.parse("Dentist on December 18", now: now))
        // All day.
        #expect(dentist.isAllDay)
        // Titled.
        #expect(dentist.title == "Dentist")
        // One day long.
        #expect(dentist.end.timeIntervalSince(dentist.start) >= 82_800)
        // "for an hour" is understood.
        let call = try #require(NaturalLanguageEvent.parse("Call Ana December 14 at 9:30 for an hour", now: now))
        // One hour.
        #expect(call.end.timeIntervalSince(call.start) == 3_600)
        // At 9:30.
        #expect(Calendar.current.component(.minute, from: call.start) == 30)
        // No date at all.
        #expect(NaturalLanguageEvent.parse("Buy milk", now: now) == nil)
    }

    /// CalDAV discovery from principal to calendars, then a time-range report, all answered by
    /// recorded server answers; the password travels only in the Basic header.
    @Test func caldavDiscoveryAndReport() async throws {
        // The server's answers by method and path.
        let fetcher = FixtureFetcher { request in
            // Only authenticated requests get answers.
            guard request.value(forHTTPHeaderField: "Authorization") == "Basic amFuZTpzZWNyZXQ=" else {
                // Unauthorized.
                return .text("", status: 401)
            }
            // Route by method and path.
            switch (request.httpMethod ?? "", request.url?.path(percentEncoded: true) ?? "") {
            // The principal.
            case ("PROPFIND", "/dav/"): return .text(Self.principalAnswer, status: 207)
            // The calendar home.
            case ("PROPFIND", "/dav/principals/jane/"): return .text(Self.homeAnswer, status: 207)
            // The calendars.
            case ("PROPFIND", "/dav/calendars/jane/"): return .text(Self.listingAnswer, status: 207)
            // The events.
            case ("REPORT", "/dav/calendars/jane/work/"): return .text(Self.reportAnswer, status: 207)
            // Anything else.
            default: return nil
            }
        }
        // A client with the fixture password.
        let client = CalDAVClient(
            serverURL: URL(string: "https://dav.example.com/dav/") ?? URL(fileURLWithPath: "/"), username: "jane",
            password: "secret", http: fetcher)
        // Discover.
        let calendars = try await client.calendars()
        // The task list and the home itself are skipped.
        #expect(calendars.map(\.title) == ["Work"])
        // Its color.
        #expect(calendars.first?.colorHex == "#FF2968")
        // Its absolute URL.
        #expect(calendars.first?.url.absoluteString == "https://dav.example.com/dav/calendars/jane/work/")
        // The events in December.
        let files = try await client.events(
            in: try #require(calendars.first),
            interval: DateInterval(start: date("UTC", 2026, 12, 1), end: date("UTC", 2027, 1, 1)))
        // One event resource.
        #expect(files.count == 1)
        // Its title.
        #expect(files.first?.events.first?.summary == "Design review")
        // A wrong password fails cleanly.
        let wrong = CalDAVClient(
            serverURL: URL(string: "https://dav.example.com/dav/") ?? URL(fileURLWithPath: "/"), username: "jane",
            password: "nope", http: fetcher)
        // 401.
        await #expect(throws: HTTPError.status(401)) { try await wrong.calendars() }
    }

    /// A recorded current-user-principal answer.
    static let principalAnswer = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response>
            <d:href>/dav/</d:href>
            <d:propstat>
              <d:prop><d:current-user-principal><d:href>/dav/principals/jane/</d:href></d:current-user-principal></d:prop>
              <d:status>HTTP/1.1 200 OK</d:status>
            </d:propstat>
          </d:response>
        </d:multistatus>
        """

    /// A recorded calendar-home-set answer, with other namespace prefixes as some servers use.
    static let homeAnswer = """
        <?xml version="1.0" encoding="utf-8"?>
        <multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
          <response>
            <href>/dav/principals/jane/</href>
            <propstat>
              <prop><C:calendar-home-set><href>/dav/calendars/jane/</href></C:calendar-home-set></prop>
              <status>HTTP/1.1 200 OK</status>
            </propstat>
          </response>
        </multistatus>
        """

    /// A recorded calendar listing: the home, an event calendar and a task list.
    static let listingAnswer = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav" xmlns:ic="http://apple.com/ns/ical/">
          <d:response>
            <d:href>/dav/calendars/jane/</d:href>
            <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
            <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          </d:response>
          <d:response>
            <d:href>/dav/calendars/jane/work/</d:href>
            <d:propstat><d:prop>
              <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
              <d:displayname>Work</d:displayname>
              <ic:calendar-color>#FF2968FF</ic:calendar-color>
              <cal:supported-calendar-component-set><cal:comp name="VEVENT"/></cal:supported-calendar-component-set>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          </d:response>
          <d:response>
            <d:href>/dav/calendars/jane/tasks/</d:href>
            <d:propstat><d:prop>
              <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
              <d:displayname>Tasks</d:displayname>
              <cal:supported-calendar-component-set><cal:comp name="VTODO"/></cal:supported-calendar-component-set>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          </d:response>
        </d:multistatus>
        """

    /// A recorded calendar-query answer with the event wrapped in CDATA.
    static let reportAnswer = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav">
          <d:response>
            <d:href>/dav/calendars/jane/work/review.ics</d:href>
            <d:propstat><d:prop>
              <d:getetag>"1"</d:getetag>
              <cal:calendar-data><![CDATA[BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:review
        DTSTART:20261215T150000Z
        DTEND:20261215T160000Z
        SUMMARY:Design review
        END:VEVENT
        END:VCALENDAR
        ]]></cal:calendar-data>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          </d:response>
        </d:multistatus>
        """
}
