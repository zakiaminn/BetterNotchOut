// AppKit brings in the notification centers.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge provides the motion sensor and the trackpad.
import SystemBridge
// The lock the sensors' threads and the main actor share.
import os

/// The settings for knocking (INP-09).
enum KnockSettings {
    /// Whether knocks on the chassis count.
    static let usesChassis = SettingKey<Bool>("knock.chassis", default: true)
    /// Whether taps on the trackpad count.
    static let usesTrackpad = SettingKey<Bool>("knock.trackpad", default: true)
    /// Whether taps of a modifier key count.
    static let usesModifier = SettingKey<Bool>("knock.modifier", default: false)
    /// How light a knock on the chassis may be, from 0 to 1.
    static let sensitivity = SettingKey<Double>("knock.sensitivity", default: 0.5)
    /// How many fingers tap the trackpad. Four, because macOS uses two and three itself.
    static let fingers = SettingKey<Int>("knock.fingers", default: 4)
    /// The modifier key, as a `KnockKey` raw value.
    static let modifier = SettingKey<String>("knock.modifierKey", default: KnockKey.rightOption.rawValue)
    /// What one knock does, as a saved command.
    static let single = SettingKey<String>("knock.action.1", default: "")
    /// What two do.
    static let double = SettingKey<String>("knock.action.2", default: "")
    /// What three do.
    static let triple = SettingKey<String>("knock.action.3", default: "")

    /// The actions, by count.
    static let actions = [single, double, triple]
}

/// What knocking needs from the outside world.
struct KnockEnvironment {
    /// The motion sensor.
    var motion: any MotionSensing
    /// The trackpad's fingers.
    var touches: any TouchSourcing
    /// The event tap.
    var tapCenter: EventTapCenter
    /// The time, in seconds since the Mac started.
    var now: @Sendable () -> TimeInterval
    /// How long ago something was typed (or, for the chassis, clicked).
    var quiet: @MainActor (KnockSource) -> TimeInterval
    /// Waits.
    var pause: @Sendable (TimeInterval) async -> Void

    /// The real world.
    @MainActor static var live: KnockEnvironment {
        // The real sensors, clock and keyboard.
        KnockEnvironment(
            motion: MotionBridge.shared, touches: MultitouchBridge.shared.client(), tapCenter: .shared,
            now: { ProcessInfo.processInfo.systemUptime }, quiet: { secondsSinceInput($0) },
            pause: { try? await Task.sleep(for: .seconds($0)) })
    }

    /// How long ago the last input that could be mistaken for a knock happened. Needs no permission:
    /// macOS tells every app when, just not what.
    /// - Parameter source: Where the knock came from.
    static func secondsSinceInput(_ source: KnockSource) -> TimeInterval {
        // Keys, and for the chassis everything else that shakes it.
        let kinds: [CGEventType] =
            source == .chassis
            ? [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel]
            : [.keyDown]
        // The most recent of them.
        return kinds.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
    }
}

/// Runs an action when the Mac is knocked on, the trackpad is tapped with several fingers, or a
/// modifier key is tapped: one, two or three times (INP-09).
@MainActor
final class KnockFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "knock"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Knock", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Knock on your Mac, tap the trackpad or tap a key to run an action.", bundle: .texts)
    }

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: KnockEnvironment
    /// What Settings shows.
    private let meter: KnockMeter
    /// Finds knocks on the sensor's thread.
    private let chassis = OSAllocatedUnfairLock(initialState: ChassisDetector(threshold: 1))
    /// Finds taps on the trackpad's thread.
    private let trackpad = OSAllocatedUnfairLock(initialState: TrackpadTapDetector(fingers: 4))
    /// Finds key taps on the tap's thread.
    private let modifier = OSAllocatedUnfairLock(initialState: ModifierTapDetector(key: .rightOption))
    /// Knocks that belong together.
    private var counter = KnockCounter()
    /// Waits for the next knock.
    private(set) var pending: Task<Void, Never>?
    /// Feeds the meter while it's looked at.
    private var metering: Task<Void, Never>?
    /// Sensors being turned on and off, one change after another.
    private(set) var work: Task<Void, Never>?
    /// Open while Input Monitoring is granted.
    private var gate: PermissionGate?
    /// The key subscription, while a modifier is used.
    private var tapToken: ResourceLedger.Token?
    /// Whether it runs at all.
    private var isActive = false
    /// Whether the screen is locked: knocks mustn't do anything then.
    private var isLocked = false
    /// Whether the displays are asleep.
    private var isAsleep = false
    /// Whether each sensor runs.
    private(set) var running: Set<KnockSource> = []

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real everything.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    ///   - meter: What Settings shows.
    init(context: FeatureContext, environment: KnockEnvironment, meter: KnockMeter = .shared) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
        // The meter.
        self.meter = meter
    }

    /// Starts the sensors that are turned on.
    func start() async throws {
        // On.
        isActive = true
        // Which sensors.
        for key in [KnockSettings.usesChassis, KnockSettings.usesTrackpad, KnockSettings.usesModifier] {
            // Started or stopped when it changes.
            context.onSettingChange(key) { [weak self] _ in self?.update() }
        }
        // Without an action nothing needs to be felt.
        for key in KnockSettings.actions { context.onSettingChange(key) { [weak self] _ in self?.update() } }
        // The rules.
        context.onSettingChange(KnockSettings.sensitivity) { [weak self] _ in self?.updateRules() }
        // Fingers.
        context.onSettingChange(KnockSettings.fingers) { [weak self] _ in self?.updateRules() }
        // The key.
        context.onSettingChange(KnockSettings.modifier) { [weak self] _ in self?.updateRules() }
        // Not while locked or asleep.
        observePauses()
        // Calibrating needs the sensor even without an action.
        meter.watchingChanged = { [weak self] in self?.update() }
        // As set now.
        updateRules()
        // Keys need a permission.
        gate = context.whileGranted(
            [.inputMonitoring],
            begin: { [weak self] in
                // Maybe start listening.
                self?.update()
                // Released by hand.
                return []
            }, end: { [weak self] in self?.update() })
        // Started, before this returns.
        update()
        // The sensors.
        await work?.value
        // Noted.
        context.logger.info("knock started")
    }

    /// Stops every sensor.
    func stop() async {
        // Off.
        isActive = false
        // Nobody to tell.
        meter.watchingChanged = nil
        // Stopped.
        update()
        // Really.
        await work?.value
        // No action any more.
        pending?.cancel()
        // Forgotten.
        pending = nil
        // Closed.
        gate = nil
        // The observers.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("knock stopped")
    }

    /// Watches for the screen locking and the displays sleeping.
    private func observePauses() {
        // Announced to every app.
        let distributed = DistributedNotificationCenter.default()
        // Locked.
        context.resources.observe(Notification.Name("com.apple.screenIsLocked"), in: distributed) { [weak self] in
            // Nothing may run.
            self?.pauseChanged(isLocked: true)
        }
        // Unlocked.
        context.resources.observe(Notification.Name("com.apple.screenIsUnlocked"), in: distributed) { [weak self] in
            // Again.
            self?.pauseChanged(isLocked: false)
        }
        // The displays.
        let workspace = NSWorkspace.shared.notificationCenter
        // Asleep.
        context.resources.observe(NSWorkspace.screensDidSleepNotification, in: workspace) { [weak self] in
            // Nobody is there.
            self?.pauseChanged(isAsleep: true)
        }
        // Awake.
        context.resources.observe(NSWorkspace.screensDidWakeNotification, in: workspace) { [weak self] in
            // Again.
            self?.pauseChanged(isAsleep: false)
        }
    }

    /// The screen was locked or unlocked, or fell asleep or woke up.
    /// - Parameters:
    ///   - isLocked: Whether it's locked; nil when that didn't change.
    ///   - isAsleep: Whether it sleeps; nil when that didn't change.
    func pauseChanged(isLocked: Bool? = nil, isAsleep: Bool? = nil) {
        // Kept.
        self.isLocked = isLocked ?? self.isLocked
        // Kept.
        self.isAsleep = isAsleep ?? self.isAsleep
        // Started or stopped.
        update()
    }

    /// Hands the settings to the detectors.
    private func updateRules() {
        // As set.
        let settings = context.settings
        // How strong.
        let threshold = ChassisDetector.threshold(sensitivity: settings.value(KnockSettings.sensitivity))
        // For the sensor's thread.
        chassis.withLock { $0.threshold = threshold }
        // How many fingers.
        let fingers = settings.value(KnockSettings.fingers)
        // For the trackpad's thread.
        trackpad.withLock { $0 = TrackpadTapDetector(fingers: fingers) }
        // Which key.
        let key = KnockKey(rawValue: settings.value(KnockSettings.modifier)) ?? .rightOption
        // For the tap's thread.
        modifier.withLock { $0 = ModifierTapDetector(key: key) }
    }

    /// The action of each count: the saved command, or nil.
    /// - Parameter count: How many knocks.
    func action(for count: Int) -> SavedCommand? {
        // One to three.
        guard KnockSettings.actions.indices.contains(count - 1) else { return nil }
        // The command saved there.
        return StoredList.decode(SavedCommand.self, from: context.settings.value(KnockSettings.actions[count - 1]))?
            .first
    }

    /// The highest count with an action; 0 when there's none.
    private var highestAction: Int {
        // From three down.
        (1...KnockCounter.most).last { action(for: $0) != nil } ?? 0
    }

    /// The sensors that should run now.
    private var wanted: Set<KnockSource> {
        // Off, locked or asleep.
        guard isActive, !isLocked, !isAsleep else { return [] }
        // Nothing to do, and nobody calibrating.
        guard highestAction > 0 || meter.isWatched else { return [] }
        // As set.
        let settings = context.settings
        // Each one.
        var sources: Set<KnockSource> = []
        // The chassis.
        if settings.value(KnockSettings.usesChassis) { sources.insert(.chassis) }
        // The trackpad.
        if settings.value(KnockSettings.usesTrackpad) { sources.insert(.trackpad) }
        // A key, with the permission.
        if settings.value(KnockSettings.usesModifier), gate?.isOpen == true { sources.insert(.modifier) }
        // These.
        return sources
    }

    /// Starts and stops sensors to match the settings.
    private func update() {
        // After what's still happening.
        let previous = work
        // In order, so a sensor never starts after it was stopped.
        work = Task { [weak self] in
            // The last change.
            await previous?.value
            // This one, with what's wanted by then.
            await self?.applyWanted()
        }
    }

    /// Starts and stops sensors.
    private func applyWanted() async {
        // As of now.
        let wanted = wanted
        // Each sensor.
        for source in KnockSource.allCases where wanted.contains(source) != running.contains(source) {
            // On.
            if wanted.contains(source) {
                // If it works.
                if await begin(source) { running.insert(source) }
            } else {
                // Off.
                await end(source)
                // Gone.
                running.remove(source)
            }
        }
        // For Settings.
        meter.isRunning = running.contains(.chassis)
        // Fed while it's looked at.
        updateMetering()
    }

    /// Starts a sensor.
    /// - Parameter source: Which.
    /// - Returns: Whether it started.
    private func begin(_ source: KnockSource) async -> Bool {
        // The clock, for the sensors' threads.
        let now = environment.now
        // By kind.
        switch source {
        // The chassis.
        case .chassis:
            // For the sensor's thread.
            let detector = chassis
            // Each sample.
            let started = await environment.motion.start { [weak self] sample in
                // Usually nothing.
                guard let time = detector.withLock({ $0.feed(sample) }) else { return }
                // A knock.
                Task { @MainActor [weak self] in self?.heard(.chassis, at: time) }
            }
            // Why not, for Settings.
            meter.availability = started ? .available : await environment.motion.availability()
            // Started or not.
            return started
        // The trackpad.
        case .trackpad:
            // For the trackpad's thread.
            let detector = trackpad
            // Each frame.
            return await environment.touches.start { [weak self] touches in
                // Now.
                let time = now()
                // Usually nothing.
                guard detector.withLock({ $0.feed(touches, at: time) }) else { return }
                // A tap.
                Task { @MainActor [weak self] in self?.heard(.trackpad, at: time) }
            }
        // A key.
        case .modifier:
            // For the tap's thread.
            let detector = modifier
            // Keys and clicks, only listened to.
            tapToken = context.listen(
                to: TapEventMask.allKeys.union(.clicks), mode: .listen, center: environment.tapCenter
            ) { [weak self] event in
                // Now.
                let time = now()
                // Usually nothing.
                if detector.withLock({ $0.feed(event, at: time) }) {
                    // A tap.
                    Task { @MainActor [weak self] in self?.heard(.modifier, at: time) }
                }
                // Never changed.
                return .pass
            }
            // Listening.
            return true
        }
    }

    /// Stops a sensor.
    /// - Parameter source: Which.
    private func end(_ source: KnockSource) async {
        // By kind.
        switch source {
        // The chassis.
        case .chassis: await environment.motion.stop()
        // The trackpad.
        case .trackpad: await environment.touches.stop()
        // The key.
        case .modifier:
            // Not listening any more.
            if let tapToken { context.resources.release(tapToken) }
            // Gone.
            tapToken = nil
        }
    }

    /// Feeds the meter while somebody looks at it and the sensor runs.
    private func updateMetering() {
        // Not needed.
        guard meter.isWatched, running.contains(.chassis) else {
            // Stopped.
            metering?.cancel()
            // Gone.
            metering = nil
            // Empty.
            meter.level = 0
            return
        }
        // Already.
        guard metering == nil else { return }
        // Used by the loop.
        let (detector, meter) = (chassis, meter)
        // Fifteen times a second.
        metering = Task {
            // Until stopped.
            while !Task.isCancelled {
                // The strongest since last time.
                meter.show(strength: detector.withLock { $0.takeStrongest() })
                // A moment.
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
    }

    /// Counts a knock, and acts once no more can follow.
    /// - Parameters:
    ///   - source: Where it came from.
    ///   - time: When.
    func heard(_ source: KnockSource, at time: TimeInterval) {
        // Stopped or locked meanwhile.
        guard isActive, !isLocked else { return }
        // All three while calibrating, so the meter can show the count.
        let highest = meter.isWatched ? KnockCounter.most : highestAction
        // One more.
        let wait = counter.add(source, at: time, highest: highest)
        // A new wait.
        pending?.cancel()
        // Waits for the next.
        let pause = environment.pause
        // Then acts.
        pending = Task { [weak self] in
            // Maybe another comes.
            await pause(wait)
            // It did.
            guard !Task.isCancelled else { return }
            // That was it.
            await self?.finish()
        }
    }

    /// Runs the counted knocks' action.
    private func finish() async {
        // Where from, to know what would have disturbed it.
        guard let source = counter.group?.source else { return }
        // Typing, or too many.
        guard let knock = counter.finish(at: environment.now(), quiet: environment.quiet(source)) else { return }
        // For Settings.
        meter.lastKnock = knock
        // While calibrating, knocking on the settings page only moves the meter.
        guard !meter.isWatched, let command = action(for: knock.count) else { return }
        // Run.
        guard await !context.commands.run(id: command.id) else { return }
        // Its app or feature is gone.
        context.showPopup(
            IslandPopup(
                systemImage: "hand.tap", title: String(localized: "\(command.title) isn't available", bundle: .texts)))
    }
}
