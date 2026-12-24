// CoreGraphics provides event types and flags.
import CoreGraphics
// Foundation provides UserDefaults and the maths.
import Foundation
// NotchKit provides the context and commands.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the sensor doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Knock

/// Knocks on the chassis, the trackpad and a key. No sensor is ever read.
@MainActor
@Suite("Knock", .serialized)
struct KnockTests {
    /// Random numbers that are the same every time.
    private struct Dice: RandomNumberGenerator {
        /// The state.
        var state: UInt64

        /// The next number (SplitMix64).
        mutating func next() -> UInt64 {
            // A fixed step.
            state &+= 0x9E37_79B9_7F4A_7C15
            // Mixed.
            var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
            // Again.
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            // Done.
            return mixed ^ (mixed >> 31)
        }
    }

    /// A push: the chassis rings at 60 Hz and dies down.
    private struct Push {
        /// When.
        let time: TimeInterval
        /// How strong, in g.
        let strength: Double
        /// How quickly it dies down, as a time constant.
        var decay: TimeInterval = 0.012
    }

    /// Plays pushes into a detector, 200 samples a second.
    /// - Parameters:
    ///   - pushes: The pushes, by time.
    ///   - length: How long, in seconds.
    ///   - detector: The detector.
    ///   - dice: The sensor's noise.
    /// - Returns: When knocks were found.
    private nonisolated static func play(
        _ pushes: [Push], length: TimeInterval, into detector: inout ChassisDetector, dice: inout Dice
    ) -> [TimeInterval] {
        // Found.
        var knocks: [TimeInterval] = []
        // The first push that still rings.
        var first = 0
        // Every five milliseconds.
        for step in 0..<Int(length * 200) {
            // Now.
            let time = Double(step) / 200
            // Pushes that are over: after ten time constants nothing is left of them.
            while first < pushes.count, time - pushes[first].time > pushes[first].decay * 10 { first += 1 }
            // One g down, and the sensor's noise: up to two thousandths of a g either way.
            var z = -1 + (Double(dice.next() >> 11) / 0x1p53 - 0.5) * 0.004
            // Those ringing now, from the oldest.
            var ringing = first
            // Until the first that's still to come.
            while ringing < pushes.count, pushes[ringing].time <= time {
                // This one.
                let push = pushes[ringing]
                // Since it began.
                let age = time - push.time
                // Ringing.
                z += push.strength * exp(-age / push.decay) * cos(2 * .pi * 60 * age)
                // The next.
                ringing += 1
            }
            // One sample.
            if let knock = detector.feed(MotionSample(time: time, x: 0, y: 0, z: z)) { knocks.append(knock) }
        }
        // All of them.
        return knocks
    }

    /// Knocks are found one by one; shakes and light bumps aren't knocks.
    @Test func chassis() {
        // The usual sensitivity.
        var detector = ChassisDetector(threshold: ChassisDetector.threshold(sensitivity: 0.5))
        // Noise.
        var dice = Dice(state: 1)
        // Two quick knocks, then a bump that's too light.
        let pushes = [Push(time: 1, strength: 0.4), Push(time: 1.2, strength: 0.3), Push(time: 3, strength: 0.05)]
        // Played.
        let knocks = Self.play(pushes, length: 4, into: &detector, dice: &dice)
        // Two, right when they began.
        #expect(knocks.count == 2)
        // To within three samples.
        #expect(zip(knocks, [1, 1.2]).allSatisfy { abs($0 - $1) < 0.015 })
        // The meter saw the strongest, and starts over.
        let levels = [detector.takeStrongest(), detector.takeStrongest()]
        // Then nothing.
        #expect(levels[0] > 0.3 && levels[1] == 0)
        // Moved to another place: strong, but it goes on and on.
        let shake = [Push(time: 1, strength: 0.4, decay: 0.3)]
        // Not a knock.
        #expect(Self.play(shake, length: 3, into: &detector, dice: &dice).isEmpty)
        // Lighter knocks need a higher sensitivity.
        #expect(ChassisDetector.threshold(sensitivity: 1) < ChassisDetector.threshold(sensitivity: 0))
        // The same light bump.
        var sensitive = ChassisDetector(threshold: ChassisDetector.threshold(sensitivity: 0.95))
        // Now it's enough.
        #expect(
            Self.play([Push(time: 1, strength: 0.06)], length: 2, into: &sensitive, dice: &dice).count == 1)
    }

    /// An hour of heavy typing at the usual sensitivity: less than one false knock, though the
    /// chassis alone feels thousands. Off the main actor: it takes seconds, and other tests there
    /// measure time.
    @Test nonisolated func anHourOfTyping() async {
        // Repeatable.
        var dice = Dice(state: 8)
        // Keys pressed.
        var keys: [TimeInterval] = []
        // What the chassis feels.
        var pushes: [Push] = []
        // Now.
        var time = 2.0
        // One hour.
        while time < 3600 {
            // A few words.
            for _ in 0..<Int.random(in: 5...60, using: &dice) {
                // Five to ten keys a second.
                time += Double.random(in: 0.09...0.22, using: &dice)
                // Hard typing can be as strong as a knock.
                pushes.append(Push(time: time, strength: Double.random(in: 0.02...0.35, using: &dice)))
                // macOS hears of it a moment later.
                keys.append(time + 0.015)
            }
            // Hands come down on the palm rest before the next words.
            time += Double.random(in: 0.8...6, using: &dice)
            // A thump, shortly before typing goes on.
            pushes.append(Push(time: time, strength: Double.random(in: 0.02...0.2, using: &dice)))
        }
        // The usual sensitivity.
        var detector = ChassisDetector(threshold: ChassisDetector.threshold(sensitivity: 0.5))
        // What the sensor alone makes of it.
        let felt = Self.play(pushes, length: 3600, into: &detector, dice: &dice)
        // A lot, so this test means something.
        #expect(felt.count > 1000)
        // Counted as the feature does, with an action for two knocks.
        var counter = KnockCounter()
        // Knocks that would run something.
        var falseKnocks = 0
        // And those that would without asking when the last key was pressed.
        var unguarded = 0
        // The latest key so far.
        var nextKey = 0
        // Each one.
        for (index, knock) in felt.enumerated() {
            // Heard once it died down.
            let wait = counter.add(.chassis, at: knock, highest: 2)
            // When it would act.
            let end = knock + ChassisDetector.decay + wait
            // Another one comes first.
            if index + 1 < felt.count, felt[index + 1] + ChassisDetector.decay < end { continue }
            // Keys until then.
            while nextKey < keys.count, keys[nextKey] <= end { nextKey += 1 }
            // Since the last of them.
            let quiet = nextKey == 0 ? .infinity : end - keys[nextKey - 1]
            // The same group for somebody who doesn't ask.
            var careless = counter
            // Typing is full of double knocks.
            if careless.finish(at: end, quiet: .infinity)?.count == 2 { unguarded += 1 }
            // Only two knocks do something.
            if counter.finish(at: end, quiet: quiet)?.count == 2 { falseKnocks += 1 }
        }
        // Less than one an hour.
        #expect(falseKnocks < 1 && unguarded > 10)
    }

    /// Groups of knocks, and typing around them.
    @Test func counting() {
        // Nothing yet.
        var counter = KnockCounter()
        // One, and two may follow.
        #expect(counter.add(.chassis, at: 10, highest: 2) == KnockCounter.gap)
        // Two: only the late key is waited for.
        #expect(counter.add(.chassis, at: 10.3, highest: 2) == KnockCounter.settle)
        // Nothing typed for long.
        #expect(counter.finish(at: 10.5, quiet: 60).map { $0.count } == 2)
        // Nothing left.
        #expect(counter.finish(at: 11, quiet: 60) == nil)
        // Another sensor, or a long pause, starts over.
        _ = counter.add(.chassis, at: 20, highest: 3)
        // The trackpad.
        _ = counter.add(.trackpad, at: 20.1, highest: 3)
        // Too late.
        _ = counter.add(.trackpad, at: 21, highest: 3)
        // One.
        #expect(counter.finish(at: 21.5, quiet: 60).map { $0.count } == 1)
        // A key right before, and one right after.
        for quiet in [0.7, 0.02] {
            // One knock.
            _ = counter.add(.chassis, at: 30, highest: 1)
            // Typing.
            #expect(counter.finish(at: 30.2, quiet: quiet) == nil)
        }
        // Drumming isn't knocking.
        for step in 0..<5 { _ = counter.add(.chassis, at: 40 + Double(step) * 0.2, highest: 3) }
        // Too many.
        #expect(counter.finish(at: 41, quiet: 60) == nil)
    }

    /// Only short, still touches with the right number of fingers are taps.
    @Test func trackpad() {
        // Four fingers.
        var detector = TrackpadTapDetector(fingers: 4)
        // Fingers at a place.
        let fingers = { (count: Int, x: Float) in
            (0..<count).map { TouchPoint(id: Int32($0), x: x + Float($0) * 0.1, y: 0.5) }
        }
        // One frame.
        let feed = { (touches: [TouchPoint], time: TimeInterval) in detector.feed(touches, at: time) }
        // Landing one after another.
        #expect(!feed(fingers(2, 0.2), 1) && !feed(fingers(4, 0.2), 1.02))
        // Lifting.
        #expect(!feed(fingers(1, 0.2), 1.1) && feed([], 1.15))
        // Three fingers.
        #expect(!feed(fingers(3, 0.2), 2) && !feed([], 2.1))
        // Resting.
        #expect(!feed(fingers(4, 0.2), 3) && !feed([], 3.6))
        // Swiping.
        #expect(!feed(fingers(4, 0.2), 4) && !feed(fingers(4, 0.35), 4.1))
        // Not a tap.
        #expect(!feed([], 4.15))
        // A clean one right after.
        #expect(!feed(fingers(4, 0.2), 5) && feed([], 5.1))
    }

    /// Only the chosen key, alone and short, is a tap.
    @Test func modifierKey() {
        // Right ⌥.
        var detector = ModifierTapDetector(key: .rightOption)
        // A modifier event.
        let flags = { (code: Int64, flags: CGEventFlags) in
            TapEvent(type: .flagsChanged, keyCode: code, flags: flags)
        }
        // One event.
        let feed = { (event: TapEvent, time: TimeInterval) in detector.feed(event, at: time) }
        // Down and up.
        #expect(!feed(flags(61, .maskAlternate), 1) && feed(flags(61, []), 1.1))
        // The left one.
        #expect(!feed(flags(58, .maskAlternate), 2) && !feed(flags(58, []), 2.1))
        // Held.
        #expect(!feed(flags(61, .maskAlternate), 3) && !feed(flags(61, []), 3.5))
        // Used for a letter.
        _ = feed(flags(61, .maskAlternate), 4)
        // The letter.
        _ = feed(TapEvent(type: .keyDown, keyCode: 0), 4.05)
        // Not a tap.
        #expect(!feed(flags(61, []), 4.1))
        // With ⌘ held already.
        _ = feed(flags(61, [.maskAlternate, .maskCommand]), 5)
        // Not a tap.
        #expect(!feed(flags(61, .maskCommand), 5.1))
        // Caps Lock being on doesn't matter.
        _ = feed(flags(61, [.maskAlternate, .maskAlphaShift]), 6)
        // A tap.
        #expect(feed(flags(61, .maskAlphaShift), 6.1))
    }

    /// Everything a feature test needs.
    @MainActor
    private final class Setup {
        /// The sensor.
        let motion: MemoryMotionSensor
        /// The trackpad.
        let touches = MemoryTouchSource()
        /// The tap.
        let tap = EventTapCenter.detached()
        /// The permissions.
        let permissions = TestPermissions(granted: [])
        /// Popups shown.
        let popups = PopupRecorder()
        /// The meter.
        let meter = KnockMeter()
        /// Commands run.
        var ran: [String] = []
        /// How long ago something was typed.
        var quiet: TimeInterval = 3600

        /// Creates a setup.
        /// - Parameter sensor: Whether the sensor can be read.
        init(sensor: MotionAvailability = .available) {
            // The double.
            motion = MemoryMotionSensor(availability: sensor)
        }

        /// A started feature with an action for each count in the list.
        /// - Parameter counts: The counts.
        func start(actions counts: [Int]) async throws -> (KnockFeature, FeatureContext) {
            // Settings of its own.
            let context = FeatureContext(
                featureID: KnockFeature.id,
                settings: SettingsStore(defaults: MemoryDefaults()),
                permissions: await permissions.center(knowing: [.inputMonitoring]), tabs: TabRegistry(),
                activities: popups.center())
            // A command per count.
            let commands = (1...3).map { count in
                IslandCommand(id: "knock-\(count)", title: "Knock \(count)", systemImage: "bolt") { [weak self] in
                    // Noted.
                    self?.ran.append("knock-\(count)")
                }
            }
            // Offered, without the third: its app is gone.
            context.commands.add(CommandSource(id: "test") { Array(commands.prefix(2)) })
            // Saved.
            for count in counts {
                // As Settings saves it.
                context.settings[KnockSettings.actions[count - 1]] = StoredList.encode([
                    SavedCommand(commands[count - 1])
                ])
            }
            // The feature, without waiting.
            let feature = KnockFeature(
                context: context,
                environment: KnockEnvironment(
                    motion: motion, touches: touches, tapCenter: tap, now: { 100 },
                    quiet: { [unowned self] _ in quiet }, pause: { _ in }), meter: meter)
            // Started.
            try await feature.start()
            // Ready.
            return (feature, context)
        }
    }

    /// Each count runs its own action; typing and the lock screen stop it.
    @Test func runsActions() async throws {
        // A Mac with a sensor.
        let setup = Setup()
        // Started.
        let (feature, context) = try await setup.start(actions: [1, 2, 3])
        // Both sensors that need no permission.
        #expect(setup.motion.isStarted && setup.touches.isStarted && setup.tap.wanted == nil)
        // Twice.
        for _ in 0..<2 { feature.heard(.trackpad, at: 100) }
        // Acted.
        await feature.pending?.value
        // Once.
        feature.heard(.chassis, at: 100)
        // Acted.
        await feature.pending?.value
        // Each its own.
        #expect(setup.ran == ["knock-2", "knock-1"])
        // While typing.
        setup.quiet = 0.1
        // Once.
        feature.heard(.chassis, at: 100)
        // Ignored.
        await feature.pending?.value
        // Quiet again.
        setup.quiet = 3600
        // Three times, whose command is gone.
        for _ in 0..<3 { feature.heard(.trackpad, at: 100) }
        // Acted.
        await feature.pending?.value
        // Said so, and ran nothing more.
        #expect(setup.ran.count == 2 && setup.popups.popups.count == 1)
        // Locked.
        feature.pauseChanged(isLocked: true)
        // Done.
        await feature.work?.value
        // A knock that was still on its way.
        feature.heard(.chassis, at: 100)
        // Nothing runs, nothing is read.
        #expect(setup.ran.count == 2 && !setup.motion.isStarted && !setup.touches.isStarted)
        // Unlocked.
        feature.pauseChanged(isLocked: false)
        // Done.
        await feature.work?.value
        // Again.
        #expect(setup.motion.isStarted)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(!setup.motion.isStarted && !setup.touches.isStarted && context.resources.isEmpty)
    }

    /// Sensors run only when they're needed: with an action, while calibrating, and with permission.
    @Test func sensorsOnDemand() async throws {
        // A Mac that keeps its sensor to itself.
        let setup = Setup(sensor: .restricted)
        // Without any action.
        let (feature, context) = try await setup.start(actions: [])
        // Nothing to feel.
        #expect(feature.running.isEmpty)
        // Somebody opens Settings.
        setup.meter.watch(true)
        // Done.
        await feature.work?.value
        // Told why the chassis doesn't work; the trackpad can be tried.
        #expect(feature.running == [.trackpad] && setup.meter.availability == .restricted)
        // Twice.
        for _ in 0..<2 { feature.heard(.trackpad, at: 100) }
        // Counted.
        await feature.pending?.value
        // Shown.
        #expect(setup.meter.lastKnock.map { $0.count } == 2)
        // Closed.
        setup.meter.watch(false)
        // Done.
        await feature.work?.value
        // Off again.
        #expect(feature.running.isEmpty)
        // A key, with an action, but without the permission.
        context.settings[KnockSettings.usesModifier] = true
        // An action.
        context.settings[KnockSettings.single] = StoredList.encode([
            SavedCommand(IslandCommand(id: "knock-1", title: "Knock 1", systemImage: "bolt") {})
        ])
        // Done.
        await feature.work?.value
        // Not yet.
        #expect(setup.tap.wanted == nil && feature.running == [.trackpad])
        // Granted.
        setup.permissions.set(.inputMonitoring, granted: true)
        // Noticed.
        await context.permissions.refresh()
        // Done.
        await feature.work?.value
        // Listening, never changing anything.
        #expect(setup.tap.wanted?.filters == false)
        // Down.
        setup.tap.deliver(TapEvent(type: .flagsChanged, keyCode: 61, flags: .maskAlternate))
        // And up.
        setup.tap.deliver(TapEvent(type: .flagsChanged, keyCode: 61))
        // Heard on another thread.
        for _ in 0..<500 where setup.ran.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        // Run.
        #expect(setup.ran == ["knock-1"])
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(setup.tap.wanted == nil && context.resources.isEmpty)
    }

    /// The meter's scale.
    @Test func meterScale() {
        // Silence, and the strongest.
        #expect(KnockMeter.position(of: 0) == 0 && KnockMeter.position(of: 5) == 1)
        // Every threshold is on it.
        let lightest = KnockMeter.position(of: ChassisDetector.threshold(sensitivity: 1))
        // And the firmest.
        let firmest = KnockMeter.position(of: ChassisDetector.threshold(sensitivity: 0))
        // In order.
        #expect(lightest > 0.1 && lightest < firmest && firmest < 1)
    }
}
