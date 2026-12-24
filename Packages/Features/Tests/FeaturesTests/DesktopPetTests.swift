// AppKit provides menus and windows.
import AppKit
// NotchKit provides the services.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import DesktopPet

/// A stage without windows. Every movement is over at once, unless a test wants it to take time.
@MainActor
private final class TestStage: PetStaging {
    /// Who is told what the user does.
    weak var delegate: (any PetStageDelegate)?
    /// Whether anything of it can be seen.
    var isVisible = true
    /// Where the pet is.
    private(set) var place = 0.5
    /// What it stands on.
    private(set) var ground: PetGround?
    /// As wide as a middle-sized pet.
    let petWidth: CGFloat = 48
    /// How long movements take.
    var length: TimeInterval = 0
    /// Everything that was asked for.
    private(set) var log: [String] = []
    /// The pose it's in.
    private(set) var pose = PetPose.stand
    /// The last explanation.
    private(set) var explanation = ""
    /// How it was dressed.
    private(set) var pet: Pet?

    /// Forgets what was asked for.
    func clear() { log = [] }

    /// Dressed.
    func dress(_ pet: Pet, scale: CGFloat) { self.pet = pet }

    /// Put somewhere.
    func enter(_ ground: PetGround, at place: Double, behindWindows: Bool) {
        // There.
        (self.ground, self.place) = (ground, place)
        // Noted.
        log.append(behindWindows ? "enter behind" : "enter")
    }

    /// The ground moved.
    func shift(to ground: PetGround) {
        // There.
        self.ground = ground
        // Noted.
        log.append("shift")
    }

    /// Another pose.
    func pose(_ pose: PetPose) { self.pose = pose }

    /// Walks.
    func walk(to place: Double, speed: Double) -> TimeInterval {
        // There at once.
        self.place = min(max(place, 0), 1)
        // Noted.
        return note("walk")
    }

    /// Jumps.
    func hop() -> TimeInterval { note("hop") }
    /// Dances.
    func dance() -> TimeInterval { note("dance") }
    /// Shakes.
    func shiver() -> TimeInterval { note("shiver") }

    /// Jumps somewhere else.
    func leap(to ground: PetGround, at place: Double) -> TimeInterval {
        // There.
        (self.ground, self.place) = (ground, place)
        // Noted.
        return note("leap")
    }

    /// Something appears.
    func show(_ effect: PetEffect, times: Int) -> TimeInterval { note(effect.rawValue) }
    /// Clickable.
    func settle() {}
    /// Still.
    func freeze() { log.append("freeze") }
    /// Why.
    func explain(_ text: String) { explanation = text }

    /// Gone.
    func leave() {
        // No ground.
        ground = nil
        // Noted.
        log.append("leave")
    }

    /// Notes something that takes time.
    private func note(_ what: String) -> TimeInterval {
        // Noted.
        log.append(what)
        // That long.
        return length
    }
}

/// Windows that are only numbers.
private actor TestWindows: PetWindowFinding {
    /// Where the window is, or nil if there's none.
    private var window: CGRect?

    /// Starts with a window.
    init(_ window: CGRect?) { self.window = window }
    /// Moves it or closes it.
    func set(_ window: CGRect?) { self.window = window }
    /// The only one.
    func top(in bounds: CGRect) async -> (id: CGWindowID, frame: CGRect)? { window.map { (7, $0) } }
    /// Where it is.
    func frame(of id: CGWindowID) async -> CGRect? { window }
}

/// What pets are, what they learn, and what they do when something happens. Nothing appears on the screen.
@MainActor
@Suite("Desktop pet", .serialized)
struct DesktopPetTests {
    /// A made-up display.
    private static let main = PetScreen(
        id: "main", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 800))
    /// Another one to its right.
    private static let side = PetScreen(
        id: "side", frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055))

    /// What a test can change about the Mac.
    @MainActor
    private final class World {
        /// The displays.
        var screens = [DesktopPetTests.main]
        /// The heat.
        var heat = ProcessInfo.ThermalState.nominal
        /// Low Power Mode.
        var isSavingPower = false
        /// Reduce Motion.
        var reducesMotion = false
        /// At noon.
        var now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12)) ?? Date()
    }

    /// Everything a test needs.
    @MainActor
    private struct Parts {
        /// The services.
        let harness = FeatureHarness(DesktopPetFeature.id)
        /// The stage.
        let stage = TestStage()
        /// The Mac.
        let world = World()
        /// The windows.
        let windows = TestWindows(CGRect(x: 200, y: 300, width: 800, height: 400))
        /// The pets' folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    /// Makes a feature that comes in at once.
    private func make(_ parts: Parts) -> DesktopPetFeature {
        // The Mac.
        let world = parts.world
        // The parts.
        return DesktopPetFeature(
            context: parts.harness.context,
            file: FeatureDataFile(feature: "desktopPet", name: "pets.json", directory: parts.folder),
            stage: parts.stage, screens: { world.screens }, windows: parts.windows, heat: { world.heat },
            isSavingPower: { world.isSavingPower }, reducesMotion: { world.reducesMotion }, now: { world.now },
            entrance: .zero)
    }

    /// Starts a feature and waits until its pet is out.
    private func run(_ parts: Parts) async throws -> DesktopPetFeature {
        // Made.
        let feature = make(parts)
        // On.
        try await feature.start()
        // Out.
        #expect(await parts.harness.eventually { feature.isAwake })
        // Here.
        return feature
    }

    // MARK: Pictures

    /// Every drawing has straight edges and known colors, and every pose of every pet can be drawn.
    @Test func drawingsAreWhole() {
        // Each pet.
        for species in PetSpecies.allCases {
            // Its drawings.
            let drawing = species.drawing
            // All rows that belong to it.
            let rows =
                drawing.body.rows + drawing.legs.flatMap { $0 } + drawing.asleep.values
                + [drawing.floor].compactMap { $0 }
            // As wide as they should be.
            #expect(rows.allSatisfy { $0.count == PetSprite.width }, "\(species)")
            // Nothing without a color.
            #expect(rows.joined().allSatisfy { $0 == "." || drawing.body.colors[$0] != nil }, "\(species)")
            // Closed eyes are where the open ones were.
            #expect(drawing.asleep.keys.allSatisfy { drawing.body.rows.indices.contains($0) })
            // Three coats.
            #expect(drawing.coats.count == 3)
            // With a hat, which has to fit into the picture.
            var pet = Pet(species: species, adopted: Date())
            // Each hat.
            for hat in PetHat.allCases {
                // On.
                pet.hat = hat
                // Each pose.
                for pose in PetPose.allCases { #expect(PetSprite.image(of: pet, pose: pose) != nil) }
                // Standing is the tallest.
                let top = PetSprite.height - drawing.body.height - 2 + drawing.head.row - hat.art.height + 1
                // Nothing is cut off.
                #expect(top >= 0, "\(species) \(hat)")
            }
        }
        // Everything else.
        let others =
            PetHat.allCases.map(\.art) + PetFurniture.allCases.map(\.art) + PetEffect.allCases.map(\.art)
        // Straight edges, known colors.
        for art in others {
            // As wide as the first row.
            #expect(art.rows.allSatisfy { $0.count == art.width } && art.width > 0)
            // Nothing without a color.
            #expect(art.rows.joined().allSatisfy { $0 == "." || art.colors[$0] != nil })
        }
        // All furniture is inside the room.
        for piece in PetFurniture.allCases {
            // Its place.
            let place = PetRoomView.place(of: piece)
            // Its picture.
            let art = piece.art
            // Inside.
            #expect(place.x >= 0 && place.x + art.width <= PetRoomView.size.width, "\(piece)")
            // From the top to the bottom.
            #expect(place.bottom <= PetRoomView.size.height && place.bottom - art.height >= 0, "\(piece)")
        }
    }

    // MARK: What they learn

    /// Care teaches something, but only so much in a day, and levels take longer and longer.
    @Test func growsWithCare() {
        // New.
        var pet = Pet(species: .cat, adopted: Date())
        // The first level.
        #expect(pet.level == 1 && pet.progress == 0)
        // Twenty meals in one day count as three.
        for _ in 0..<20 { pet.receive(.meal, on: "2026-12-23") }
        // Three times five.
        #expect(pet.experience == 15)
        // Another day.
        let isNewLevel = pet.receive(.meal, on: "2026-12-24")
        // Said.
        #expect(isNewLevel)
        // The second level begins at twenty.
        #expect(pet.level == 2 && pet.experience == 20)
        // Each level takes longer.
        #expect((1..<20).allSatisfy { Pet.experience(for: $0 + 1) - Pet.experience(for: $0) == 20 * $0 })
        // Every hat and every piece comes before the last level.
        #expect(PetHat.allCases.allSatisfy { $0.level <= Pet.highestLevel })
        // The furniture, too.
        #expect(PetFurniture.allCases.allSatisfy { $0.level <= Pet.highestLevel })
    }

    /// A backup comes back as it was, and a wrong or changed one does no harm.
    @Test func backupsAreChecked() throws {
        // Some pets.
        var book = PetBook(date: Date(timeIntervalSince1970: 1_700_000_000))
        // Another one.
        book.choose(.fox, date: Date(timeIntervalSince1970: 1_750_000_000))
        // With a name.
        book.pet.name = "Rusty"
        // A page of the guide.
        book.seen = [.stroll, .music]
        // Out and in again.
        #expect(try PetBook.backup(from: book.backup()) == book)
        // Something else.
        #expect(PetBook.backup(from: Data("{}".utf8)) == nil)
        // Far too large.
        #expect(PetBook.backup(from: Data(repeating: 32, count: 300_000)) == nil)
        // Changed by hand.
        let text = String(decoding: try book.backup(), as: UTF8.self)
            // A very long name.
            .replacingOccurrences(of: "Rusty", with: String(repeating: "x", count: 400))
            // A coat that doesn't exist.
            .replacingOccurrences(of: "\"coat\" : 0", with: "\"coat\" : 99, \"hat\" : \"crown\"")
            // A color that doesn't exist.
            .replacingOccurrences(of: "\"wall\" : 0", with: "\"wall\" : -4")
        // Read.
        let repaired = try #require(PetBook.backup(from: Data(text.utf8)))
        // Short.
        #expect(repaired.pet.name.count == Pet.longestName)
        // Back to the first coat, without a crown it hasn't earned.
        #expect(repaired.pet.coat == 0 && repaired.pet.hat == nil && repaired.wall == 0)
    }

    // MARK: What they decide

    /// The most urgent thing wins, and nothing moves that shouldn't.
    @Test func mindKnowsWhatMatters() {
        // Chance.
        var random = SystemRandomNumberGenerator()
        // Everything at once.
        var all = PetSurroundings(
            isHot: true, isLow: true, isQuiet: true, isNight: true, hasMusic: true, canRide: true, canVisit: true)
        // The heat first.
        #expect(PetMind.next(in: all, using: &random) == .sweat)
        // Then the battery.
        all.isHot = false
        // Cold feet.
        #expect(PetMind.next(in: all, using: &random) == .shiver)
        // Then the quiet.
        all.isLow = false
        // In its corner, until something changes.
        #expect(PetMind.next(in: all, using: &random) == .hide)
        // No alarm.
        #expect(PetMind.pause(after: .hide, pace: 1, using: &random) == nil)
        // Then the night.
        all.isQuiet = false
        // Asleep, also without an alarm.
        #expect(PetMind.next(in: all, using: &random) == .sleep)
        // No alarm.
        #expect(PetMind.pause(after: .sleep, pace: 1, using: &random) == nil)
        // Many times.
        for _ in 0..<300 {
            // Without movement.
            let still = PetMind.next(in: PetSurroundings(hasMusic: true, isStill: true, canRide: true), using: &random)
            // It only lies down.
            #expect(still == .rest || still == .nap)
            // Pinned.
            let pinned = PetMind.next(in: PetSurroundings(isPinned: true, canVisit: true), using: &random)
            // It stays where it is.
            #expect([.rest, .nap, .hop].contains(pinned))
            // Free, but not allowed to go far.
            let free = PetMind.next(in: PetSurroundings(), using: &random)
            // Neither up nor away.
            #expect(free != .ride && free != .visit)
            // Breaks are long enough to cost nothing.
            #expect((PetMind.pause(after: free, pace: 1, using: &random) ?? 0) >= 30)
        }
    }

    /// The night begins at eleven and ends at six.
    @Test func nightHasAnEnd() throws {
        // A calendar without surprises.
        var calendar = Calendar(identifier: .gregorian)
        // Without summer time.
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        // Late.
        let late = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 23, minute: 30)))
        // Until six.
        let night = PetMind.night(at: late, calendar: calendar)
        // Six and a half hours.
        #expect(night.isNight && night.changes.timeIntervalSince(late) == 6.5 * 3600)
        // In the morning.
        let day = PetMind.night(at: night.changes, calendar: calendar)
        // Until eleven.
        #expect(!day.isNight && day.changes.timeIntervalSince(night.changes) == 17 * 3600)
    }

    // MARK: What they do

    /// The pet comes in, does things, remembers its place and goes home.
    @Test func comesAndGoes() async throws {
        // The parts.
        let parts = Parts()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: parts.folder) }
        // On.
        let feature = try await run(parts)
        // On the floor of the only display, above the Dock.
        #expect(parts.stage.ground == PetGround(kind: .floor("main"), x: 0, y: 70, width: 1440))
        // The first pet is ours.
        #expect(parts.stage.pet?.species == .islet)
        // It walks.
        feature.perform(.walk(to: 0.1))
        // Not too far at once.
        #expect(parts.stage.log.contains("walk") && parts.stage.place > 0.4)
        // It remembers where it is.
        #expect(parts.harness.settings[PetSettings.place] == parts.stage.place)
        // Its place on the display.
        #expect(parts.harness.settings[PetSettings.display] == "main")
        // The guide has a page about it.
        #expect(feature.model.book.seen == [.stroll])
        // It says why.
        #expect(parts.stage.explanation.contains(PetMoment.stroll.explanation))
        // Home.
        parts.harness.settings[PetSettings.isOut] = false
        // Gone.
        #expect(await parts.harness.eventually { parts.stage.ground == nil && !feature.isAwake })
        // It can still be fed.
        feature.care(.meal)
        // It learned something.
        #expect(feature.model.book.pet.experience == 5 && feature.model.book.seen.contains(.meal))
        // Out again, behind the windows.
        parts.harness.settings[PetSettings.isBehind] = true
        // Out.
        parts.harness.settings[PetSettings.isOut] = true
        // There.
        #expect(await parts.harness.eventually { parts.stage.log.last { $0.hasPrefix("enter") } == "enter behind" })
        // Off.
        await feature.stop()
        // Nothing is left.
        #expect(parts.stage.ground == nil && parts.harness.context.resources.isEmpty)
        // On again.
        let next = try await run(parts)
        // The same pet.
        #expect(next.model.book.pet.experience == 5)
        // Off.
        await next.stop()
    }

    /// While nobody can see it, nothing moves and nothing is waited for.
    @Test func restsWhenNobodyLooks() async throws {
        // The parts.
        let parts = Parts()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: parts.folder) }
        // On.
        let feature = try await run(parts)
        // Covered.
        parts.stage.isVisible = false
        // Told.
        feature.petVisibilityChanged()
        // It lies still.
        #expect(!feature.isAwake && parts.stage.pose == .lie)
        // From now on.
        parts.stage.clear()
        // Nothing happens, even if it's asked.
        feature.step()
        // Nothing.
        #expect(parts.stage.log.isEmpty)
        // Seen again.
        parts.stage.isVisible = true
        // Told.
        feature.petVisibilityChanged()
        // Awake.
        #expect(feature.isAwake)
        // Low Power Mode.
        parts.world.isSavingPower = true
        // Told by macOS.
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        // Still.
        #expect(await parts.harness.eventually { !feature.isAwake })
        // Over.
        parts.world.isSavingPower = false
        // Told by macOS.
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        // Awake.
        #expect(await parts.harness.eventually { feature.isAwake })
        // Locked.
        parts.harness.screenLock.receive(.locked)
        // Still.
        #expect(await parts.harness.eventually { !feature.isAwake })
        // Unlocked.
        parts.harness.screenLock.receive(.unlocked)
        // It's glad.
        #expect(await parts.harness.eventually { feature.isAwake && feature.model.book.seen.contains(.greeting) })
        // Off.
        await feature.stop()
        // Nothing is left.
        #expect(parts.harness.context.resources.isEmpty)
    }

    /// It notices the heat, the battery, the charger, music and quiet times.
    @Test func noticesTheMac() async throws {
        // The parts.
        let parts = Parts()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: parts.folder) }
        // On.
        let feature = try await run(parts)
        // The heat.
        parts.world.heat = .serious
        // Next.
        feature.step()
        // Drops.
        #expect(parts.stage.log.contains("drop") && feature.model.moment == .heat)
        // Cooler.
        parts.world.heat = .nominal
        // Nearly empty.
        parts.harness.glances.battery = GlanceSource(read: { BatteryGlance(percent: 9, isCharging: false) })
        // Noticed by itself.
        #expect(await parts.harness.eventually { feature.model.moment == .lowBattery })
        // Plugged in.
        parts.harness.glances.battery = GlanceSource(read: {
            BatteryGlance(percent: 9, isCharging: true, isPluggedIn: true)
        })
        // Joy.
        #expect(await parts.harness.eventually { feature.model.moment == .charger })
        // A Pomodoro.
        parts.harness.glances.timers = GlanceSource(read: {
            [TimerGlance(id: "pomodoro", title: "Work", seconds: { _ in 900 })]
        })
        // In its corner, asleep.
        #expect(await parts.harness.eventually { feature.model.moment == .quiet && parts.stage.pose == .sleep })
        // All the way.
        #expect(parts.stage.place == 1 || parts.stage.place == 0)
        // The user doesn't want that.
        parts.harness.settings[PetSettings.quietInPomodoro] = false
        // Not quiet any more.
        #expect(await parts.harness.eventually { !feature.surroundings.isQuiet })
        // Late.
        parts.world.now = parts.world.now.addingTimeInterval(11.5 * 3600)
        // Next.
        feature.step()
        // Asleep.
        #expect(feature.model.moment == .night && parts.stage.pose == .sleep)
        // Off.
        await feature.stop()
    }

    /// With Reduce Motion it lies and sleeps, and never walks, jumps or dances.
    @Test func respectsReducedMotion() async throws {
        // The parts.
        let parts = Parts()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: parts.folder) }
        // On.
        parts.world.reducesMotion = true
        // On.
        let feature = try await run(parts)
        // For a while.
        for _ in 0..<40 { feature.step() }
        // Something nice.
        feature.care(.pat)
        // A game.
        feature.care(.game)
        // Nothing moved.
        #expect(!parts.stage.log.contains { ["walk", "hop", "dance", "shiver", "leap"].contains($0) })
        // Off.
        await feature.stop()
    }

    /// It climbs onto a window, rides along, and gets down when the window is gone.
    @Test func ridesOnWindows() async throws {
        // The parts.
        let parts = Parts()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: parts.folder) }
        // It may.
        parts.harness.settings[PetSettings.rides] = true
        // On.
        let feature = try await run(parts)
        // Up.
        feature.perform(.ride)
        // On the title bar: 900 - 300 points from below.
        #expect(
            await parts.harness.eventually {
                parts.stage.ground == PetGround(kind: .window(7), x: 200, y: 600, width: 800) && !feature.isBusy
            })
        // The window moves.
        await parts.windows.set(CGRect(x: 500, y: 400, width: 800, height: 400))
        // Told by the pointer.
        feature.checkWindow(7, screen: Self.main, mainHeight: 900)
        // It rides along.
        #expect(await parts.harness.eventually { parts.stage.ground?.x == 500 && parts.stage.ground?.y == 500 })
        // The window is gone.
        await parts.windows.set(nil)
        // Told by the pointer.
        feature.checkWindow(7, screen: Self.main, mainHeight: 900)
        // Down.
        #expect(await parts.harness.eventually { parts.stage.ground?.kind == .floor("main") })
        // No window at all.
        feature.perform(.ride)
        // It lies down instead.
        #expect(await parts.harness.eventually { !feature.isBusy })
        // On the floor.
        #expect(parts.stage.ground?.isWindow == false)
        // Off.
        await feature.stop()
        // Nothing is left, the pointer's monitor included.
        #expect(parts.harness.context.resources.isEmpty)
    }

    /// A window too narrow, too low or right below the menu bar is no place for a pet.
    @Test func perchesNeedRoom() {
        // The display.
        let screen = Self.main
        // A good one.
        let good = CGRect(x: 100, y: 200, width: 600, height: 400)
        // From below.
        #expect(screen.perch(id: 1, frame: good, mainHeight: 900, petHeight: 66)?.y == 700)
        // Partly outside: only what's on the display counts.
        let outside = CGRect(x: -300, y: 200, width: 600, height: 400)
        // Three hundred points.
        #expect(screen.perch(id: 1, frame: outside, mainHeight: 900, petHeight: 66)?.width == 300)
        // Narrow.
        let narrow = CGRect(x: 100, y: 200, width: 150, height: 400)
        // No.
        #expect(screen.perch(id: 1, frame: narrow, mainHeight: 900, petHeight: 66) == nil)
        // Zoomed, with the title bar below the menu bar.
        let zoomed = CGRect(x: 0, y: 30, width: 1440, height: 800)
        // No.
        #expect(screen.perch(id: 1, frame: zoomed, mainHeight: 900, petHeight: 66) == nil)
        // Nearly out of the screen.
        let low = CGRect(x: 100, y: 790, width: 600, height: 400)
        // No.
        #expect(screen.perch(id: 1, frame: low, mainHeight: 900, petHeight: 66) == nil)
    }

    /// It walks to another display and stays there, also after a restart, until that display is gone.
    @Test func visitsDisplays() async throws {
        // The parts.
        let parts = Parts()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: parts.folder) }
        // Two displays.
        parts.world.screens = [Self.main, Self.side]
        // It may.
        parts.harness.settings[PetSettings.visits] = true
        // On.
        let feature = try await run(parts)
        // Away.
        feature.perform(.visit)
        // There, close to the edge it came from.
        #expect(parts.stage.ground?.kind == .floor("side") && parts.stage.place < 0.5)
        // That's home now.
        #expect(parts.harness.settings[PetSettings.display] == "side")
        // Unplugged.
        parts.world.screens = [Self.main]
        // Told by macOS.
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Back.
        #expect(await parts.harness.eventually { parts.stage.ground?.kind == .floor("main") })
        // Carried by the user, back and forth.
        parts.world.screens = [Self.main, Self.side]
        // Let go over the other display.
        feature.petWasDropped(at: CGPoint(x: 2400, y: 700))
        // On its floor, below the pointer.
        #expect(parts.stage.ground?.kind == .floor("side") && parts.stage.place == 0.5)
        // Off.
        await feature.stop()
    }

    /// Hats, coats and names are kept, a new level is announced, and the guide shows its pages.
    @Test func dressesAndShows() async throws {
        // The parts.
        let parts = Parts()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: parts.folder) }
        // On.
        let feature = try await run(parts)
        // Another pet.
        feature.choose(.owl)
        // With a flower.
        feature.edit { $0.pet.hat = .flower }
        // Shown.
        #expect(parts.stage.pet?.species == .owl && parts.stage.pet?.hat == .flower)
        // Three meals and five games: past the second level.
        for _ in 0..<3 { feature.care(.meal) }
        // Games.
        for _ in 0..<5 { feature.care(.game) }
        // Said once.
        #expect(feature.model.book.pet.level == 2 && parts.harness.popups.popups.count == 1)
        // The other pet learned nothing from it.
        #expect(feature.model.book.pets.first { $0.species == .islet }?.experience == 0)
        // Every page of the guide.
        for moment in PetMoment.allCases {
            // Shown.
            feature.show(moment)
            // Done at once here.
            #expect(await parts.harness.eventually { !feature.isBusy }, "\(moment)")
        }
        // It learned nothing from that.
        #expect(feature.model.book.pet.level == 2)
        // Its menu.
        let menu = feature.petMenu()
        // Its name, food, the ball, its room, a line, the pin and the way home.
        #expect(menu.items.count == 7)
        // The palette.
        #expect(await parts.harness.commands.commands().count { $0.id.hasPrefix("desktopPet.") } == 3)
        // A backup of somebody else's pets.
        var other = PetBook(date: Date())
        // A frog.
        other.choose(.frog, date: Date())
        // Restored.
        #expect(try feature.restore(from: other.backup()))
        // Out.
        #expect(parts.stage.pet?.species == .frog)
        // Not everything is a backup.
        #expect(!feature.restore(from: Data("[]".utf8)))
        // Off.
        await feature.stop()
    }
}
