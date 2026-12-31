// AppKit provides pictures.
import AppKit
// NotchKit provides the Feature protocol, activities and call pieces.
import NotchKit
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the banners, microphone use and call buttons.
import SystemBridge

/// The settings for calls (NOTI-03).
enum CallsSettings {
    /// Keep a call on the island while it lasts.
    static let showsOngoing = SettingKey<Bool>("calls.showsOngoing", default: true)
}

/// What calls need from the outside world.
struct CallsEnvironment {
    /// The banners macOS shows.
    var banners: any NotificationBannerWatching
    /// Which apps record.
    var microphones: any MicrophoneUseWatching
    /// Ends calls.
    var control: any CallControlling
    /// The audio devices, for muting.
    var audio: any AudioHardware
    /// Finds who calls.
    var people: any PersonFinding
    /// Names and icons.
    var apps: any AppDirectory
    /// Banners shown here, so mirroring leaves them out.
    var claims: BannerClaims
    /// How long an answered call may take to use the microphone.
    var connecting: Duration
    /// How long the microphone may be free before the call is over.
    var hangingUp: Duration

    /// The real world.
    @MainActor static var live: CallsEnvironment {
        // Real everything.
        CallsEnvironment(
            banners: NotificationBannerBridge.shared, microphones: CoreAudioMicrophoneUse(),
            control: CallControlBridge.shared, audio: CoreAudioHardware(), people: SystemPersonFinder(),
            apps: SystemAppDirectory.shared, claims: .shared, connecting: .seconds(25), hangingUp: .seconds(3))
    }
}

/// Shows who calls on the island, with buttons to answer and decline, and the call itself with its
/// time, a mute button and one to hang up (NOTI-03). Works for FaceTime, calls from an iPhone and
/// every app whose calls ring through a macOS banner.
@MainActor
final class CallsFeature: Feature {
    /// Stable key; also names its settings (`calls.*`).
    static let id: FeatureID = "calls"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Calls", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Answer, mute and hang up calls from the island.", bundle: .texts)
    }
    /// Names and pictures come from Contacts, where that's allowed.
    static var permissionDescriptors: [PermissionDescriptor] {
        // Known before the feature runs, or its page couldn't show the row. This asks for nothing.
        [.contacts]
    }
    /// The ringing call.
    static let ringingID = "calls.ringing"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The outside world.
    private let environment: CallsEnvironment
    /// Turns the bridge on and off in order.
    private let work = WorkQueue()
    /// The microphones, for the mute button.
    private let microphone: CallMicrophone
    /// Tells calls from other banners.
    private var reader: CallBanners
    /// The call that rings.
    private(set) var ringing: IncomingCall?
    /// Who that is, once looked up.
    private var caller: Person?
    /// What they're called in Contacts, once looked up.
    var callerName: String? {
        // Only while it rings.
        caller?.name
    }
    /// Calls already answered or declined here, while their banner is still leaving.
    private var handled: Set<String> = []
    /// The call that's going on.
    private(set) var ongoing: OngoingCall?
    /// The call that was answered or stopped ringing: what the next recording belongs to.
    private var expected: (call: IncomingCall, person: Person?, isAnswered: Bool)?
    /// Processes that recorded before it rang; they aren't the call.
    private var recordingBefore: Set<pid_t> = []
    /// Gives up on a call that never uses the microphone.
    private let patience = DeadlineAlarm()
    /// Whether the call uses the microphone.
    private lazy var usesMicrophone = SteadySignal(false) { [weak self] in self?.microphoneChanged($0) }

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
    init(context: FeatureContext, environment: CallsEnvironment) {
        // Kept.
        self.context = context
        // Kept.
        self.environment = environment
        // On the same devices.
        microphone = CallMicrophone(audio: environment.audio, settings: context.settings)
        // The names of call apps.
        reader = CallBanners(apps: environment.apps)
    }

    /// Watches for calls once Accessibility is granted.
    func start() async throws {
        // A crash during a muted call left them off.
        microphone.restore()
        // Banners need Accessibility.
        context.whileGranted(
            [.accessibility], begin: { [weak self] in self?.begin() ?? [] }, end: { [weak self] in self?.show([]) })
        // Noted.
        context.logger.info("calls started")
    }

    /// Unmutes microphones that a crash during a call left muted, whether or not the feature is on.
    /// - Parameters:
    ///   - places: Not needed.
    ///   - settings: Where the flag and the levels are kept.
    /// - Returns: Nothing can go wrong.
    static func undoOutsideChanges(places: AppPlaces, settings: SettingsStore) async -> [String] {
        // Does nothing if they weren't muted for a call.
        CallMicrophone(audio: CallsEnvironment.live.audio, settings: settings).restore()
        // All fine.
        return []
    }

    /// Takes everything down; a call itself goes on.
    func stop() async {
        // The microphones work again.
        finish()
        // The banners.
        context.resources.releaseAll()
        // They're macOS's again when this returns.
        await work.finish()
        // Nothing is remembered.
        ringing = nil
        // Nobody.
        caller = nil
        // Nothing.
        handled = []
        // Noted.
        context.logger.info("calls stopped")
    }

    // MARK: Ringing

    /// Starts reading banners and following the microphone.
    /// - Returns: What to release when Accessibility goes away.
    private func begin() -> [ResourceLedger.Token] {
        // Shorthand.
        let bridge = environment.banners
        // As the apps are called now.
        let reader = CallBanners(apps: environment.apps)
        // Kept.
        self.reader = reader
        // Mirroring leaves calls to us.
        environment.claims.claim(for: Self.id, as: .activity) { reader.isCall($0) }
        // An island shows calls, so macOS doesn't have to. Without one, its banner is all there is.
        let rule = BannerRule(
            .hide,
            fits: { [handover = context.bannerHandover] banners in
                // Only calls.
                handover.hides(banners) { reader.isCall($0) ? .activity : nil }
            })
        // Set once the bridge answers.
        var watch: UUID?
        // In order with what comes later.
        work.add { [weak self] in
            // Follow them.
            watch = await bridge.watch { banners in self?.show(banners) }
            // And hide them.
            await bridge.setRule(rule, for: Self.id.rawValue)
        }
        // Who records.
        let recording = environment.microphones.observe { [weak self] in self?.checkMicrophone() }
        // Undone together.
        return [
            // The microphone.
            context.resources.track(.observer) { recording.cancel() },
            // An island went away or came back while it rings: the bridge looks again.
            context.onBannerHandoverChange { [work] in
                // In order.
                work.add { await bridge.setRule(rule, for: Self.id.rawValue) }
            },
            // The banners.
            context.resources.track(.observer) { [work, claims = environment.claims] in
                // Mirroring may have them.
                claims.release(Self.id)
                // In order.
                work.add {
                    // No longer followed.
                    if let watch { await bridge.unwatch(watch) }
                    // Nor hidden.
                    await bridge.setRule(nil, for: Self.id.rawValue)
                }
            },
        ]
    }

    /// Follows the banners on screen.
    /// - Parameter banners: All of them.
    func show(_ banners: [ScreenBanner]) {
        // Calls whose banner left can't come back.
        handled.formIntersection(banners.map(\.id))
        // The first call nobody answered yet.
        let call = banners.lazy.compactMap { [reader, apps = environment.apps] banner in
            // With its app.
            reader.call(in: banner, bundleID: apps.bundleID(named: banner.appName))
        }
        .first { [handled] in !handled.contains($0.id) }
        // Nothing new.
        guard call != ringing else { return }
        // It stopped ringing without us: answered in its app or on another device, or missed.
        if call == nil, let ringing { expect(ringing, person: caller, isAnswered: false) }
        // Another one, or none.
        let isNew = call?.id != ringing?.id
        // Kept.
        ringing = call
        // Nothing rings.
        guard let call else { return context.hideActivity(id: Self.ringingID) }
        // The same call says something else.
        guard isNew else { return showRinging(call) }
        // Nobody yet.
        caller = nil
        // Whoever records now isn't this call.
        recordingBefore = Set(environment.microphones.users().map(\.processID))
        // Shown at once.
        showRinging(call)
        // Its sound.
        context.playAlertSound(.calls)
        // Who that is.
        context.resources.task { [weak self, people = environment.people] in
            // From Contacts.
            guard let person = await people.person(for: call.caller), let self, ringing?.id == call.id else { return }
            // Known now.
            caller = person
            // With name and picture.
            showRinging(call)
        }
    }

    /// Shows a ringing call.
    /// - Parameter call: The call.
    private func showRinging(_ call: IncomingCall) {
        // Who, as far as known.
        let person = caller
        // Their picture, or the app's icon.
        let picture = person?.picture.flatMap(NSImage.init(data:))
        // The app's icon.
        let icon = call.bundleID.flatMap(environment.apps.icon(of:))
        // Above everything else.
        context.showActivity(
            LiveActivity(
                id: Self.ringingID, priority: .incomingCall, wingWidth: 84,
                leading: { CallPicture(picture ?? icon, isPerson: picture != nil, size: 24) },
                trailing: { [weak self] in
                    // Two buttons.
                    CallAnswerButtons { self?.answer(call, accepting: $0) }
                },
                minimal: { CallPicture(picture ?? icon, isPerson: picture != nil, size: 20) },
                belowHeight: RingingCallView.height,
                below: { AnyView(RingingCallView(name: person?.name ?? call.caller, kind: call.kind)) },
                takesClicks: true))
    }

    /// Answers or declines a call.
    /// - Parameters:
    ///   - call: The call.
    ///   - accepting: Whether to take it.
    func answer(_ call: IncomingCall, accepting: Bool) {
        // Once.
        guard handled.insert(call.id).inserted else { return }
        // Who that was.
        let person = caller
        // It no longer rings.
        ringing = nil
        // Nobody.
        caller = nil
        // Off the island.
        context.hideActivity(id: Self.ringingID)
        // Taken: shown at once, and followed from here.
        if accepting {
            // For as long as connecting may take.
            expect(call, person: person, isAnswered: true)
            // The clock runs from now.
            startOngoing()
        }
        // The banner's button.
        context.resources.task { [weak self, banners = environment.banners, apps = environment.apps] in
            // Pressed.
            guard await !banners.perform(accepting ? call.accept.id : call.decline.id, on: call.id) else { return }
            // It's gone: the app has the call, if there still is one.
            if accepting, let bundleID = call.bundleID { apps.open(bundleID) }
            // Noted.
            self?.context.logger.notice("call button not found")
        }
    }

    // MARK: Ongoing

    /// Whatever records next is this call.
    /// - Parameters:
    ///   - call: The call.
    ///   - person: Who, if known.
    ///   - isAnswered: Whether it was answered here; else it may as well have been missed.
    private func expect(_ call: IncomingCall, person: Person?, isAnswered: Bool) {
        // Not wanted.
        guard context.settings[CallsSettings.showsOngoing] else { return }
        // Remembered.
        expected = (call, person, isAnswered)
        // Not forever.
        patience.cancel()
        // Nothing came.
        patience.arm(at: .now + environment.connecting) { [weak self] in self?.finish() }
        // It may record already.
        checkMicrophone()
    }

    /// Whether a recording app is the call.
    /// - Parameters:
    ///   - user: The app.
    ///   - call: The call.
    private func belongs(_ user: MicrophoneUser, to call: IncomingCall) -> Bool {
        // The app itself.
        if user.bundleID == call.bundleID { return true }
        // Apple's calls record in the background, under a name of their own.
        guard call.bundleID.map(CallApps.apple.contains) ?? true else { return false }
        // One of the known names; once it's answered here, whoever just started must be it too.
        return CallApps.apple.contains(user.bundleID)
            || (expected?.isAnswered == true && !recordingBefore.contains(user.processID))
    }

    /// Looks whether the call uses the microphone.
    private func checkMicrophone() {
        // Only for a call.
        guard let expected else { return }
        // Anyone.
        let isUsed = environment.microphones.users().contains { belongs($0, to: expected.call) }
        // It connects quickly and ends slowly: apps let go while switching headphones.
        usesMicrophone.set(isUsed, after: isUsed ? .milliseconds(300) : environment.hangingUp)
    }

    /// The call connected or ended.
    /// - Parameter isUsed: Whether it uses the microphone.
    private func microphoneChanged(_ isUsed: Bool) {
        // Over.
        guard isUsed else { return finish() }
        // It connected, so there's no hurry any more.
        patience.cancel()
        // Answered in its app.
        startOngoing()
    }

    /// Shows the call that's going on, if it isn't yet.
    private func startOngoing() {
        // Once.
        guard ongoing == nil, let expected else { return }
        // Their picture.
        let picture = expected.person?.picture.flatMap(NSImage.init(data:))
        // The call.
        let call = OngoingCall(
            title: expected.person?.name ?? expected.call.caller, detail: expected.call.appName,
            picture: picture ?? expected.call.bundleID.flatMap(environment.apps.icon(of:)), isPerson: picture != nil,
            start: Date())
        // Its buttons.
        call.onMute = { [weak self] in self?.microphone.toggle() }
        // The end.
        call.onHangUp = { [weak self] in self?.hangUp() }
        // The app.
        call.onOpen = { [weak self] in self?.openApp() }
        // Kept.
        ongoing = call
        // Follows the microphones.
        microphone.begin { [weak call] in call?.isMuted = $0 }
        // Shown.
        context.showActivity(call.activity(id: OngoingCall.callActivityID))
        // Noted, without who.
        context.logger.info("call shown")
    }

    /// Ends the call with the app's own button, or opens the app when it has none we can press.
    private func hangUp() {
        // The call.
        guard let call = expected?.call else { return }
        // Where its window can be: its app, whoever records, and Apple's apps for Apple's calls.
        let apps =
            [call.bundleID].compactMap { $0 }
            + (call.bundleID.map(CallApps.apple.contains) ?? true
                ? CallApps.apple.sorted() : [])
        // Their processes.
        let processes =
            apps.compactMap(environment.apps.processID(of:))
            + environment.microphones.users().filter { belongs($0, to: call) }.map(\.processID)
        // One after the other.
        context.resources.task { [weak self, control = environment.control] in
            // Until one works.
            for process in processes where await control.hangUp(process) {
                // Gone at once.
                self?.finish()
                // Done.
                return
            }
            // The user can do it there.
            self?.openApp()
        }
    }

    /// Opens the call's app.
    private func openApp() {
        // Out of the way.
        context.closeIsland()
        // To the front.
        if let bundleID = expected?.call.bundleID { environment.apps.open(bundleID) }
    }

    /// Takes the call off the island; its microphones work again.
    private func finish() {
        // Nothing is waited for.
        patience.cancel()
        // The next one starts afresh.
        usesMicrophone.reset(to: false)
        // Nobody.
        expected = nil
        // It wasn't shown.
        guard ongoing != nil else { return }
        // Forgotten.
        ongoing = nil
        // Unmuted, if muted here.
        microphone.end()
        // Off the island.
        context.hideActivity(id: OngoingCall.callActivityID)
    }

    /// The page: the switch, the ongoing call, and the permissions.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The row's name.
        let ongoing = String(localized: "Show calls while they last", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "phone",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // While it lasts.
                SettingsRow(
                    id: "ongoing", title: ongoing, section: String(localized: "During a call", bundle: .texts),
                    keywords: ["call", "mute", "hang up", "timer", "duration"]
                ) {
                    // With what the buttons do.
                    SettingToggleRow(
                        settings: context.settings, key: CallsSettings.showsOngoing, title: ongoing,
                        detail: String(
                            localized:
                                "With its time, and buttons to mute and hang up. Muting turns off every microphone until the call ends. Needs macOS 14.4 or later.",
                            bundle: .texts))
                },
            ]
                + context.permissionRows(
                    [.accessibility, .contacts], section: String(localized: "Permission", bundle: .texts)))
    }
}

/// The two round buttons of a ringing call.
struct CallAnswerButtons: View {
    /// Takes the answer: true to accept.
    let answer: @MainActor (Bool) -> Void

    /// Decline, then answer, as on an iPhone.
    var body: some View {
        // Side by side.
        HStack(spacing: 10) {
            // Red.
            CallButton(
                "phone.down.fill", label: String(localized: "Decline", bundle: .texts), color: CallColors.hangUp,
                size: 26
            ) { answer(false) }
            // Green.
            CallButton(
                "phone.fill", label: String(localized: "Answer", bundle: .texts), color: CallColors.answer, size: 26
            ) { answer(true) }
        }
    }
}

/// Who calls, under the notch.
struct RingingCallView: View {
    /// The strip's height.
    static let height: CGFloat = 42

    /// Who.
    let name: String
    /// What kind of call.
    let kind: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Name over kind.
    var body: some View {
        // Centered.
        VStack(spacing: 1) {
            // Who.
            Text(verbatim: name).font(theme.font(.body).weight(.semibold)).foregroundStyle(theme.primary)
            // What.
            Text(verbatim: kind).font(theme.font(.caption)).foregroundStyle(theme.secondary)
        }
        // One line each.
        .lineLimit(1)
        // Away from the edges.
        .padding(.horizontal, 16)
        // Read as one.
        .accessibilityElement(children: .combine)
    }
}
