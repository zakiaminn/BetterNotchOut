// Foundation provides NSDataDetector and URL.
import Foundation

/// Finds the link to join an online meeting in an event's URL, location or notes (CAL-01's
/// one-click Join).
///
/// Only links to known meeting services count, so an ordinary web page in the notes doesn't get a
/// Join button. Not Sendable (the detector isn't): make one per refresh and use it on one thread.
struct MeetingLinkDetector {
    /// Finds links in free text.
    private let detector: NSDataDetector?

    /// Creates a detector.
    init() {
        // Link detection only; failing to build one just means no Join buttons from notes.
        detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    }

    /// The first meeting link in the event's URL, then its location, then its notes.
    /// - Parameters:
    ///   - url: The event's own link.
    ///   - location: The event's location text.
    ///   - notes: The event's notes.
    func link(url: URL?, location: String?, notes: String?) -> MeetingLink? {
        // The event's own link wins when it's a meeting link.
        if let url, let link = Self.classify(url) { return link }
        // Then any meeting link in the location, then in the notes.
        for text in [location, notes].compactMap({ $0 }) {
            // The first meeting link in this text.
            if let link = links(in: text).first { return link }
        }
        // None found.
        return nil
    }

    /// Every meeting link in a text, in order.
    /// - Parameter text: Free text.
    func links(in text: String) -> [MeetingLink] {
        // Without a detector there's nothing to find.
        guard let detector else { return [] }
        // The whole text.
        let range = NSRange(text.startIndex..., in: text)
        // Every link the detector finds, kept when it's a meeting service's.
        return detector.matches(in: text, options: [], range: range).compactMap { match in
            // The match's URL.
            guard let url = match.url else { return nil }
            // Keep meeting links only.
            return Self.classify(url)
        }
    }

    /// The meeting service a URL belongs to, if any.
    /// - Parameter url: Any URL.
    static func classify(_ url: URL) -> MeetingLink? {
        // App links that name their service in the scheme.
        switch url.scheme?.lowercased() {
        // Zoom's app link.
        case "zoommtg", "zoomus": return MeetingLink(service: .zoom, url: url)
        // Teams' app link.
        case "msteams": return MeetingLink(service: .teams, url: url)
        // Web links are checked below.
        case "http", "https": break
        // Anything else isn't a meeting link.
        default: return nil
        }
        // The lowercased host; links without one aren't meetings.
        guard let host = url.host?.lowercased() else { return nil }
        // The lowercased path.
        let path = url.path.lowercased()
        // The service whose pattern matches.
        guard let service = service(host: host, path: path) else { return nil }
        // Found one.
        return MeetingLink(service: service, url: url)
    }

    /// Whether a host is a domain or one of its subdomains.
    /// - Parameters:
    ///   - host: The lowercased host.
    ///   - domain: The domain.
    private static func host(_ host: String, isIn domain: String) -> Bool {
        // The domain itself, or anything ending in ".domain".
        host == domain || host.hasSuffix("." + domain)
    }

    /// Matches a host and path against the known meeting services.
    /// - Parameters:
    ///   - host: The lowercased host.
    ///   - path: The lowercased path.
    private static func service(host: String, path: String) -> MeetingService? {
        // Zoom meeting, personal room and webinar links.
        if Self.host(host, isIn: "zoom.us") || Self.host(host, isIn: "zoomgov.com") {
            // Join paths only, not Zoom's marketing pages.
            return ["/j/", "/my/", "/w/", "/s/", "/wc/"].contains(where: path.hasPrefix) ? .zoom : nil
        }
        // Google Meet rooms have a code after the slash.
        if host == "meet.google.com" { return path.count > 1 ? .meet : nil }
        // Teams for work and school.
        if host == "teams.microsoft.com" || host == "teams.cloud.microsoft" {
            // Meeting join links.
            return path.contains("meetup-join") || path.hasPrefix("/meet/") || path.hasPrefix("/l/meet") ? .teams : nil
        }
        // Teams for home.
        if host == "teams.live.com" { return path.hasPrefix("/meet/") ? .teams : nil }
        // Webex meeting and personal room links.
        if Self.host(host, isIn: "webex.com") {
            // Join paths only.
            return ["/meet/", "/join/", "j.php", "/wbxmjs/", "/webappng/"].contains(where: path.contains) ? .webex : nil
        }
        // GoTo Meeting's old and new hosts.
        if ["global.gotomeeting.com", "meet.goto.com", "app.goto.com"].contains(host) { return .goTo }
        // Amazon Chime.
        if Self.host(host, isIn: "chime.aws") { return .chime }
        // Whereby rooms.
        if Self.host(host, isIn: "whereby.com") { return path.count > 1 ? .whereby : nil }
        // FaceTime links.
        if host == "facetime.apple.com" { return path.hasPrefix("/join") ? .faceTime : nil }
        // Slack huddles.
        if Self.host(host, isIn: "slack.com") { return path.contains("/huddle") ? .slack : nil }
        // Jitsi's public server.
        if host == "meet.jit.si" { return path.count > 1 ? .jitsi : nil }
        // Skype meetings.
        if host == "join.skype.com" { return .skype }
        // BlueJeans.
        if Self.host(host, isIn: "bluejeans.com") { return path.count > 1 ? .blueJeans : nil }
        // RingCentral video.
        if host == "v.ringcentral.com" || host == "meetings.ringcentral.com" { return .ringCentral }
        // Around.
        if Self.host(host, isIn: "around.co") { return path.count > 1 ? .around : nil }
        // Not a meeting link.
        return nil
    }
}
