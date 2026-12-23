// Foundation provides text tools.
import Foundation
// NotchKit provides the list of call apps.
import NotchKit

/// Finds out which meeting service a browser window shows, from its title.
enum MeetingService: String, CaseIterable {
    /// Google Meet.
    case meet = "Google Meet"
    /// Microsoft Teams.
    case teams = "Microsoft Teams"
    /// Zoom.
    case zoom = "Zoom"
    /// Webex.
    case webex = "Webex"
    /// Slack.
    case slack = "Slack"
    /// Discord.
    case discord = "Discord"
    /// WhatsApp.
    case whatsApp = "WhatsApp"
    /// Whereby.
    case whereby = "Whereby"
    /// Jitsi.
    case jitsi = "Jitsi Meet"

    /// The service a window title names, or nil.
    /// - Parameter title: The window's title, which is its front tab's.
    init?(windowTitle title: String) {
        // Without capitals.
        let title = title.lowercased()
        // Meet's own titles start with it: "Meet - abc-defg-hij", "Meet: Team sync".
        if ["meet - ", "meet – ", "meet: ", "google meet"].contains(where: title.hasPrefix) {
            // Google's.
            self = .meet
            // Found.
            return
        }
        // The others name themselves somewhere.
        let found = Self.allCases.first { $0 != .meet && title.contains($0.rawValue.lowercased()) }
        // None.
        guard let found else { return nil }
        // Found.
        self = found
    }
}

/// Decides which recording app is in a meeting.
enum MeetingRules {
    /// Whether an app counts at all.
    /// - Parameters:
    ///   - bundleID: The app.
    ///   - apps: The apps the user wants.
    ///   - browsers: Whether meetings in a browser count.
    static func counts(_ bundleID: String, apps: [String], browsers: Bool) -> Bool {
        // A browser, or one from the list.
        CallApps.browsers.contains(bundleID) ? browsers : apps.contains(bundleID)
    }

    /// Whether recording alone isn't enough to be a meeting: a browser page can take dictation and a
    /// chat app a voice message, but only a call plays sound at the same time.
    /// - Parameter bundleID: The app.
    static func needsSound(_ bundleID: String) -> Bool {
        // Meeting apps record only in meetings.
        !CallApps.meetings.contains(bundleID)
    }
}
