// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The features whose pages are looked at.
@testable import Calls
// The umbrella, which knows every feature.
@testable import Features
// Meetings, whose level needs the microphone.
@testable import MeetingCalls
// Messages, whose names come from Contacts.
@testable import MessageReply
// The registry, the permissions and the pages.
@testable import NotchKit

/// A feature's page shows every permission it's meant to show, from the first launch on. Pages are built once,
/// before any feature runs, so a row that's missing then never comes.
@MainActor
@Suite("Permission rows", .serialized)
struct PermissionRowsTests {
    /// The permissions on a feature's page, right after the app's start and before any feature runs.
    /// - Parameters:
    ///   - type: The feature; the app has no other one, so that none is helped by another.
    ///   - isOn: Whether it's switched on.
    ///   - known: What the app knows about for some other reason.
    private func rows(
        of type: any Feature.Type, isOn: Bool, known: [PermissionDescriptor] = []
    ) -> [String] {
        // The app with this feature.
        let launch = MadeUpLaunch([type], isOn: isOn)
        // Known already.
        for descriptor in known { launch.permissions.register(descriptor) }
        // As far as the app is when it builds the pages.
        launch.begin()
        // Its page, if it has one.
        let page = launch.pages.first
        // The rows for permissions, in order.
        return page?.rows.map(\.id).filter { $0.hasPrefix("permission.") } ?? []
    }

    /// The page of Calls has a row for Contacts, where names and pictures come from.
    @Test(arguments: [false, true]) func callsAskForContacts(isOn: Bool) {
        // Both, and Contacts last.
        #expect(rows(of: CallsFeature.self, isOn: isOn) == ["permission.accessibility", "permission.contacts"])
    }

    /// So does the page of Message Replies.
    @Test(arguments: [false, true]) func messageRepliesAskForContacts(isOn: Bool) {
        // All three, and Contacts last.
        #expect(
            rows(of: MessageReplyFeature.self, isOn: isOn)
                == ["permission.fullDiskAccess", "permission.accessibility", "permission.contacts"])
    }

    /// The page of Meeting Calls has a row for the microphone, which its level needs.
    @Test(arguments: [false, true]) func meetingCallsAskForTheMicrophone(isOn: Bool) {
        // Both.
        #expect(
            rows(of: MeetingCallsFeature.self, isOn: isOn) == ["permission.accessibility", "permission.microphone"])
    }

    /// No page leaves out a row because the app doesn't know the permission yet: each one looks the same when
    /// everything is known.
    @Test func noPageLeavesOutARow() {
        // Whatever the app can ask macOS for, apart from what it always knows.
        let all: [PermissionDescriptor] = [
            .calendars, .camera, .contacts, .location, .microphone, .reminders, .screenRecording, .speechRecognition,
        ]
        // Every feature.
        for type in BuiltInFeatures.all() {
            // Off and on.
            for isOn in [false, true] {
                // What its page should show.
                let wanted = rows(of: type, isOn: isOn, known: all)
                // What it shows.
                #expect(rows(of: type, isOn: isOn) == wanted, "\(type.id)")
            }
        }
    }

    /// Knowing a permission isn't asking for it: the app starts with all three on, and macOS hears nothing.
    @Test func nothingIsAskedAtTheStart() async {
        // The three with a permission they can do without.
        let launch = MadeUpLaunch([CallsFeature.self, MeetingCallsFeature.self, MessageReplyFeature.self])
        // A Mac that never allowed anything.
        let mac = MadeUpMac()
        // The app starts.
        launch.begin()
        // Settings are built.
        #expect(launch.pages.count == 3)
        // Checked, then started.
        await launch.finish(on: mac)
        // They run without names and without the level.
        #expect(launch.registry.status(of: CallsFeature.id) == .running)
        // This one too.
        #expect(launch.registry.status(of: MeetingCallsFeature.id) == .running)
        // Messages can't be read without Full Disk Access; Contacts isn't what it waits for.
        #expect(launch.registry.status(of: MessageReplyFeature.id) == .needsPermission([.fullDiskAccess]))
        // Not once.
        #expect(mac.asked.isEmpty)
        // Done.
        await launch.registry.stopAll()
    }

    /// Only the button in the row asks, and the row knows the answer right away.
    @Test func theButtonAsksForContacts() async {
        // Message Replies, which waits for Full Disk Access and so never opens anything here.
        let launch = MadeUpLaunch([MessageReplyFeature.self])
        // A Mac that never allowed anything.
        let mac = MadeUpMac()
        // The app starts.
        launch.begin()
        // Checked, but not started.
        await launch.finish(on: mac)
        // Not allowed, and nobody asked.
        #expect(launch.permissions.state(of: .contacts) == .unknown && mac.asked.isEmpty)
        // Once more, so that a click can never reach the real one.
        mac.answers(for: launch.permissions)
        // The row's button.
        await launch.permissions.request(.contacts)
        // Asked for Contacts only, and allowed without a restart.
        #expect(mac.asked == [.contacts] && launch.permissions.state(of: .contacts) == .granted)
        // Done.
        await launch.registry.stopAll()
    }
}
