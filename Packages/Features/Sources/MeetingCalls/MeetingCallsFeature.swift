// AppKit provides pictures.
import AppKit
// NotchKit provides the Feature protocol, activities and call pieces.
import NotchKit
// SwiftUI provides the settings rows.
import SwiftUI
// SystemBridge provides microphone use, call buttons and window titles.
import SystemBridge

/// The settings for meetings that are going on (NOTI-05).
enum MeetingCallsSettings {
    /// Which apps' calls show, by bundle ID.
    static let apps = SettingKey<[String]>(
        "meetingCalls.apps",
        default: [
            // Zoom.
            "us.zoom.xos",
            // Teams.
            "com.microsoft.teams2",
            // Slack.
            "com.tinyspeck.slackmacgap",
            // Discord.
            "com.hnc.Discord",
            // Webex.
            "Cisco-Systems.Spark",
        ])
    /// Meetings in a browser too.
    static let browsers = SettingKey<Bool>("meetingCalls.browsers", default: true)
    /// Show how loud the microphone is (needs the Microphone).
    static let showsLevel = SettingKey<Bool>("meetingCalls.showsLevel", default: false)
}

/// What meetings need from the outside world.
struct MeetingCallsEnvironment {
    /// Which apps record.
    var microphones: any MicrophoneUseWatching
    /// Ends calls.
    var control: any CallControlling
    /// The audio devices, for muting.
    var audio: any AudioHardware
    /// Names and icons.
    var apps: any AppDirectory
    /// Measures the microphone.
    var meter: any MicrophoneMetering
    /// The titles of an app's windows; none without Accessibility.
    var windowTitles: @MainActor (pid_t) async -> [String]
    /// How long an app has to record before it's a meeting.
    var settling: Duration
    /// How long it may stop recording before the meeting is over.
    var leaving: Duration
    /// A meeting that comes back within this time goes on: some apps let go of the microphone while
    /// muted.
    var returning: TimeInterval

    /// The real world.
    @MainActor static var live: MeetingCallsEnvironment {
        // Real everything.
        MeetingCallsEnvironment(
            microphones: CoreAudioMicrophoneUse(), control: CallControlBridge.shared, audio: CoreAudioHardware(),
            apps: SystemAppDirectory.shared, meter: RecorderMeter(),
            windowTitles: { process in
                // Only names are wanted.
                await WindowControlBridge.shared.windows(of: [process]).map(\.title)
            }, settling: .seconds(2), leaving: .seconds(5), returning: 300)
    }
}

/// Shows a meeting on the island while it lasts: how long, whether the microphone is on, and
/// buttons to mute and leave (NOTI-05). It notices meetings by who uses the microphone, which needs
/// no permission.
@MainActor
final class MeetingCallsFeature: Feature {
    /// Stable key; also names its settings (`meetingCalls.*`).
    static let id: FeatureID = "meetingCalls"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Meeting Calls", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Shows Zoom, Teams, Slack, Discord and browser meetings while they last.", bundle: .texts)
    }
    /// The level needs the Microphone, where that's allowed.
    static var permissionDescriptors: [PermissionDescriptor] {
        // Known before the feature runs, or its page couldn't show the row. This asks for nothing.
        [.microphone]
    }
    /// The activity.
    static let activityID = "meetingCalls.meeting"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The outside world.
    private let environment: MeetingCallsEnvironment
    /// The microphones, for the mute button.
    private let microphone: CallMicrophone
    /// The meeting on the island.
    private(set) var meeting: OngoingCall?
    /// The meeting's app.
    private var user: MicrophoneUser?
    /// The last meeting's app, when it began and when it ended.
    private var last: (bundleID: String, start: Date, end: Date)?
    /// The app that's in a meeting, once that's sure.
    private lazy var inMeeting = SteadySignal<pid_t?>(nil) { [weak self] in self?.settle($0) }

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // Real everything.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: MeetingCallsEnvironment) {
        // Kept.
        self.context = context
        // Kept.
        self.environment = environment
        // On the same devices.
        microphone = CallMicrophone(audio: environment.audio, settings: context.settings)
    }

    /// Follows who uses the microphone.
    func start() async throws {
        // A crash during a muted meeting left them off.
        microphone.restore()
        // Every app that starts or stops recording.
        let recording = environment.microphones.observe { [weak self] in self?.check() }
        // Released with the feature.
        context.resources.track(.observer) { recording.cancel() }
        // Other apps.
        context.onSettingChange(MeetingCallsSettings.apps) { [weak self] _ in self?.check() }
        // With or without browsers.
        context.onSettingChange(MeetingCallsSettings.browsers) { [weak self] _ in self?.check() }
        // With or without the level.
        context.onSettingChange(MeetingCallsSettings.showsLevel) { [weak self] _ in self?.updateLevel() }
        // Allowed or not.
        context.whileGranted(
            [.microphone],
            begin: { [weak self] in
                // The bars, if wanted.
                self?.updateLevel()
                // Nothing of its own to release.
                return []
            }, end: { [weak self] in self?.updateLevel() })
        // One may be going on.
        check()
        // Noted.
        context.logger.info("meeting calls started")
    }

    /// Takes the meeting down; the meeting itself goes on.
    func stop() async {
        // Off the island, microphones back.
        end()
        // Nothing is waited for.
        inMeeting.reset(to: nil)
        // Nobody is followed.
        context.resources.releaseAll()
        // Forgotten.
        last = nil
        // Noted.
        context.logger.info("meeting calls stopped")
    }

    /// Looks who is in a meeting now.
    private func check() {
        // The settings.
        let (apps, browsers) = (
            context.settings[MeetingCallsSettings.apps], context.settings[MeetingCallsSettings.browsers]
        )
        // Everyone who records and counts.
        let users = environment.microphones.users().filter {
            // By app.
            MeetingRules.counts($0.bundleID, apps: apps, browsers: browsers)
        }
        // The meeting on the island goes on as long as its app records.
        if let user, users.contains(where: { $0.processID == user.processID }) {
            // Still there.
            return inMeeting.set(user.processID, after: .zero)
        }
        // A new one has to look like a meeting.
        let new = users.first { $0.isPlaying || !MeetingRules.needsSound($0.bundleID) }
        // Sure after a moment, both ways.
        inMeeting.set(new?.processID, after: new == nil ? environment.leaving : environment.settling)
    }

    /// A meeting began or ended.
    /// - Parameter process: The app that's in one, or nil.
    private func settle(_ process: pid_t?) {
        // The one before is over.
        end()
        // The app, as it is now.
        guard let process, let user = environment.microphones.users().first(where: { $0.processID == process }) else {
            // None.
            return
        }
        // A call that rang shows this app already.
        guard !context.isActivityPosted(id: OngoingCall.callActivityID) else { return inMeeting.reset(to: nil) }
        // Kept.
        self.user = user
        // Its name comes from its window, if that can be read.
        context.resources.task { [weak self, titles = environment.windowTitles] in
            // A browser's window names the service.
            let service =
                CallApps.browsers.contains(user.bundleID)
                ? await titles(user.processID).lazy.compactMap(MeetingService.init(windowTitle:)).first : nil
            // Over already.
            guard let self, self.user == user else { return }
            // Shown.
            show(user, service: service)
        }
    }

    /// Shows a meeting.
    /// - Parameters:
    ///   - user: Its app.
    ///   - service: What the browser's window says, if it's one.
    private func show(_ user: MicrophoneUser, service: MeetingService?) {
        // The app's name.
        let app = environment.apps.name(of: user.bundleID) ?? user.name
        // It went on if the same app was in one just now.
        let resumed = last.flatMap { last in
            // Recently.
            last.bundleID == user.bundleID && Date().timeIntervalSince(last.end) < environment.returning
                ? last.start : nil
        }
        // The meeting.
        let meeting = OngoingCall(
            title: service?.rawValue ?? String(localized: "In a meeting", bundle: .texts), detail: app,
            picture: environment.apps.icon(of: user.bundleID), start: resumed ?? Date())
        // Its buttons.
        meeting.onMute = { [weak self] in self?.microphone.toggle() }
        // The end.
        meeting.onHangUp = { [weak self] in self?.leave() }
        // The app.
        meeting.onOpen = { [weak self] in self?.openApp() }
        // Kept.
        self.meeting = meeting
        // Follows the microphones.
        microphone.begin { [weak meeting] in meeting?.isMuted = $0 }
        // Shown.
        context.showActivity(meeting.activity(id: Self.activityID))
        // Its level, if wanted.
        updateLevel()
        // Noted, without which.
        context.logger.info("meeting shown")
    }

    /// Measures the microphone while it's wanted and allowed.
    private func updateLevel() {
        // All of it.
        guard let meeting, context.settings[MeetingCallsSettings.showsLevel],
            context.permissions.state(of: .microphone) == .granted
        else {
            // Not now.
            environment.meter.stop()
            // On or off is enough.
            meeting?.level = nil
            // Done.
            return
        }
        // Into the bars; an equal level redraws nothing.
        environment.meter.start { [weak meeting] level in
            // In steps, so it doesn't redraw for nothing.
            let step = (level * 4).rounded() / 4
            // Changed.
            if meeting?.level != step { meeting?.level = step }
        }
    }

    /// Leaves the meeting with the app's own button, or opens the app when it has none we can press.
    private func leave() {
        // The app.
        guard let user else { return }
        // In the background.
        context.resources.task { [weak self, control = environment.control] in
            // Pressed: recording stops, and with it the meeting.
            guard await !control.hangUp(user.processID) else { return }
            // The user can do it there.
            self?.openApp()
        }
    }

    /// Opens the meeting's app.
    private func openApp() {
        // Out of the way.
        context.closeIsland()
        // To the front.
        if let user { environment.apps.open(user.bundleID) }
    }

    /// Takes the meeting off the island; its microphones work again.
    private func end() {
        // It may come back.
        if let user, let meeting { last = (user.bundleID, meeting.start, Date()) }
        // Nobody.
        user = nil
        // Nothing was shown.
        guard meeting != nil else { return }
        // Forgotten.
        meeting = nil
        // No level.
        environment.meter.stop()
        // Unmuted, if muted here.
        microphone.end()
        // Off the island.
        context.hideActivity(id: Self.activityID)
    }

    /// The page: which apps, browsers, the level and the permissions.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let meetings = String(localized: "Meetings", bundle: .texts)
        // The rows' names.
        let apps = String(localized: "Apps", bundle: .texts)
        // Browsers.
        let browsers = String(localized: "Meetings in a browser", bundle: .texts)
        // The level.
        let level = String(localized: "Show how loud the microphone is", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "person.2.wave.2",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Which apps.
                SettingsRow(
                    id: "apps", title: apps, section: meetings,
                    keywords: ["zoom", "teams", "slack", "discord", "webex"]
                ) { AppListRow(settings: settings, key: MeetingCallsSettings.apps, title: apps) },
                // Browsers.
                SettingsRow(
                    id: "browsers", title: browsers, section: meetings,
                    keywords: ["browser", "meet", "safari", "chrome", "web"]
                ) {
                    // With what counts.
                    SettingToggleRow(
                        settings: settings, key: MeetingCallsSettings.browsers, title: browsers,
                        detail: String(
                            localized: "Any page that uses the microphone and plays sound for a few seconds.",
                            bundle: .texts))
                },
                // The level.
                SettingsRow(
                    id: "level", title: level, section: meetings, keywords: ["level", "microphone", "volume", "bars"]
                ) {
                    // With what it does.
                    SettingToggleRow(
                        settings: settings, key: MeetingCallsSettings.showsLevel, title: level,
                        detail: String(
                            localized: "Listens while a meeting lasts. Nothing is recorded. Needs the Microphone.",
                            bundle: .texts))
                },
            ]
                + context.permissionRows(
                    [.accessibility, .microphone], section: String(localized: "Permission", bundle: .texts)))
    }
}
