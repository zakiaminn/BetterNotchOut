// Foundation provides text tools.
import Foundation

// Every picture in this file was drawn for this app, one character for one pixel. A dot is see-through, and
// every other character is a color from the picture's own list.

/// A small picture made of characters.
struct PixelArt: Equatable, Sendable {
    /// The rows from top to bottom, all equally long.
    var rows: [String]
    /// The color of each character, as red, green and blue.
    var colors: [Character: UInt32]

    /// How many pixels a row has.
    var width: Int { rows.first?.count ?? 0 }
    /// How many rows there are.
    var height: Int { rows.count }

    /// Reads a picture from text.
    /// - Parameters:
    ///   - text: One line for each row.
    ///   - colors: The color of each character.
    init(_ text: String, colors: [Character: UInt32]) {
        // Line by line.
        rows = text.split(separator: "\n").map(String.init)
        // Kept.
        self.colors = colors
    }
}

/// The drawings of one kind of pet. It looks to the right; for the other way the picture is turned around.
struct PetDrawing: Sendable {
    /// Head and body, without legs.
    let body: PixelArt
    /// Rows of the body that look different with closed eyes.
    let asleep: [Int: String]
    /// The legs while standing, and in the two steps of walking.
    let legs: [[String]]
    /// The line under the body when it lies on the floor.
    let floor: String?
    /// Other colors for the same pet. The first one is how it was drawn.
    let coats: [[Character: UInt32]]
    /// Where hats go: the middle of the head, and the row of the body that a hat's last row covers.
    let head: (x: Double, row: Int)
}

extension PetSpecies {
    /// The pet's drawings.
    var drawing: PetDrawing {
        // One each.
        switch self {
        // A cat with its tail up.
        case .cat: Self.catDrawing
        // A dog with long ears.
        case .dog: Self.dogDrawing
        // A fox with a white tip on its tail.
        case .fox: Self.foxDrawing
        // A frog with a wide mouth.
        case .frog: Self.frogDrawing
        // An owl with large eyes.
        case .owl: Self.owlDrawing
        // An island that ran away: a notch with eyes and two feet.
        case .islet: Self.isletDrawing
        }
    }

    /// A cat with its tail up.
    private static let catDrawing = PetDrawing(
        // Head and body.
        body: PixelArt(
            """
            ......o....o....
            .....obo..obo...
            .o...opboobpo...
            obo..obbbbbbo...
            obo.obbsbbsbbo..
            obo.obbebbebbo..
            .oboobbebbebbo..
            .obbobllnnllbo..
            ..obbobllllbo...
            ..obsboooooo....
            ..obbbbsbbbo....
            ..obbbbbbllo....
            """,
            // Its colors.
            colors: [
                "b": 0xF2A65A, "s": 0xD9823B, "l": 0xFFE3C2, "o": 0x4A2B1A, "e": 0x2B1A12, "n": 0xE0637A, "p": 0xF7B7B0,
            ]),
        // Closed eyes.
        asleep: [5: "obo.obbbbbbbbo..", 6: ".obooboobboobo.."],
        // Standing, one step, the other step.
        legs: [
            ["..obbo...obbo...", "..oooo...oooo..."], [".obbo.....obbo..", ".ooo.......ooo.."],
            ["...obbo.obbo....", "...oooo.oooo...."],
        ],
        // On the floor.
        floor: "..oooooooooo....",
        // Its coats.
        coats: [
            [:], ["b": 0x8D93A3, "s": 0x6A7082, "l": 0xE9ECF2, "o": 0x2C303C, "e": 0x20222B],
            ["b": 0x3B3A44, "s": 0x2A2932, "l": 0xF4F1EC, "o": 0x17161C, "e": 0xF2C84B],
        ],
        // Where hats go.
        head: (8.5, 2))

    /// A dog with long ears.
    private static let dogDrawing = PetDrawing(
        // Head and body.
        body: PixelArt(
            """
            ......ooooo.....
            ....oobbbbboo...
            ...osobbbbboso..
            ..ossobebbeosso.
            ..ossobebbeosso.
            .oossollllllsso.
            obo.ooollnnlloo.
            obo...ollllllo..
            .obooooooooooo..
            .obbbbbbbbbo....
            ..obbbbblllo....
            """,
            // Its colors.
            colors: [
                "b": 0xC98F5B, "s": 0x7A4B2A, "l": 0xF6E2C8, "o": 0x3A2216, "e": 0x20130C, "n": 0x2B1A14, "p": 0xF2A0A0,
            ]),
        // Closed eyes.
        asleep: [3: "..ossobbbbbosso."],
        // Standing, one step, the other step.
        legs: [
            ["..obbo...obbo...", "..oooo...oooo..."], [".obbo.....obbo..", ".ooo.......ooo.."],
            ["...obbo.obbo....", "...oooo.oooo...."],
        ],
        // On the floor.
        floor: "..oooooooooo....",
        // Its coats.
        coats: [
            [:], ["b": 0xF3E3C3, "s": 0xD3B483, "l": 0xFFFFFF, "o": 0x57432A],
            ["b": 0x6E737F, "s": 0x33363F, "l": 0xF0F1F4, "o": 0x1E2026],
        ],
        // Where hats go.
        head: (8.5, 0))

    /// A fox with a white tip on its tail.
    private static let foxDrawing = PetDrawing(
        // Head and body.
        body: PixelArt(
            """
            .....o.....o....
            ....oso...oso...
            ....osbo.obso...
            .oo.obbbbbbbo...
            owwoobbbbbbbo...
            owwoobbebbebbo..
            obbbobbebbebbo..
            obbbowwbnnbwwo..
            .obbbowwwwwwo...
            .obbbboowwoo....
            ..obbbbbooo.....
            ..obbbbbbbbo....
            ..obbbbbwwbo....
            """,
            // Its colors.
            colors: [
                "b": 0xE8703A, "s": 0x5A2C22, "w": 0xFFF6EA, "l": 0xFFF6EA, "o": 0x45201A, "e": 0x1F1210, "n": 0x2A1512,
                "p": 0xF7B7B0,
            ]),
        // Closed eyes.
        asleep: [5: "owwoobbbbbbbbo..", 6: "obbbobbebbebbo.."],
        // Standing, one step, the other step.
        legs: [
            ["..obbo...obbo...", "..oooo...oooo..."], [".obbo.....obbo..", ".ooo.......ooo.."],
            ["...obbo.obbo....", "...oooo.oooo...."],
        ],
        // On the floor.
        floor: "..oooooooooo....",
        // Its coats.
        coats: [
            [:], ["b": 0xE9EEF5, "s": 0x8FA3BF, "o": 0x41506A, "e": 0x23304A, "n": 0x2B3448],
            ["b": 0x6B5B7B, "s": 0x3A2F47, "w": 0xEADFF2, "l": 0xEADFF2, "o": 0x251C30],
        ],
        // Where hats go.
        head: (8.5, 3))

    /// A frog with a wide mouth.
    private static let frogDrawing = PetDrawing(
        // Head and body.
        body: PixelArt(
            """
            ...ooo....ooo...
            ..owwwo..owwwo..
            ..owewo..owewo..
            ..owewoooowewo..
            ..obbbbbbbbbbo..
            .obbbbbbbbbbbbo.
            .obpbbbbbbbbpbo.
            .obbobbbbbbobbo.
            .obbboooooobbbo.
            .sbbllllllllbbs.
            """,
            // Its colors.
            colors: [
                "b": 0x7CC36A, "s": 0x3F7D3A, "w": 0xFDFDF2, "l": 0xE6F5C4, "o": 0x23482A, "e": 0x1B2A1C, "p": 0xF4A3A0,
            ]),
        // Closed eyes.
        asleep: [1: "..obbbo..obbbo..", 2: "..obbbo..obbbo..", 3: "..oooooooooooo.."],
        // Standing, one step, the other step.
        legs: [
            ["..obbo....obbo..", "..oooo....oooo.."], [".obbo.....obbo..", ".oooo......ooo.."],
            ["...obbo..obbo...", "...oooo..oooo..."],
        ],
        // On the floor.
        floor: "..oooooooooooo..",
        // Its coats.
        coats: [
            [:], ["b": 0xF2A03D, "s": 0xB9651B, "l": 0xFFE9B8, "o": 0x5A2E0C],
            ["b": 0x6FB7E8, "s": 0x3777A8, "l": 0xDDF3FF, "o": 0x1C3C58],
        ],
        // Where hats go.
        head: (8, 0))

    /// An owl with large eyes.
    private static let owlDrawing = PetDrawing(
        // Head and body.
        body: PixelArt(
            """
            ..o..........o..
            ..oboooooooobo..
            ..obbbbbbbbbbo..
            .obbwwwbbwwwbbo.
            .obwwewwwwewwbo.
            .obwwewnnwewwbo.
            .obbwwwnnwwwbbo.
            .osbbbbnnbbbbso.
            .ossbllllllbsso.
            .ossllsllsllsso.
            .osslllsslllsso.
            ..osbllllllbso..
            """,
            // Its colors.
            colors: [
                "b": 0x8E7CC3, "s": 0x5E4B99, "w": 0xFFF9EC, "l": 0xD9CFF2, "o": 0x33265C, "e": 0x1D1533, "n": 0xF5B335,
            ]),
        // Closed eyes.
        asleep: [4: ".obwwwwwwwwwwbo.", 5: ".obwooonnooowbo."],
        // Standing, one step, the other step.
        legs: [
            ["...ooooooooooo..", "....nn....nn...."], ["...ooooooooooo..", "...nn......nn..."],
            ["...ooooooooooo..", ".....nn..nn....."],
        ],
        // On the floor.
        floor: "...ooooooooooo..",
        // Its coats.
        coats: [
            [:], ["b": 0xB98A5E, "s": 0x82593A, "l": 0xF0DBC0, "o": 0x43291A, "e": 0x2A1810],
            ["b": 0xE9EDF2, "s": 0xA9B6C6, "l": 0xFFFFFF, "o": 0x4B5A6C, "e": 0x233040],
        ],
        // Where hats go.
        head: (8, 1))

    /// An island that ran away: a notch with eyes and two feet.
    private static let isletDrawing = PetDrawing(
        // Head and body.
        body: PixelArt(
            """
            .oooooooooooooo.
            .obbbbbbbbbbbbo.
            .obbbbbbbbbbbbo.
            .obbbwebbbwebbo.
            .obbbeebbbeebbo.
            .obbpbbbbbbbpbo.
            .obbbbblllbbbbo.
            ..obbbbbbbbbbo..
            ...oooooooooo...
            """,
            // Its colors.
            colors: [
                "b": 0x2B2D36, "s": 0x15161B, "w": 0xFFFFFF, "l": 0x7FE0D0, "o": 0x0B0B0E, "e": 0xBFE9FF, "p": 0xFF8FA3,
            ]),
        // Closed eyes.
        asleep: [3: ".obbbbbbbbbbbbo.", 4: ".obbeeebbeeebbo."],
        // Standing, one step, the other step.
        legs: [
            ["....obo..obo....", "....ooo..ooo...."], ["...obo....obo...", "...ooo....ooo..."],
            [".....obo.obo....", ".....ooo.ooo...."],
        ],
        // On the floor.
        floor: nil,
        // Its coats.
        coats: [
            [:], ["b": 0x5B4BD6, "s": 0x3B2FA0, "l": 0xFFD86B, "o": 0x1F1860, "e": 0xE6E2FF],
            ["b": 0xF07A93, "s": 0xC2506A, "l": 0xFFF0C2, "o": 0x6E2438, "e": 0xFFF4F7],
        ],
        // Where hats go.
        head: (8, 0))
}

extension PetHat {
    /// The hat's picture.
    var art: PixelArt {
        // One each.
        switch self {
        // A paper cone.
        case .party:
            // Drawn.
            PixelArt(
                """
                ...1...
                ..121..
                ..232..
                .21312.
                """, colors: ["1": 0xFFD84D, "2": 0xF25C78, "3": 0x5AB9F0])
        // A bow.
        case .bow:
            // Drawn.
            PixelArt(
                """
                11.11
                12321
                11.11
                """, colors: ["1": 0xF25C78, "2": 0xC93A58, "3": 0xFFC2CF])
        // For special evenings.
        case .top:
            // Drawn.
            PixelArt(
                """
                ..11111..
                ..11111..
                ..22222..
                111111111
                """, colors: ["1": 0x25262E, "2": 0xD9445B])
        // For the ruler of the desktop.
        case .crown:
            // Drawn.
            PixelArt(
                """
                1.1.1.1
                1212121
                1131311
                1111111
                """, colors: ["1": 0xF7C33B, "2": 0xFFE58A, "3": 0xE2566F])
        // With stars.
        case .wizard:
            // Drawn.
            PixelArt(
                """
                ......11.
                ....1111.
                ...11211.
                ..121111.
                .1111121.
                333333333
                """, colors: ["1": 0x4C4FB3, "2": 0xFFE27A, "3": 0x34367F])
        // For cold days.
        case .beanie:
            // Drawn.
            PixelArt(
                """
                ....2....
                ..11111..
                .1131311.
                .2222222.
                """, colors: ["1": 0x3E8E7E, "2": 0xF4F1E6, "3": 0x65B8A6])
        // For sunny ones.
        case .cap:
            // Drawn.
            PixelArt(
                """
                ..1111...
                .111111..
                .1112111.
                .33333333
                """, colors: ["1": 0x3B7DD8, "2": 0xFFFFFF, "3": 0x27579B])
        // Picked this morning.
        case .flower:
            // Drawn.
            PixelArt(
                """
                .1.1.
                11211
                .121.
                """, colors: ["1": 0xFF9EC4, "2": 0xFFD84D])
        }
    }
}

extension PetFurniture {
    /// The picture.
    var art: PixelArt {
        // One each.
        switch self {
        // Soft, with three stripes.
        case .rug:
            // Drawn.
            PixelArt(
                """
                ..1111111111111111111111..
                .112222222222222222222211.
                11223332223332223332222211
                .112222222222222222222211.
                ..1111111111111111111111..
                """, colors: ["1": 0xB4474F, "2": 0xE07A6B, "3": 0xF6D9A8])
        // In a pot.
        case .plant:
            // Drawn.
            PixelArt(
                """
                ....11....
                .11.12.11.
                .121121121
                ..1211211.
                ...12121..
                ....121...
                ...33333..
                ...34443..
                ...34443..
                ....333...
                """, colors: ["1": 0x3F8F4F, "2": 0x74C46B, "3": 0x9A4F2E, "4": 0xD07A4C])
        // With a cushion.
        case .bed:
            // Drawn.
            PixelArt(
                """
                .1111..........1111.
                122221........122221
                12222211111111222221
                12223333333333332221
                12333333333333333321
                .111111111111111111.
                """, colors: ["1": 0x3C4C86, "2": 0x6E86D6, "3": 0xF2EBDA])
        // For reading.
        case .lamp:
            // Drawn.
            PixelArt(
                """
                ..1111..
                .122221.
                12222221
                12222221
                11111111
                ...33...
                ...33...
                ...33...
                ...33...
                ...33...
                ...33...
                ...33...
                ..3333..
                .333333.
                """, colors: ["1": 0xC9812F, "2": 0xFFE08A, "3": 0x5B4636])
        // With a view of two hills.
        case .window:
            // Drawn.
            PixelArt(
                """
                11111111111111
                12222221222221
                12222221222441
                12222221224441
                12222221222441
                11111111111111
                12222221222221
                12255221222221
                12555521225521
                15555551555551
                11111111111111
                3333333333333.
                """, colors: ["1": 0xF3E6CF, "2": 0x8FD0F5, "3": 0xC7AE86, "4": 0xFFE27A, "5": 0x7DBE72])
        // Of a mountain.
        case .picture:
            // Drawn.
            PixelArt(
                """
                111111111111
                122222222221
                122233222221
                122333322321
                124444444441
                124444444441
                111111111111
                """, colors: ["1": 0x8A5A34, "2": 0xBFE3F2, "3": 0x8C8FB5, "4": 0x6FAF6A])
        // Full of books.
        case .shelf:
            // Drawn.
            PixelArt(
                """
                11111111111111
                12344253662341
                12344253662341
                12344253662341
                11111111111111
                16632245553441
                16632245553441
                16632245553441
                11111111111111
                1............1
                1............1
                """,
                colors: [
                    "1": 0x7A4E2D, "2": 0xD9535B, "3": 0x4F9BD9, "4": 0xF2C14E, "5": 0x6CB66F, "6": 0x9B6CC9,
                    "7": 0xE9E2D2,
                ])
        // With a white stripe.
        case .ball:
            // Drawn.
            PixelArt(
                """
                ..111..
                .12231.
                1223331
                1233321
                1333221
                .13221.
                ..111..
                """, colors: ["1": 0x7A2432, "2": 0xF25C68, "3": 0xFFF3DE])
        }
    }
}

extension PetEffect {
    /// The picture.
    var art: PixelArt {
        // One each.
        switch self {
        // It likes you.
        case .heart:
            // Drawn.
            PixelArt(
                """
                .11.11.
                1221221
                1222221
                .12221.
                ..121..
                ...1...
                """, colors: ["1": 0x8E1F3B, "2": 0xFF5C7A])
        // Music.
        case .note:
            // Drawn.
            PixelArt(
                """
                ..1111
                ..1..1
                ..1..1
                .11.11
                111111
                .1..1.
                """, colors: ["1": 0xFFFFFF])
        // It's hot.
        case .drop:
            // Drawn.
            PixelArt(
                """
                ..1..
                .121.
                .121.
                12231
                12221
                .111.
                """, colors: ["1": 0x2A6FB0, "2": 0x7CC8FF, "3": 0xFFFFFF])
        // It sleeps.
        case .zed:
            // Drawn.
            PixelArt(
                """
                1111
                ..1.
                .1..
                1111
                """, colors: ["1": 0xFFFFFF])
        // It's cold.
        case .flake:
            // Drawn.
            PixelArt(
                """
                ..1..
                1.1.1
                .111.
                1.1.1
                ..1..
                """, colors: ["1": 0xCDEBFF])
        // Something good happened.
        case .spark:
            // Drawn.
            PixelArt(
                """
                ...1...
                ...1...
                ..121..
                1122211
                ..121..
                ...1...
                ...1...
                """, colors: ["1": 0xFFD84D, "2": 0xFFF6CF])
        // Food.
        case .bowl:
            // Drawn.
            PixelArt(
                """
                ..33.33..
                .3333333.
                111111111
                .1222221.
                .1122211.
                """, colors: ["1": 0x2F6FA8, "2": 0x5BA6E0, "3": 0x9A5B34])
        // A toy.
        case .ball:
            // Drawn.
            PixelArt(
                """
                ..111..
                .12231.
                1223331
                1233321
                1333221
                .13221.
                ..111..
                """, colors: ["1": 0x7A2432, "2": 0xF25C68, "3": 0xFFF3DE])
        }
    }
}
