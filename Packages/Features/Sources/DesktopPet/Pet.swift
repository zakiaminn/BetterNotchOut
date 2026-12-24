// Foundation provides dates and localized strings.
import Foundation

/// The kinds of pets.
enum PetSpecies: String, Codable, CaseIterable, Identifiable, Sendable {
    /// A cat.
    case cat
    /// A dog.
    case dog
    /// A fox.
    case fox
    /// A frog.
    case frog
    /// An owl.
    case owl
    /// A small island on two feet.
    case islet

    /// The kind itself.
    var id: String { rawValue }

    /// Its name.
    var title: String {
        // One each.
        switch self {
        // A cat.
        case .cat: String(localized: "Cat", bundle: .module)
        // A dog.
        case .dog: String(localized: "Dog", bundle: .module)
        // A fox.
        case .fox: String(localized: "Fox", bundle: .module)
        // A frog.
        case .frog: String(localized: "Frog", bundle: .module)
        // An owl.
        case .owl: String(localized: "Owl", bundle: .module)
        // Our own invention.
        case .islet: String(localized: "Islet", bundle: .module)
        }
    }

    /// What it's called until the user has a better idea.
    var firstName: String {
        // Names aren't translated.
        switch self {
        // For its color.
        case .cat: "Apricot"
        // For its ears.
        case .dog: "Waffle"
        // For its tail.
        case .fox: "Ember"
        // For where it lives.
        case .frog: "Puddle"
        // For its hours.
        case .owl: "Midnight"
        // For where it comes from.
        case .islet: "Nib"
        }
    }
}

/// What a pet can wear.
enum PetHat: String, Codable, CaseIterable, Identifiable, Sendable {
    /// A flower.
    case flower
    /// A bow.
    case bow
    /// A cap.
    case cap
    /// A woolen hat.
    case beanie
    /// A paper cone.
    case party
    /// A top hat.
    case top
    /// A wizard's hat.
    case wizard
    /// A crown.
    case crown

    /// The hat itself.
    var id: String { rawValue }

    /// The level that brings it.
    var level: Int {
        // The nicest ones come last.
        switch self {
        // Right away.
        case .flower: 1
        // After a day.
        case .bow: 2
        // After two.
        case .cap: 3
        // And so on.
        case .beanie: 4
        // Halfway.
        case .party: 6
        // For grown-ups.
        case .top: 8
        // For the wise.
        case .wizard: 10
        // For the patient.
        case .crown: 12
        }
    }

    /// Its name.
    var title: String {
        // One each.
        switch self {
        // A flower.
        case .flower: String(localized: "Flower", bundle: .module)
        // A bow.
        case .bow: String(localized: "Bow", bundle: .module)
        // A cap.
        case .cap: String(localized: "Cap", bundle: .module)
        // Wool.
        case .beanie: String(localized: "Woolen Hat", bundle: .module)
        // Paper.
        case .party: String(localized: "Party Hat", bundle: .module)
        // Silk.
        case .top: String(localized: "Top Hat", bundle: .module)
        // Stars.
        case .wizard: String(localized: "Wizard Hat", bundle: .module)
        // Gold.
        case .crown: String(localized: "Crown", bundle: .module)
        }
    }
}

/// What can stand in the pet's room.
enum PetFurniture: String, Codable, CaseIterable, Identifiable, Sendable {
    /// A rug.
    case rug
    /// A ball.
    case ball
    /// A plant.
    case plant
    /// A bed.
    case bed
    /// A picture.
    case picture
    /// A lamp.
    case lamp
    /// A window.
    case window
    /// A shelf.
    case shelf

    /// The piece itself.
    var id: String { rawValue }

    /// The level that brings it.
    var level: Int {
        // One after another.
        switch self {
        // Right away.
        case .rug: 1
        // Something to play with.
        case .ball: 2
        // Something green.
        case .plant: 3
        // Something soft.
        case .bed: 4
        // Something for the wall.
        case .picture: 5
        // Light.
        case .lamp: 7
        // A view.
        case .window: 9
        // Books.
        case .shelf: 11
        }
    }

    /// Its name.
    var title: String {
        // One each.
        switch self {
        // On the floor.
        case .rug: String(localized: "Rug", bundle: .module)
        // To play with.
        case .ball: String(localized: "Ball", bundle: .module)
        // Green.
        case .plant: String(localized: "Plant", bundle: .module)
        // Soft.
        case .bed: String(localized: "Bed", bundle: .module)
        // On the wall.
        case .picture: String(localized: "Picture", bundle: .module)
        // Bright.
        case .lamp: String(localized: "Lamp", bundle: .module)
        // A view.
        case .window: String(localized: "Window", bundle: .module)
        // Books.
        case .shelf: String(localized: "Bookshelf", bundle: .module)
        }
    }
}

/// What the user can do for a pet.
enum PetCare: String, Codable, CaseIterable, Sendable {
    /// A pat.
    case pat
    /// A meal.
    case meal
    /// A game with the ball.
    case game

    /// How much a pet learns from it.
    var experience: Int {
        // More for what takes longer.
        switch self {
        // A little.
        case .pat: 1
        // A lot.
        case .meal: 5
        // Nearly as much.
        case .game: 4
        }
    }

    /// How often a day it counts. More is always welcome, but teaches nothing new.
    var mostPerDay: Int {
        // One each.
        switch self {
        // Pats.
        case .pat: 10
        // Meals.
        case .meal: 3
        // Games.
        case .game: 5
        }
    }
}

/// What can happen with a pet. The field guide has a page for each, which fills in once it was seen.
enum PetMoment: String, Codable, CaseIterable, Identifiable, Sendable {
    /// It walks around.
    case stroll
    /// It lies down.
    case rest
    /// It sleeps.
    case nap
    /// The user pats it.
    case pat
    /// It eats.
    case meal
    /// It plays.
    case game
    /// Music plays.
    case music
    /// The Mac is hot.
    case heat
    /// The battery is nearly empty.
    case lowBattery
    /// The charger was plugged in.
    case charger
    /// A Focus or a Pomodoro is on.
    case quiet
    /// It's late.
    case night
    /// The user came back.
    case greeting
    /// It rides on a window.
    case ride
    /// It visits another display.
    case visit

    /// The moment itself.
    var id: String { rawValue }

    /// Its name.
    var title: String {
        // One each.
        switch self {
        // Walking.
        case .stroll: String(localized: "A stroll", bundle: .module)
        // Lying.
        case .rest: String(localized: "A break", bundle: .module)
        // Sleeping.
        case .nap: String(localized: "A nap", bundle: .module)
        // A hand.
        case .pat: String(localized: "A friendly hand", bundle: .module)
        // Food.
        case .meal: String(localized: "Dinner", bundle: .module)
        // The ball.
        case .game: String(localized: "The red ball", bundle: .module)
        // Music.
        case .music: String(localized: "A good song", bundle: .module)
        // Heat.
        case .heat: String(localized: "Warm feet", bundle: .module)
        // The battery.
        case .lowBattery: String(localized: "Running low", bundle: .module)
        // The charger.
        case .charger: String(localized: "Fresh power", bundle: .module)
        // Quiet.
        case .quiet: String(localized: "Quiet, please", bundle: .module)
        // Night.
        case .night: String(localized: "Bedtime", bundle: .module)
        // Hello.
        case .greeting: String(localized: "Welcome back", bundle: .module)
        // On a window.
        case .ride: String(localized: "High up", bundle: .module)
        // On another display.
        case .visit: String(localized: "Travels", bundle: .module)
        }
    }

    /// What happens, for the guide and for the pointer that rests on the pet.
    var explanation: String {
        // One each.
        switch self {
        // Walking.
        case .stroll: String(localized: "It walks along the edge of your screen, just because.", bundle: .module)
        // Lying.
        case .rest: String(localized: "It lies down and watches you work.", bundle: .module)
        // Sleeping.
        case .nap: String(localized: "It sleeps for a few minutes.", bundle: .module)
        // A hand.
        case .pat: String(localized: "It likes being patted. Click it.", bundle: .module)
        // Food.
        case .meal: String(localized: "It's hungry three times a day.", bundle: .module)
        // The ball.
        case .game: String(localized: "It runs after its ball.", bundle: .module)
        // Music.
        case .music: String(localized: "It dances when music is playing.", bundle: .module)
        // Heat.
        case .heat: String(localized: "It sweats because your Mac is running hot.", bundle: .module)
        // The battery.
        case .lowBattery: String(localized: "It shivers because the battery is nearly empty.", bundle: .module)
        // The charger.
        case .charger: String(localized: "It jumps for joy when you plug in the charger.", bundle: .module)
        // Quiet.
        case .quiet:
            String(localized: "It waits in its corner while you're in a Focus or a Pomodoro.", bundle: .module)
        // Night.
        case .night: String(localized: "It sleeps late at night. You could, too.", bundle: .module)
        // Hello.
        case .greeting: String(localized: "It's glad when you unlock your Mac.", bundle: .module)
        // On a window.
        case .ride: String(localized: "It climbs onto a window and rides along when you move it.", bundle: .module)
        // On another display.
        case .visit: String(localized: "It walks over to your other display.", bundle: .module)
        }
    }

    /// A hint for a page that's still empty.
    var hint: String {
        // One each.
        switch self {
        // They come by themselves.
        case .stroll, .rest, .nap: String(localized: "Just wait a little.", bundle: .module)
        // A click.
        case .pat: String(localized: "It has soft ears.", bundle: .module)
        // A button.
        case .meal: String(localized: "What's in the bowl?", bundle: .module)
        // A button.
        case .game: String(localized: "It looks bored.", bundle: .module)
        // A song.
        case .music: String(localized: "It has rhythm.", bundle: .module)
        // Work.
        case .heat: String(localized: "What if your Mac worked very hard?", bundle: .module)
        // No charger.
        case .lowBattery: String(localized: "Batteries don't last forever.", bundle: .module)
        // A charger.
        case .charger: String(localized: "It likes a certain cable.", bundle: .module)
        // A Focus.
        case .quiet: String(localized: "It knows when to be quiet.", bundle: .module)
        // Late.
        case .night: String(localized: "Are you still up?", bundle: .module)
        // A lock.
        case .greeting: String(localized: "It misses you when you're away.", bundle: .module)
        // A setting.
        case .ride: String(localized: "It isn't afraid of heights. See Settings.", bundle: .module)
        // A setting.
        case .visit: String(localized: "Is there more world out there? See Settings.", bundle: .module)
        }
    }
}

/// One pet.
struct Pet: Codable, Equatable, Identifiable, Sendable {
    /// Its kind. There's one pet of each kind.
    let species: PetSpecies
    /// Its name.
    var name: String
    /// Which of its coats it has.
    var coat = 0
    /// What it wears.
    var hat: PetHat?
    /// Everything it has learned.
    private(set) var experience = 0
    /// Since when it's here.
    let adopted: Date
    /// The last day somebody took care of it, as in "2026-12-23".
    private(set) var careDay = ""
    /// How often on that day.
    private(set) var careToday: [String: Int] = [:]

    /// The kind.
    var id: PetSpecies { species }

    /// How long a name can be.
    static let longestName = 24
    /// The highest level.
    static let highestLevel = 20

    /// Adopts a pet.
    /// - Parameters:
    ///   - species: Its kind.
    ///   - adopted: Now.
    init(species: PetSpecies, adopted: Date) {
        // Its kind.
        self.species = species
        // A first name.
        name = species.firstName
        // Now.
        self.adopted = adopted
    }

    /// What a level takes. Each one takes a little longer than the one before.
    /// - Parameter level: The level, from 1.
    static func experience(for level: Int) -> Int { 10 * level * (level - 1) }

    /// Its level.
    var level: Int {
        // The highest one it has reached.
        (1...Self.highestLevel).last { experience >= Self.experience(for: $0) } ?? 1
    }

    /// How far it is on the way to the next level, from 0 to 1.
    var progress: Double {
        // Where this one began.
        let start = Self.experience(for: level)
        // Where the next one begins.
        let end = Self.experience(for: level + 1)
        // Full at the end.
        return level >= Self.highestLevel ? 1 : Double(experience - start) / Double(end - start)
    }

    /// Takes care of it.
    /// - Parameters:
    ///   - care: How.
    ///   - day: The day, as in "2026-12-23".
    /// - Returns: Whether it reached a new level.
    @discardableResult
    mutating func receive(_ care: PetCare, on day: String) -> Bool {
        // A new day.
        if day != careDay { (careDay, careToday) = (day, [:]) }
        // How often already.
        let count = careToday[care.rawValue] ?? 0
        // Counted.
        careToday[care.rawValue] = count + 1
        // It learned that already.
        guard count < care.mostPerDay else { return false }
        // Where it was.
        let before = level
        // More.
        experience += care.experience
        // Higher.
        return level > before
    }

    /// Repairs whatever can't be true, as in a backup that somebody changed by hand.
    mutating func repair() {
        // One line, not too long.
        let line = name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        // Never empty.
        name = line.isEmpty ? species.firstName : String(line.prefix(Self.longestName))
        // Between nothing and the highest level.
        experience = min(max(experience, 0), Self.experience(for: Self.highestLevel))
        // One there is.
        coat = species.drawing.coats.indices.contains(coat) ? coat : 0
        // Only what it has earned.
        if let hat, hat.level > level { self.hat = nil }
        // No negative counts.
        careToday = careToday.filter { PetCare(rawValue: $0.key) != nil && (0...1000).contains($0.value) }
    }
}

/// All pets, their room and the field guide. This is what a backup holds.
struct PetBook: Codable, Equatable, Sendable {
    /// The format's version.
    var version = 1
    /// The adopted pets.
    private(set) var pets: [Pet]
    /// The one that's out.
    private(set) var current: PetSpecies
    /// What's in the room.
    var furniture: Set<PetFurniture> = [.rug]
    /// The color of the walls.
    var wall = 0
    /// The pages of the guide that are filled in.
    var seen: Set<PetMoment> = []

    /// Starts with one pet.
    /// - Parameter date: Now.
    init(date: Date) {
        // Our own creature.
        pets = [Pet(species: .islet, adopted: date)]
        // It's out.
        current = .islet
    }

    /// The pet that's out.
    var pet: Pet {
        // It's always there; the rest is for a broken file.
        get { pets.first { $0.species == current } ?? Pet(species: current, adopted: Date()) }
        // Changed.
        set {
            // In its place.
            if let index = pets.firstIndex(where: { $0.species == newValue.species }) {
                // Changed.
                pets[index] = newValue
            } else {
                // Or new.
                pets.append(newValue)
            }
        }
    }

    /// The highest level of all pets, which decides about the furniture.
    var highestLevel: Int { pets.map(\.level).max() ?? 1 }

    /// Lets another pet out, and adopts it the first time.
    /// - Parameters:
    ///   - species: Which.
    ///   - date: Now.
    mutating func choose(_ species: PetSpecies, date: Date) {
        // New here.
        if !pets.contains(where: { $0.species == species }) { pets.append(Pet(species: species, adopted: date)) }
        // Out.
        current = species
    }

    /// Reads a backup. Anything that isn't one of ours, or is far too large, is refused.
    /// - Parameter data: The file.
    static func backup(from data: Data) -> PetBook? {
        // A real one is a few kilobytes.
        guard data.count < 256 * 1024 else { return nil }
        // As it was written.
        let decoder = JSONDecoder()
        // Dates people can read.
        decoder.dateDecodingStrategy = .iso8601
        // Read.
        guard var book = try? decoder.decode(PetBook.self, from: data), book.version == 1, !book.pets.isEmpty else {
            return nil
        }
        // One of each kind.
        var known: Set<PetSpecies> = []
        // The first one counts.
        book.pets = book.pets.filter { known.insert($0.species).inserted }
        // Each.
        for index in book.pets.indices { book.pets[index].repair() }
        // The one that's out has to be there.
        if !known.contains(book.current), let first = book.pets.first { book.current = first.species }
        // Only what was earned.
        book.furniture = book.furniture.filter { $0.level <= book.highestLevel }
        // A color there is.
        book.wall = PetWall.colors.indices.contains(book.wall) ? book.wall : 0
        // Good.
        return book
    }

    /// Writes a backup.
    func backup() throws -> Data {
        // Readable.
        let encoder = JSONEncoder()
        // Lines, always in the same order.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Dates people can read.
        encoder.dateEncodingStrategy = .iso8601
        // Written.
        return try encoder.encode(self)
    }
}

/// The colors of the room.
enum PetWall {
    /// The wall and the floor.
    static let colors: [(wall: UInt32, floor: UInt32)] = [
        (0xF1D9B8, 0xB98256), (0xBFD9E8, 0x8A6A4F), (0xCFE3C0, 0x9A7750), (0xE8C7D6, 0x9C6B5A), (0x3E4468, 0x5C4632),
    ]
}
