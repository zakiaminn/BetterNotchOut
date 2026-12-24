// Foundation provides time.
import Foundation

/// What a pet knows about the Mac around it.
struct PetSurroundings: Equatable, Sendable {
    /// macOS slows down because of the heat.
    var isHot = false
    /// The battery is nearly empty and nothing charges it.
    var isLow = false
    /// A Focus or a Pomodoro is on.
    var isQuiet = false
    /// It's late at night.
    var isNight = false
    /// Music plays.
    var hasMusic = false
    /// The user wants it to stay where it is.
    var isPinned = false
    /// Movement is unwelcome.
    var isStill = false
    /// There's a window to climb on, and it may.
    var canRide = false
    /// There's another display, and it may go there.
    var canVisit = false
}

/// What a pet does next.
enum PetAct: Equatable, Sendable {
    /// Walks to a place, from 0 (left) to 1 (right).
    case walk(to: Double)
    /// Lies down.
    case rest
    /// Sleeps.
    case nap
    /// Jumps once.
    case hop
    /// Dances.
    case dance
    /// Sweats.
    case sweat
    /// Shivers.
    case shiver
    /// Goes to its corner and stays there.
    case hide
    /// Sleeps until morning.
    case sleep
    /// Climbs onto a window.
    case ride
    /// Walks to another display.
    case visit

    /// The page of the guide it belongs to.
    var moment: PetMoment {
        // One each.
        switch self {
        // On its feet.
        case .walk, .hop: .stroll
        // Down.
        case .rest: .rest
        // Asleep.
        case .nap: .nap
        // Music.
        case .dance: .music
        // Heat.
        case .sweat: .heat
        // Cold.
        case .shiver: .lowBattery
        // Quiet.
        case .hide: .quiet
        // Night.
        case .sleep: .night
        // On a window.
        case .ride: .ride
        // On another display.
        case .visit: .visit
        }
    }
}

/// Decides what a pet does, and how long it rests afterwards. Nothing here runs by itself.
enum PetMind {
    /// The next act.
    /// - Parameters:
    ///   - surroundings: What's going on.
    ///   - random: Where chance comes from.
    static func next(in surroundings: PetSurroundings, using random: inout some RandomNumberGenerator) -> PetAct {
        // The most urgent thing wins.
        if surroundings.isHot { return .sweat }
        // Then the battery.
        if surroundings.isLow { return .shiver }
        // Then the user's quiet.
        if surroundings.isQuiet { return .hide }
        // Then the night.
        if surroundings.isNight { return .sleep }
        // Without movement there are only two things to do.
        if surroundings.isStill { return Double.random(in: 0..<1, using: &random) < 0.7 ? .rest : .nap }
        // Music goes into the legs, but not every time.
        if surroundings.hasMusic, Double.random(in: 0..<1, using: &random) < 0.7 { return .dance }
        // Chance.
        let dice = Double.random(in: 0..<1, using: &random)
        // Where it stays, it can still jump.
        if surroundings.isPinned { return dice < 0.5 ? .rest : dice < 0.8 ? .nap : .hop }
        // Rare things.
        if surroundings.canRide, dice < 0.12 { return .ride }
        // Also rare.
        if surroundings.canVisit, dice >= 0.12, dice < 0.22 { return .visit }
        // Mostly it walks.
        if dice < 0.62 { return .walk(to: Double.random(in: 0.03...0.97, using: &random)) }
        // Or lies down, sleeps or jumps.
        return dice < 0.82 ? .rest : dice < 0.94 ? .nap : .hop
    }

    /// How long nothing happens after an act.
    /// - Parameters:
    ///   - act: What it did.
    ///   - pace: How lively it is: 1 is normal, more is calmer.
    ///   - random: Where chance comes from.
    /// - Returns: The seconds, or nil if it waits until something changes.
    static func pause(after act: PetAct, pace: Double, using random: inout some RandomNumberGenerator) -> TimeInterval?
    {
        // One each.
        switch act {
        // Until the quiet or the night is over.
        case .hide, .sleep: nil
        // A few minutes.
        case .nap: Double.random(in: 150...320, using: &random) * pace
        // On a window it stays for a while.
        case .ride: Double.random(in: 25...45, using: &random)
        // These say something about the Mac, so they come back now and then.
        case .sweat, .shiver: Double.random(in: 50...100, using: &random) * pace
        // Between two dances.
        case .dance: Double.random(in: 25...60, using: &random) * pace
        // A break.
        case .walk, .rest, .hop, .visit: Double.random(in: 30...85, using: &random) * pace
        }
    }

    /// Whether it's late, and when that changes.
    /// - Parameters:
    ///   - date: Now.
    ///   - calendar: The user's calendar.
    static func night(at date: Date, calendar: Calendar) -> (isNight: Bool, changes: Date) {
        // The hour.
        let hour = calendar.component(.hour, from: date)
        // From eleven to six.
        let isNight = hour >= 23 || hour < 6
        // The next change.
        let change = calendar.nextDate(
            after: date, matching: DateComponents(hour: isNight ? 6 : 23, minute: 0), matchingPolicy: .nextTime)
        // An hour from now if a calendar has no such time.
        return (isNight, change ?? date.addingTimeInterval(3600))
    }
}
