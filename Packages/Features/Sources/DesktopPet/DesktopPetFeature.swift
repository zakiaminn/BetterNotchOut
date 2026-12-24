// AppKit provides menus, panels and events.
import AppKit
// NotchKit provides the feature protocol and services.
import NotchKit
// Observation publishes the pet to its views.
import Observation
// SwiftUI provides the tab's view.
import SwiftUI
// UniformTypeIdentifiers names the backup's format.
import UniformTypeIdentifiers

/// The pet, for its room and Settings.
@MainActor
@Observable
final class PetModel {
    /// All pets, the room and the guide.
    fileprivate(set) var book = PetBook(date: Date())
    /// Counts what the user did for the pet, so the room can show a heart.
    fileprivate(set) var cheers = 0
    /// The last thing the user did.
    fileprivate(set) var lastCare = PetCare.pat
    /// What the pet is doing.
    fileprivate(set) var moment = PetMoment.rest
    /// Whether it's out and may move, so the guide can show something.
    fileprivate(set) var isAwake = false
}

/// PET-01: a pixel pet that walks along the edge of the screen and notices what the Mac is doing.
///
/// It does one thing at a time and then lies still. Movements run in Core Animation; between two of them
/// there's one alarm and nothing else. While the pet is covered, the display sleeps, the Mac is locked or
/// Low Power Mode is on, there isn't even that.
@MainActor
final class DesktopPetFeature: Feature, PetStageDelegate {
    /// The identifier.
    static let id: FeatureID = "desktopPet"
    /// The name.
    static var displayName: String {
        // Localized.
        String(localized: "Desktop Pet", bundle: .module)
    }
    /// What it does, in a sentence.
    static var summary: String {
        // Localized.
        String(
            localized: "A small pixel pet that walks along your screen, notices what your Mac is doing, and grows up.",
            bundle: .module)
    }
    /// The one that runs, for the settings page.
    private(set) static weak var running: DesktopPetFeature?
    /// The tab's ID.
    static let tabID = "desktopPet"
    /// The battery level that makes it shiver.
    static let lowBattery = 15
    /// How far it walks at most, in points. Longer ways take too long to watch.
    static let longestWalk: CGFloat = 420

    /// What the app lends us.
    let context: FeatureContext
    /// Where the pets are kept.
    private let file: FeatureDataFile<PetBook>
    /// The displays.
    private let screens: @MainActor () -> [PetScreen]
    /// The windows it can climb on.
    private let windows: any PetWindowFinding
    /// How hot the Mac is.
    private let heat: @MainActor () -> ProcessInfo.ThermalState
    /// Whether Low Power Mode is on.
    private let isSavingPower: @MainActor () -> Bool
    /// Whether movement is unwelcome.
    private let reducesMotion: @MainActor () -> Bool
    /// The time.
    private let now: @MainActor () -> Date
    /// How long the pet waits before it comes in for the first time.
    private let entrance: Duration
    /// Where it's shown.
    let stage: any PetStaging
    /// What its views show.
    let model = PetModel()
    /// Chance.
    private var random = SystemRandomNumberGenerator()

    /// The end of what it's doing, or of its break.
    private let alarm = DeadlineAlarm()
    /// The end of the night, or its beginning.
    private let nightAlarm = DeadlineAlarm()
    /// What it noticed last.
    private(set) var surroundings = PetSurroundings()
    /// Whether it's in the middle of something.
    private(set) var isBusy = false
    /// Whether it may move at all right now.
    private(set) var isAwake = false
    /// Whether the charger was connected.
    private var isPluggedIn: Bool?
    /// Watches the pointer and the window while the pet is on one.
    private var rideTokens: [ResourceLedger.Token] = []
    /// Looks where the window is.
    private var rideCheck: Task<Void, Never>?
    /// Whether the window may have moved since the look that's under way.
    private var needsAnotherLook = false
    /// Whether it only shows a page of the guide, and goes on with its day right after.
    private var isShowingGuide = false
    /// Whether the feature runs.
    private var isRunning = false

    /// Creates the feature with the real screen.
    /// - Parameter context: What the app lends us.
    convenience init(context: FeatureContext) {
        // The real parts.
        self.init(
            context: context, file: FeatureDataFile(feature: Self.id, name: "pets.json"),
            stage: PetStage(settings: context.settings))
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: What the app lends us.
    ///   - file: Where the pets are kept.
    ///   - stage: Where the pet is shown.
    ///   - screens: The displays.
    ///   - windows: The windows it can climb on.
    ///   - heat: How hot the Mac is.
    ///   - isSavingPower: Whether Low Power Mode is on.
    ///   - reducesMotion: Whether movement is unwelcome.
    ///   - now: The time.
    ///   - entrance: How long it waits before it comes in.
    init(
        context: FeatureContext, file: FeatureDataFile<PetBook>, stage: any PetStaging,
        screens: @escaping @MainActor () -> [PetScreen] = PetScreen.current,
        windows: any PetWindowFinding = ScreenWindows(),
        heat: @escaping @MainActor () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState },
        isSavingPower: @escaping @MainActor () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
        reducesMotion: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }, now: @escaping @MainActor () -> Date = { Date() }, entrance: Duration = .milliseconds(1500)
    ) {
        // Kept.
        (self.context, self.file, self.stage, self.screens) = (context, file, stage, screens)
        // Kept.
        (self.windows, self.heat, self.isSavingPower) = (windows, heat, isSavingPower)
        // Kept.
        (self.reducesMotion, self.now, self.entrance) = (reducesMotion, now, entrance)
    }

    /// Opens the room and lets the pet come in a moment later.
    func start() async throws {
        // For the settings page.
        Self.running = self
        // Running.
        isRunning = true
        // The file is read away from the main thread.
        let file = file
        // What was there.
        let stored = await Task.detached { file.load() }.value
        // Stopped meanwhile.
        guard isRunning else { return }
        // The same pets, or a first one.
        model.book = stored ?? PetBook(date: now())
        // We hear what the user does with it.
        stage.delegate = self
        // Closed with the feature.
        context.resources.own(stage)
        // Its room.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Pet", bundle: .module), systemImage: "pawprint.fill",
                order: 90, preferredHeight: 250
            ) { [weak self] in
                // Nothing without the feature.
                Group { if let self { PetTabView(feature: self) } }
            })
        // For the palette.
        context.addCommands { [weak self] in self?.commands() ?? [] }
        // What the user changes.
        followSettings()
        // What the Mac does.
        followMac()
        // Alarms go with the feature.
        context.resources.track(.timer) { [alarm, nightAlarm] in
            // Nothing more to do.
            alarm.cancel()
            // At any hour.
            nightAlarm.cancel()
        }
        // It comes in after a moment, so logging in isn't the time for it.
        alarm.arm(at: .now + entrance) { [weak self] in self?.comeIn() }
        // Note the start.
        context.logger.info("desktop pet started")
    }

    /// Takes the pet home. It's kept.
    func stop() async {
        // No more steps.
        isRunning = false
        // Off the window.
        endRide()
        // The stage, the tab and the alarms.
        context.resources.releaseAll()
        // Nobody listens.
        stage.delegate = nil
        // As before the start.
        (isBusy, isAwake, isPluggedIn, model.isAwake) = (false, false, nil, false)
        // Not running.
        if Self.running === self { Self.running = nil }
        // Note the stop.
        context.logger.info("desktop pet stopped")
    }

    // MARK: What it follows

    /// Follows the settings that change something at once.
    private func followSettings() {
        // Out or at home.
        context.onSettingChange(PetSettings.isOut) { [weak self] _ in self?.comeIn() }
        // In front or behind.
        context.onSettingChange(PetSettings.isBehind) { [weak self] _ in self?.comeIn() }
        // Another size.
        context.onSettingChange(PetSettings.size) { [weak self] _ in self?.dress() }
        // Everything the mind looks at.
        for key in [
            PetSettings.isPinned, PetSettings.quietInFocus, PetSettings.quietInPomodoro, PetSettings.bedtime,
            PetSettings.rides, PetSettings.visits,
        ] {
            // Looked at again.
            context.onSettingChange(key) { [weak self] _ in self?.look() }
        }
    }

    /// Follows the Mac. All of this is told to us; nothing is asked again and again.
    private func followMac() {
        // Music, the battery, a Focus and the timers.
        let watcher = ObservationWatcher(
            track: { [weak self] in _ = self?.senses() }, onChange: { [weak self] in self?.look() })
        // Until the feature stops.
        context.resources.track(.observer) { watcher.cancel() }
        // The heat.
        context.resources.observe(ProcessInfo.thermalStateDidChangeNotification, in: .default) { [weak self] in
            // Looked at again.
            self?.look()
        }
        // Low Power Mode.
        context.resources.observe(Notification.Name.NSProcessInfoPowerStateDidChange, in: .default) { [weak self] in
            // It may have to lie still.
            self?.updateAwake()
        }
        // Displays come and go, and the Dock changes sides.
        context.resources.observe(NSApplication.didChangeScreenParametersNotification, in: .default) { [weak self] in
            // The floor may be somewhere else.
            self?.comeIn()
        }
        // Another app came to the front.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: NSWorkspace.shared.notificationCenter
        ) { [weak self] in
            // Its windows may cover the one the pet is on.
            self?.getDown()
        }
        // Another Space.
        context.resources.observe(
            NSWorkspace.activeSpaceDidChangeNotification, in: NSWorkspace.shared.notificationCenter
        ) { [weak self] in
            // The window isn't there.
            self?.getDown()
        }
        // Locked, asleep and back.
        context.resources.own(
            context.screenLock.follow { [weak self] event in
                // It may move or not.
                self?.updateAwake()
                // Somebody came back.
                if event == .unlocked { self?.celebrate(.greeting, with: .heart) }
            })
    }

    /// What it notices about the Mac right now.
    private func senses() -> PetSurroundings {
        // The settings.
        let settings = context.settings
        // What the other features know.
        let glances = context.glances
        // The battery.
        let battery = glances.battery?.read()
        // A Pomodoro that runs.
        let hasPomodoro = glances.timers?.read()?.contains { $0.id == "pomodoro" && !$0.isPaused } ?? false
        // A Focus.
        let hasFocus = glances.focus?.read() != nil
        // The heat.
        let state = heat()
        // Everything together.
        var senses = PetSurroundings()
        // macOS slows down.
        senses.isHot = state == .serious || state == .critical
        // Nearly empty.
        senses.isLow = battery.map { $0.percent <= Self.lowBattery && !$0.isPluggedIn && !$0.isCharging } ?? false
        // Either of them, if the user wants it.
        senses.isQuiet =
            hasFocus && settings[PetSettings.quietInFocus] || hasPomodoro && settings[PetSettings.quietInPomodoro]
        // Late.
        senses.isNight = settings[PetSettings.bedtime] && PetMind.night(at: now(), calendar: .current).isNight
        // Something plays.
        senses.hasMusic = glances.music?.read()?.isPlaying ?? false
        // It stays.
        senses.isPinned = settings[PetSettings.isPinned]
        // It doesn't move.
        senses.isStill = reducesMotion()
        // Up.
        senses.canRide = settings[PetSettings.rides]
        // Away.
        senses.canVisit = settings[PetSettings.visits] && screens().count > 1
        // That's all.
        return senses
    }

    /// Something changed. What's urgent happens now, the rest at the next step.
    private func look() {
        // The charger.
        let plugged = context.glances.battery?.read().map(\.isPluggedIn) ?? nil
        // It was just connected.
        let isFresh = plugged == true && isPluggedIn == false
        // Remembered.
        isPluggedIn = plugged ?? isPluggedIn
        // What's going on.
        let news = senses()
        // What was going on.
        let before = surroundings
        // Remembered.
        surroundings = news
        // The night has an end.
        armNight()
        // Joy.
        if isFresh { return celebrate(.charger, with: .spark) }
        // Nothing that matters to it.
        guard news != before, isAwake, !isBusy else { return }
        // These can't wait: it goes to its corner, or comes out of it, or feels something.
        let isUrgent =
            news.isHot != before.isHot || news.isLow != before.isLow || news.isQuiet != before.isQuiet
            || news.isNight != before.isNight || news.hasMusic && !before.hasMusic
            // Pinned on a window, it would have to stay there.
            || news.isPinned && !before.isPinned && stage.ground?.isWindow == true
        // In a moment.
        if isUrgent { alarm.arm(at: .now + .milliseconds(600)) { [weak self] in self?.step() } }
    }

    /// Waits for the night to begin or to end.
    private func armNight() {
        // Only if it matters.
        guard context.settings[PetSettings.bedtime], isAwake else { return nightAlarm.cancel() }
        // The next change.
        let change = PetMind.night(at: now(), calendar: .current).changes
        // Not to the second.
        nightAlarm.arm(
            at: .now + .seconds(max(change.timeIntervalSince(now()), 1) + 1), tolerance: .seconds(60)
        ) { [weak self] in self?.look() }
    }

    // MARK: Where it is

    /// The display it's on: the one it was on last, or the main one.
    private func home() -> PetScreen? {
        // All displays.
        let screens = screens()
        // Its last one.
        let last = context.settings[PetSettings.display]
        // Or the main one.
        return screens.first { $0.id == last } ?? screens.first
    }

    /// Dresses the pet for the stage.
    private func dress() {
        // Its coat, its hat and its size.
        stage.dress(model.book.pet, scale: context.settings[PetSettings.size].scale)
        // Clickable at its new size.
        if !isBusy { stage.settle() }
    }

    /// Puts the pet on the floor, or takes it home.
    private func comeIn() {
        // Only while running.
        guard isRunning else { return }
        // Not on a window.
        endRide()
        // Nothing is going on.
        isBusy = false
        // At home, or there's no display.
        guard context.settings[PetSettings.isOut], let screen = home() else {
            // Nothing to do.
            alarm.cancel()
            // Gone.
            stage.leave()
            // No movements.
            return updateAwake()
        }
        // Its clothes.
        stage.dress(model.book.pet, scale: context.settings[PetSettings.size].scale)
        // On the floor, where it was.
        stage.enter(
            screen.floor, at: context.settings[PetSettings.place], behindWindows: context.settings[PetSettings.isBehind]
        )
        // On its feet.
        stage.pose(.stand)
        // What's going on.
        surroundings = senses()
        // Awake, perhaps.
        isAwake = false
        // Looked at.
        updateAwake()
    }

    /// Remembers where it is.
    private func remember() {
        // Only on the floor.
        guard let ground = stage.ground, case .floor(let display) = ground.kind else { return }
        // Which display.
        context.settings[PetSettings.display] = display
        // Where on it.
        context.settings[PetSettings.place] = stage.place
    }

    /// Works out whether the pet may move.
    private func updateAwake() {
        // The lock.
        let lock = context.screenLock
        // Somebody could see it, and power isn't short.
        let awake =
            isRunning && stage.ground != nil && stage.isVisible && !lock.isLocked && !lock.isDisplayAsleep
            && !lock.isSaverOn && !isSavingPower()
        // Nothing new.
        guard awake != isAwake else { return }
        // Remembered.
        (isAwake, model.isAwake) = (awake, awake)
        // It may move.
        if awake {
            // What's going on now.
            surroundings = senses()
            // The night has an end.
            armNight()
            // In a moment.
            alarm.arm(at: .now + .seconds(2), tolerance: .milliseconds(500)) { [weak self] in self?.step() }
        } else {
            // It lies still.
            rest()
        }
    }

    /// Nothing moves and nothing is waited for.
    private func rest() {
        // No next step.
        alarm.cancel()
        // At no hour.
        nightAlarm.cancel()
        // Off the window, since nobody watches it.
        if stage.ground?.isWindow == true, let screen = home() {
            // No more looking.
            endRide()
            // On the floor at once.
            stage.enter(
                screen.floor, at: context.settings[PetSettings.place],
                behindWindows: context.settings[PetSettings.isBehind])
        }
        // Where it is.
        stage.freeze()
        // On the floor.
        stage.pose(surroundings.isNight || surroundings.isQuiet ? .sleep : .lie)
        // Clickable.
        stage.settle()
        // Not busy.
        isBusy = false
    }

    // MARK: What it does

    /// The next thing.
    func step() {
        // It may move, and isn't doing something already.
        guard isAwake, !isBusy else { return }
        // What's going on.
        surroundings = senses()
        // On a window, the next thing is always to get down.
        if stage.ground?.isWindow == true { return getDown() }
        // Decided.
        perform(PetMind.next(in: surroundings, using: &random))
    }

    /// Does something.
    /// - Parameter act: What.
    func perform(_ act: PetAct) {
        // What it's about.
        note(act.moment)
        // Each act.
        switch act {
        // On its feet.
        case .walk(let place):
            // Not too far.
            finish(act, after: stage.walk(to: near(place), speed: 1))
        // Down.
        case .rest:
            // It watches.
            stage.pose(.lie)
            // At once.
            finish(act, after: 0)
        // Asleep.
        case .nap:
            // Eyes closed.
            stage.pose(.sleep)
            // It breathes, unless nothing should move.
            finish(act, after: surroundings.isStill ? 0 : stage.show(.zed, times: 3))
        // Up.
        case .hop:
            // On its feet.
            stage.pose(.stand)
            // Once.
            finish(act, after: stage.hop())
        // Music.
        case .dance:
            // On its feet.
            stage.pose(.stand)
            // With notes.
            _ = stage.show(.note, times: 4)
            // Six beats.
            finish(act, after: stage.dance())
        // Heat.
        case .sweat:
            // Flat on the cool floor.
            stage.pose(.lie)
            // Drops.
            finish(act, after: stage.show(.drop, times: 3))
        // Cold.
        case .shiver:
            // Small.
            stage.pose(.lie)
            // Flakes.
            let length = stage.show(.flake, times: 2)
            // Shaking, unless nothing should move.
            if !surroundings.isStill { _ = stage.shiver() }
            // Both.
            finish(act, after: length)
        // To its corner.
        case .hide: hide()
        // Until morning.
        case .sleep:
            // Eyes closed.
            stage.pose(.sleep)
            // It breathes a few times, then it's still.
            finish(act, after: surroundings.isStill ? 0 : stage.show(.zed, times: 3))
        // Up.
        case .ride: climb()
        // Away.
        case .visit: visit()
        }
    }

    /// A place that isn't too far from here.
    private func near(_ place: Double) -> Double {
        // The ground.
        guard let width = stage.ground?.width, width > 0 else { return place }
        // As a part of it.
        let most = Double(Self.longestWalk / width)
        // At most that far.
        return min(max(place, stage.place - most), stage.place + most)
    }

    /// Goes to the closer corner and sleeps there until the quiet is over.
    private func hide() {
        // The closer one.
        let corner = stage.place < 0.5 ? 0.0 : 1.0
        // Already there, or it may not move.
        let length =
            surroundings.isStill || surroundings.isPinned ? 0 : stage.walk(to: corner, speed: 1.2)
        // On its way.
        isBusy = true
        // Then it lies down.
        after(length) { [weak self] in
            // Eyes closed.
            self?.stage.pose(.sleep)
            // Until something changes.
            self?.finish(.hide, after: 0)
        }
    }

    /// Runs something once a movement is over.
    /// - Parameters:
    ///   - length: How long the movement takes.
    ///   - next: What follows.
    private func after(_ length: TimeInterval, _ next: @escaping @MainActor () -> Void) {
        // At once.
        guard length > 0 else { return next() }
        // In time.
        alarm.arm(at: .now + .seconds(length), tolerance: .milliseconds(50)) { next() }
    }

    /// Waits for the end of an act, then for the end of the break after it.
    /// - Parameters:
    ///   - act: What it does.
    ///   - length: How long it takes.
    private func finish(_ act: PetAct, after length: TimeInterval) {
        // In the middle of it.
        isBusy = true
        // Then.
        after(length) { [weak self] in
            // Still there.
            guard let self else { return }
            // Done.
            isBusy = false
            // After a walk it stands still, and after a jump too.
            stage.settle()
            // Here.
            remember()
            // Something came up meanwhile.
            guard senses() == surroundings else {
                // Looked at.
                surroundings = senses()
                // Soon.
                return alarm.arm(at: .now + .milliseconds(400)) { [weak self] in self?.step() }
            }
            // After a page of the guide it soon goes on.
            let usual =
                isShowingGuide
                ? 6 : PetMind.pause(after: act, pace: context.settings[PetSettings.pace].factor, using: &random)
            // Shown.
            isShowingGuide = false
            // How long nothing happens, or until something changes.
            guard let pause = usual else { return }
            // Then the next thing. Nobody notices if it's a few seconds late.
            alarm.arm(at: .now + .seconds(pause), tolerance: .seconds(pause * 0.2)) { [weak self] in self?.step() }
        }
    }

    /// Shows joy about something, whatever it was doing.
    /// - Parameters:
    ///   - moment: What it's about.
    ///   - effect: What appears next to it.
    private func celebrate(_ moment: PetMoment, with effect: PetEffect) {
        // Somebody can see it.
        guard isAwake else { return }
        // What it's about.
        note(moment)
        // It gets up.
        stage.freeze()
        // On its feet.
        stage.pose(.stand)
        // With something next to it.
        let length = stage.show(effect, times: 1)
        // A jump, unless nothing should move.
        if !surroundings.isStill { _ = stage.hop() }
        // Then it goes on.
        finish(.hop, after: length)
    }

    /// Remembers what it's doing, and fills in the guide.
    /// - Parameter moment: What it's about.
    private func note(_ moment: PetMoment) {
        // For its views.
        model.moment = moment
        // For the pointer that rests on it.
        stage.explain("\(model.book.pet.name): \(moment.explanation)")
        // A new page.
        guard !model.book.seen.contains(moment) else { return }
        // Filled in.
        model.book.seen.insert(moment)
        // Kept.
        save()
    }

    // MARK: Windows and displays

    /// Climbs onto the front window.
    private func climb() {
        // Where it is now.
        guard let screen = home(), let main = screens().first else { return finish(.rest, after: 0) }
        // Looking.
        isBusy = true
        // As macOS measures windows: from the top left corner of the main display.
        let bounds = CGRect(
            x: screen.frame.minX, y: main.frame.height - screen.frame.maxY, width: screen.frame.width,
            height: screen.frame.height)
        // Asked away from the main thread.
        rideCheck = Task { [weak self, windows] in
            // The front one.
            let top = await windows.top(in: bounds)
            // Something else happened meanwhile.
            guard !Task.isCancelled, let self, isBusy, isAwake else { return }
            // With room for a pet.
            guard let top,
                let perch = screen.perch(
                    id: top.id, frame: top.frame, mainHeight: main.frame.height, petHeight: stage.petWidth * 1.4)
            else { return finish(.rest, after: 0) }
            // Found; the next looks are about where it goes.
            rideCheck = nil
            // Up.
            let length = stage.leap(to: perch, at: Double.random(in: 0.3...0.7, using: &random))
            // Followed.
            followWindow(top.id, screen: screen, mainHeight: main.frame.height)
            // It stays for a while.
            finish(.ride, after: length)
        }
    }

    /// Follows a window while it's dragged, and notices when it's closed.
    private func followWindow(_ id: CGWindowID, screen: PetScreen, mainHeight: CGFloat) {
        // Pointer events of other apps. macOS sends them without a permission.
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] _ in
            // On the main thread, like every monitor.
            MainActor.assumeIsolated { self?.checkWindow(id, screen: screen, mainHeight: mainHeight) }
        }
        // Until it gets down.
        rideTokens = [
            context.resources.track(.observer) {
                // No more events.
                if let monitor { NSEvent.removeMonitor(monitor) }
            },
            // A window can also go away without the pointer. A ride is short, so a look now and then is fine.
            context.resources.repeating(every: 3) { [weak self] in
                // Still there?
                self?.checkWindow(id, screen: screen, mainHeight: mainHeight)
            },
        ]
    }

    /// Looks where the window is, one look at a time.
    func checkWindow(_ id: CGWindowID, screen: PetScreen, mainHeight: CGFloat) {
        // It's on that window.
        guard stage.ground?.kind == .window(id) else { return }
        // One look is enough, but the last movement counts.
        guard rideCheck == nil else {
            needsAnotherLook = true
            return
        }
        // Asked away from the main thread.
        rideCheck = Task { [weak self, windows] in
            // Now.
            let frame = await windows.frame(of: id)
            // Down already.
            guard !Task.isCancelled, let self, stage.ground?.kind == .window(id) else { return }
            // The next look may come.
            rideCheck = nil
            // Still a good place.
            guard let frame,
                let perch = screen.perch(
                    id: id, frame: frame, mainHeight: mainHeight, petHeight: stage.petWidth * 1.4)
            else { return getDown() }
            // It moved.
            if perch != stage.ground { stage.shift(to: perch) }
            // And perhaps again.
            guard needsAnotherLook else { return }
            // Once more.
            needsAnotherLook = false
            // Now.
            checkWindow(id, screen: screen, mainHeight: mainHeight)
        }
    }

    /// Stops following a window.
    private func endRide() {
        // No more looks.
        rideCheck?.cancel()
        // Forgotten.
        (rideCheck, needsAnotherLook) = (nil, false)
        // No more events.
        for token in rideTokens { context.resources.release(token) }
        // Forgotten.
        rideTokens = []
    }

    /// Jumps from a window to the floor.
    private func getDown() {
        // It's up there.
        guard stage.ground?.isWindow == true, let screen = home() else { return }
        // No longer followed.
        endRide()
        // Right below.
        let place = min(max(stageX(on: screen), 0.03), 0.97)
        // Down.
        finish(.hop, after: stage.leap(to: screen.floor, at: place))
    }

    /// Where on the floor the pet would land, from 0 to 1.
    private func stageX(on screen: PetScreen) -> Double {
        // The ground it's on.
        guard let ground = stage.ground, screen.floor.width > 0 else { return 0.5 }
        // Its middle.
        let middle = ground.x + ground.width * stage.place
        // As a part of the floor.
        return Double((middle - screen.floor.x) / screen.floor.width)
    }

    /// Walks over to another display.
    private func visit() {
        // From here.
        guard let here = home() else { return finish(.rest, after: 0) }
        // To any other.
        guard let there = screens().filter({ $0.id != here.id }).randomElement(using: &random) else {
            // There's none.
            return finish(.rest, after: 0)
        }
        // On which side it is.
        let isRight = there.frame.midX >= here.frame.midX
        // On its way.
        isBusy = true
        // To the edge first.
        after(stage.walk(to: isRight ? 1 : 0, speed: 1.3)) { [weak self] in
            // Still there.
            guard let self else { return }
            // In from the other side.
            let length = stage.leap(to: there.floor, at: isRight ? 0 : 1)
            // That's home now.
            remember()
            // A few steps in.
            after(length) { [weak self] in
                // Still there.
                guard let self else { return }
                // Not too far.
                finish(.visit, after: stage.walk(to: near(isRight ? 0.3 : 0.7), speed: 1))
            }
        }
    }

    // MARK: What the user does

    /// Somebody clicked the pet.
    func petWasPatted() {
        // A pat.
        care(.pat)
    }

    /// Somebody carried it somewhere.
    func petWasDropped(at point: CGPoint) {
        // Not on a window any more.
        endRide()
        // All displays.
        let screens = screens()
        // The one under the pointer, or where it was.
        guard let screen = screens.first(where: { $0.frame.contains(point) }) ?? home() else { return }
        // On the floor there.
        let place = Double((point.x - screen.floor.x) / max(screen.floor.width, 1))
        // Landed.
        finish(.hop, after: stage.leap(to: screen.floor, at: place))
        // That's home now.
        remember()
    }

    /// Something covers it, or doesn't any more.
    func petVisibilityChanged() {
        // It may move or not.
        updateAwake()
    }

    /// Takes care of the pet.
    /// - Parameter care: How.
    func care(_ care: PetCare) {
        // It learns from it.
        let isNewLevel = model.book.pet.receive(care, on: Self.day(now()))
        // For the room.
        (model.lastCare, model.cheers) = (care, model.cheers + 1)
        // Kept.
        save()
        // On the screen.
        switch care {
        // A heart.
        case .pat: celebrate(.pat, with: .heart)
        // A bowl.
        case .meal: celebrate(.meal, with: .bowl)
        // The ball.
        case .game: play()
        }
        // Also when nobody sees it.
        if !isAwake { note(care == .pat ? .pat : care == .meal ? .meal : .game) }
        // Grown.
        guard isNewLevel else { return }
        // Its name.
        let name = model.book.pet.name
        // Its level.
        let level = model.book.pet.level
        // Said in the island.
        context.showPopup(
            IslandPopup(
                systemImage: "pawprint.fill",
                title: String(localized: "\(name) reached level \(level)", bundle: .module), duration: 3))
    }

    /// Shows a page of the guide on the screen. The pet learns nothing from it.
    /// - Parameter moment: The page.
    func show(_ moment: PetMoment) {
        // Somebody can see it.
        guard isAwake else { return }
        // Up on a window it comes down first.
        if stage.ground?.isWindow == true { return getDown() }
        // No more looking for a window.
        endRide()
        // Whatever it was doing.
        stage.freeze()
        // It goes on soon.
        isShowingGuide = true
        // Each page.
        switch moment {
        // To the side with more room.
        case .stroll: perform(.walk(to: stage.place < 0.5 ? 0.9 : 0.1))
        // Down.
        case .rest: perform(.rest)
        // Asleep.
        case .nap: perform(.nap)
        // A heart.
        case .pat, .greeting: celebrate(moment, with: .heart)
        // A bowl.
        case .meal: celebrate(.meal, with: .bowl)
        // The ball.
        case .game: play()
        // Music.
        case .music: perform(.dance)
        // Heat.
        case .heat: perform(.sweat)
        // Cold.
        case .lowBattery: perform(.shiver)
        // Power.
        case .charger: celebrate(.charger, with: .spark)
        // Quiet.
        case .quiet: perform(.hide)
        // Night.
        case .night: perform(.sleep)
        // Up, if it may.
        case .ride: perform(surroundings.canRide ? .ride : .hop)
        // Away, if it may.
        case .visit: perform(surroundings.canVisit ? .visit : .hop)
        }
    }

    /// Runs after its ball and back.
    private func play() {
        // Somebody can see it.
        guard isAwake else { return }
        // What it's about.
        note(.game)
        // Nothing else.
        stage.freeze()
        // The ball.
        let length = stage.show(.ball, times: 1)
        // It may not run.
        guard !surroundings.isStill, stage.ground?.isWindow != true else { return finish(.hop, after: length) }
        // Where it was.
        let start = stage.place
        // To the side with more room.
        let goal = near(start < 0.5 ? start + 0.2 : start - 0.2)
        // On its way.
        isBusy = true
        // There.
        after(stage.walk(to: goal, speed: 2.6)) { [weak self] in
            // Still there.
            guard let self else { return }
            // Got it.
            after(stage.hop()) { [weak self] in
                // Still there.
                guard let self else { return }
                // And back.
                finish(.walk(to: start), after: stage.walk(to: start, speed: 2))
            }
        }
    }

    /// The day as the pet counts it.
    /// - Parameter date: The moment.
    static func day(_ date: Date) -> String {
        // In the user's time zone.
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        // Year, month, day.
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Changes something about the pets, keeps it and shows it.
    /// - Parameter change: The change.
    func edit(_ change: (inout PetBook) -> Void) {
        // Changed.
        change(&model.book)
        // Kept.
        save()
        // Shown.
        if stage.ground != nil { dress() }
    }

    /// Lets another pet out.
    /// - Parameter species: Its kind.
    func choose(_ species: PetSpecies) {
        // Adopted the first time.
        edit { $0.choose(species, date: now()) }
    }

    /// Whether the pet is out on the screen.
    var isOut: Bool {
        // A setting.
        get { context.settings[PetSettings.isOut] }
        // The stage follows it.
        set { context.settings[PetSettings.isOut] = newValue }
    }

    /// Keeps the pets.
    private func save() {
        // A short file.
        do {
            // The whole book.
            try file.save(model.book)
        } catch {
            // It's there until the app quits.
            context.logger.error("desktop pet not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Menus and backups

    /// The commands of the palette.
    private func commands() -> [IslandCommand] {
        // Its name.
        let name = model.book.pet.name
        // Whether it's out.
        let isOut = context.settings[PetSettings.isOut]
        // Three.
        return [
            IslandCommand(
                id: "desktopPet.feed", title: String(localized: "Feed \(name)", bundle: .module),
                systemImage: "fork.knife", keywords: ["pet", "food"]
            ) { [weak self] in self?.care(.meal) },
            IslandCommand(
                id: "desktopPet.play", title: String(localized: "Play with \(name)", bundle: .module),
                systemImage: "tennisball", keywords: ["pet", "ball"]
            ) { [weak self] in self?.care(.game) },
            IslandCommand(
                id: "desktopPet.out",
                title: isOut
                    ? String(localized: "Send \(name) Home", bundle: .module)
                    : String(localized: "Let \(name) Out", bundle: .module),
                systemImage: isOut ? "house" : "pawprint", keywords: ["pet", "hide", "show"]
            ) { [context] in context.settings[PetSettings.isOut].toggle() },
        ]
    }

    /// The menu of a right-click on the pet.
    func petMenu() -> NSMenu {
        // Empty.
        let menu = NSMenu()
        // Its name on top.
        menu.addItem(.sectionHeader(title: model.book.pet.name))
        // Food.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Feed", bundle: .module)) { [weak self] in self?.care(.meal) })
        // The ball.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Play", bundle: .module)) { [weak self] in self?.care(.game) })
        // Its room.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Open Its Room", bundle: .module)) { [context] in
                // In the island.
                context.openTab(Self.tabID)
            })
        // Apart.
        menu.addItem(.separator())
        // Where it is.
        let stay = ClosureMenuItem(
            title: String(localized: "Stay Here", bundle: .module), isOn: context.settings[PetSettings.isPinned]
        ) { [context] in
            // Turned around.
            context.settings[PetSettings.isPinned].toggle()
        }
        // Added.
        menu.addItem(stay)
        // Away.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Send Home", bundle: .module)) { [context] in
                // The room stays open.
                context.settings[PetSettings.isOut] = false
            })
        // Done.
        return menu
    }

    /// Saves all pets to a file the user chooses.
    func backUp() {
        // A save panel.
        let panel = NSSavePanel()
        // A name.
        panel.nameFieldStringValue = String(localized: "Pets", bundle: .module) + ".json"
        // Its format.
        panel.allowedContentTypes = [.json]
        // To the front; this app has no Dock icon.
        NSApp.activate()
        // When the user is done.
        panel.begin { [weak self] response in
            // On the main thread, like every panel.
            MainActor.assumeIsolated {
                // Chosen.
                if response == .OK, let url = panel.url { self?.write(to: url) }
            }
        }
    }

    /// Writes the backup and says how it went.
    /// - Parameter url: Where to.
    private func write(to url: URL) {
        // The whole file or none of it.
        let isWritten = (try? model.book.backup().write(to: url, options: .atomic)) != nil
        // Said.
        say(
            isWritten
                ? String(localized: "Pets saved", bundle: .module)
                : String(localized: "The file couldn't be written", bundle: .module))
    }

    /// Brings all pets back from a file the user chooses.
    func restore() {
        // An open panel.
        let panel = NSOpenPanel()
        // Its format.
        panel.allowedContentTypes = [.json]
        // What happens.
        panel.message = String(localized: "The pets in this file replace the ones you have now.", bundle: .module)
        // To the front.
        NSApp.activate()
        // When the user is done.
        panel.begin { [weak self] response in
            // On the main thread, like every panel.
            MainActor.assumeIsolated {
                // Chosen.
                if response == .OK, let url = panel.url { self?.read(from: url) }
            }
        }
    }

    /// Reads a backup and says how it went.
    /// - Parameter url: The file.
    private func read(from url: URL) {
        // Its content, if it's one of ours.
        let isRestored = (try? Data(contentsOf: url)).map(restore(from:)) ?? false
        // Said.
        say(
            isRestored
                ? String(localized: "Welcome back, \(model.book.pet.name)", bundle: .module)
                : String(localized: "That isn't a pet backup", bundle: .module))
    }

    /// Brings all pets back.
    /// - Parameter data: The backup.
    /// - Returns: Whether it was one.
    func restore(from data: Data) -> Bool {
        // One of ours.
        guard let book = PetBook.backup(from: data) else { return false }
        // All of it.
        edit { $0 = book }
        // Done.
        return true
    }

    /// Says something in the island, as an answer to the user.
    private func say(_ text: String) {
        // Short.
        context.showPopup(IslandPopup(systemImage: "pawprint.fill", title: text, duration: 2.5))
    }
}
