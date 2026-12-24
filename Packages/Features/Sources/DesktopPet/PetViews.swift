// NotchKit provides the feature.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// A small picture with sharp pixels.
struct PixelImage: View {
    /// The picture.
    let image: CGImage?
    /// How many points a pixel has.
    let scale: CGFloat

    /// The picture, or nothing.
    var body: some View {
        // It can always be made; this is for safety.
        if let image {
            // Only a picture; the words next to it say what it is.
            Image(decorative: image, scale: 1).interpolation(.none).resizable()
                // As large as asked.
                .frame(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        }
    }
}

extension Color {
    /// A color of the pixel art.
    /// - Parameter pixel: Red, green and blue.
    init(pixel: UInt32) {
        // One byte each.
        self.init(
            .sRGB, red: Double(pixel >> 16 & 255) / 255, green: Double(pixel >> 8 & 255) / 255,
            blue: Double(pixel & 255) / 255)
    }
}

/// The pet's room, with everything that stands in it.
struct PetRoomView: View {
    /// The pets and the room.
    let book: PetBook
    /// What the pet is doing.
    let moment: PetMoment
    /// How many points a pixel has.
    var scale: CGFloat = 2.5

    /// The room in pixels.
    static let size = (width: 88, height: 48)
    /// Where the floor begins, from above.
    static let floor = 34

    /// Where a piece stands: its left edge and its lower edge, in pixels from the upper left corner.
    /// - Parameter piece: The piece.
    static func place(of piece: PetFurniture) -> (x: Int, bottom: Int) {
        // One each.
        switch piece {
        // Under the pet.
        case .rug: (31, 47)
        // In front.
        case .ball: (66, 46)
        // By the wall.
        case .plant: (76, 37)
        // At the left.
        case .bed: (3, 44)
        // On the wall.
        case .picture: (55, 17)
        // By the bed.
        case .lamp: (24, 36)
        // On the wall.
        case .window: (6, 19)
        // By the wall.
        case .shelf: (58, 36)
        }
    }

    /// How the pet looks in its room.
    private var pose: PetPose {
        // It does the same as outside, but keeps still.
        switch moment {
        // Asleep.
        case .nap, .night, .quiet: .sleep
        // Down.
        case .rest, .heat, .lowBattery: .lie
        // On its feet.
        default: .stand
        }
    }

    /// The walls, the furniture and the pet.
    var body: some View {
        // The colors.
        let colors = PetWall.colors[PetWall.colors.indices.contains(book.wall) ? book.wall : 0]
        // The size.
        let (width, height) = (CGFloat(Self.size.width) * scale, CGFloat(Self.size.height) * scale)
        // From the upper left corner.
        ZStack(alignment: .topLeading) {
            // The wall.
            Color(pixel: colors.wall)
            // The floor.
            Color(pixel: colors.floor)
                // The lower part.
                .frame(height: CGFloat(Self.size.height - Self.floor) * scale)
                // Down there.
                .offset(y: CGFloat(Self.floor) * scale)
            // From the back to the front.
            ForEach(Self.order.filter(book.furniture.contains)) { piece in
                // Its picture.
                let art = piece.art
                // Its place.
                let place = Self.place(of: piece)
                // There.
                PixelImage(image: PetSprite.image(of: art), scale: scale)
                    // From the corner.
                    .offset(x: CGFloat(place.x) * scale, y: CGFloat(place.bottom - art.height) * scale)
            }
            // The pet, in the middle of the rug.
            PixelImage(image: PetSprite.image(of: book.pet, pose: pose), scale: scale)
                // On the floor.
                .offset(x: 36 * scale, y: CGFloat(45 - PetSprite.height) * scale)
        }
        // As large as the room.
        .frame(width: width, height: height, alignment: .topLeading)
        // The furniture has its places.
        .keepsLeftOnLeft()
        // Round corners.
        .clipShape(.rect(cornerRadius: 12))
        // One picture for VoiceOver.
        .accessibilityElement().accessibilityLabel(Text(verbatim: "\(book.pet.name): \(moment.title)"))
    }

    /// The pieces from the back to the front.
    private static let order: [PetFurniture] = [.window, .picture, .shelf, .plant, .lamp, .rug, .bed, .ball]
}

/// The tab: the room on the left, and what can be changed on the right.
struct PetTabView: View {
    /// The parts of the tab.
    enum Page: String, CaseIterable, Identifiable {
        /// Which pet, and its coat.
        case pet
        /// What it wears.
        case hats
        /// What's in the room.
        case room
        /// The field guide.
        case guide

        /// The part itself.
        var id: String { rawValue }
        /// Its name.
        var title: String {
            // One each.
            switch self {
            // Who.
            case .pet: String(localized: "Pets", bundle: .texts)
            // What it wears.
            case .hats: String(localized: "Hats", bundle: .texts)
            // Where it lives.
            case .room: String(localized: "Room", bundle: .texts)
            // What can happen.
            case .guide: String(localized: "Field Guide", bundle: .texts)
            }
        }
    }

    /// The feature.
    let feature: DesktopPetFeature
    /// The part that's open.
    @State var page = Page.pet
    /// The island's colors and fonts.
    @Environment(\.islandTheme) private var theme

    /// Both halves.
    var body: some View {
        // Side by side.
        HStack(alignment: .top, spacing: 16) {
            // The room and its buttons.
            VStack(alignment: .leading, spacing: 8) { home }
                // As wide as the room.
                .frame(width: CGFloat(PetRoomView.size.width) * 2.5)
            // The rest.
            VStack(alignment: .leading, spacing: 10) {
                // The parts.
                Picker(selection: $page) {
                    // By name.
                    ForEach(Page.allCases) { page in Text(verbatim: page.title).tag(page) }
                } label: {
                    // For VoiceOver.
                    Text("Section", bundle: .texts)
                }
                // Side by side.
                .pickerStyle(.segmented).labelsHidden()
                // The open one.
                ScrollView { content.frame(maxWidth: .infinity, alignment: .leading) }
                    // No bar in the way.
                    .scrollIndicators(.never)
            }
        }
    }

    /// The room, the level and two buttons.
    @ViewBuilder private var home: some View {
        // The pets.
        let book = feature.model.book
        // The room, with a heart after each kindness.
        PetRoomView(book: book, moment: feature.model.moment)
            // Above the pet.
            .overlay(alignment: .top) { PetCheer(count: feature.model.cheers, care: feature.model.lastCare) }
            // Patted here, too.
            .onTapGesture { feature.care(.pat) }
            // Said.
            .accessibilityAddTraits(.isButton).accessibilityHint(Text("Pats your pet", bundle: .texts))
        // Its name and level.
        HStack {
            // Its name.
            Text(verbatim: book.pet.name).font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(1)
            // Apart.
            Spacer()
            // Its level.
            Text("Level \(book.pet.level)", bundle: .texts)
                // Smaller.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
        }
        // On the way to the next one.
        IslandMeter(level: book.pet.progress, higherIsBetter: true)
        // Two buttons.
        HStack(spacing: 8) {
            // Food.
            Button(String(localized: "Feed", bundle: .texts)) { feature.care(.meal) }
            // The ball.
            Button(String(localized: "Play", bundle: .texts)) { feature.care(.game) }
            // Apart.
            Spacer()
            // Out or home.
            Button(
                feature.isOut
                    ? String(localized: "Send Home", bundle: .texts) : String(localized: "Let Out", bundle: .texts)
            ) { feature.isOut.toggle() }
        }
        // Like all buttons in the island.
        .buttonStyle(IslandPillButtonStyle())
    }

    /// The open part.
    @ViewBuilder private var content: some View {
        // The pets.
        let book = feature.model.book
        // One each.
        switch page {
        // Who.
        case .pet: PetChooser(feature: feature)
        // What it wears.
        case .hats:
            // Several in a row.
            PetGrid {
                // Without one.
                PetTile(
                    title: String(localized: "None", bundle: .texts), level: nil, isOn: book.pet.hat == nil,
                    action: { feature.edit { $0.pet.hat = nil } }, picture: { Image(systemName: "nosign") })
                // Each hat.
                ForEach(PetHat.allCases) { hat in
                    // With the level that brings it.
                    PetTile(
                        title: hat.title, level: hat.level > book.pet.level ? hat.level : nil,
                        isOn: book.pet.hat == hat, action: { feature.edit { $0.pet.hat = hat } },
                        picture: { PixelImage(image: PetSprite.image(of: hat.art), scale: 2.5) })
                }
            }
        // Where it lives.
        case .room:
            // From the top.
            VStack(alignment: .leading, spacing: 10) {
                // Several in a row.
                PetGrid {
                    // Each piece.
                    ForEach(PetFurniture.allCases) { piece in
                        // With the level that brings it.
                        PetTile(
                            title: piece.title, level: piece.level > book.highestLevel ? piece.level : nil,
                            isOn: book.furniture.contains(piece),
                            action: {
                                // In or out.
                                feature.edit {
                                    // Out if it was there.
                                    if $0.furniture.remove(piece) == nil { $0.furniture.insert(piece) }
                                }
                            }, picture: { PixelImage(image: PetSprite.image(of: piece.art), scale: 1.8) })
                    }
                }
                // The walls.
                PetSwatches(
                    title: String(localized: "Walls", bundle: .texts), colors: PetWall.colors.map(\.wall),
                    selection: book.wall
                ) { index in feature.edit { $0.wall = index } }
            }
        // What can happen.
        case .guide: PetGuide(feature: feature)
        }
    }
}

/// A heart, a bowl or a ball that appears for a moment after a click.
private struct PetCheer: View {
    /// Counts the clicks.
    let count: Int
    /// What the last one was.
    let care: PetCare
    /// Whether it can be seen.
    @State private var isShown = false
    /// Whether movement is unwelcome.
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// The picture for each.
    private var effect: PetEffect {
        // One each.
        switch care {
        // A heart.
        case .pat: .heart
        // A bowl.
        case .meal: .bowl
        // The ball.
        case .game: .ball
        }
    }

    /// Above the pet.
    var body: some View {
        // Its picture.
        PixelImage(image: PetSprite.image(of: effect.art), scale: 2.5)
            // In and out.
            .opacity(isShown ? 1 : 0)
            // A little upwards.
            .offset(y: isShown && !reducesMotion ? 14 : 22)
            // Only for the eyes.
            .accessibilityHidden(true).allowsHitTesting(false)
            // After each click.
            .task(id: count) {
                // Not when the tab opens.
                guard count > 0, hasClicked else {
                    hasClicked = true
                    return
                }
                // In.
                withAnimation(.easeOut(duration: 0.2)) { isShown = true }
                // For a moment.
                try? await Task.sleep(for: .seconds(0.9))
                // Out.
                withAnimation(.easeIn(duration: 0.3)) { isShown = false }
            }
    }

    /// Whether the tab was open before the click.
    @State private var hasClicked = false
}

/// Tiles, as many in a row as fit.
private struct PetGrid<Content: View>: View {
    /// The tiles.
    @ViewBuilder let content: Content

    /// The grid.
    var body: some View {
        // All as wide.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) { content }
    }
}

/// Something that can be chosen.
private struct PetTile<Picture: View>: View {
    /// Its name.
    let title: String
    /// The level that brings it, if it isn't here yet.
    let level: Int?
    /// Whether it's chosen.
    let isOn: Bool
    /// Chooses it.
    let action: () -> Void
    /// Its picture.
    @ViewBuilder let picture: Picture
    /// The island's colors and fonts.
    @Environment(\.islandTheme) private var theme

    /// A button with a picture and a name.
    var body: some View {
        // The whole tile.
        Button(action: action) {
            // From the top.
            VStack(spacing: 4) {
                // The picture, on a plate, since some of it is as black as the island.
                picture.frame(height: 30).frame(maxWidth: .infinity).padding(.vertical, 2)
                    // A quiet blue.
                    .background(Color(pixel: 0x66758F), in: .rect(cornerRadius: 7))
                    // Pale until it's here.
                    .opacity(level == nil ? 1 : 0.3)
                // Its name, or when it comes.
                Text(verbatim: level.map { String(localized: "Level \($0)", bundle: .texts) } ?? title)
                    // Small.
                    .font(theme.font(.caption)).lineLimit(1).minimumScaleFactor(0.8)
                    // Paler until it's here.
                    .foregroundStyle(level == nil ? theme.primary : theme.secondary)
            }
            // Room.
            .padding(6).frame(maxWidth: .infinity)
            // Brighter if chosen.
            .background(theme.subtle.opacity(isOn ? 1 : 0.4), in: .rect(cornerRadius: 10))
            // A line around the chosen one.
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(theme.primary.opacity(isOn ? 0.6 : 0)) }
            // All of it can be clicked.
            .contentShape(.rect)
        }
        // Without a frame.
        .buttonStyle(.plain).disabled(level != nil)
        // Its name, also if it isn't here yet.
        .accessibilityLabel(Text(verbatim: title))
        // When it comes.
        .accessibilityValue(Text(verbatim: level.map { String(localized: "Level \($0)", bundle: .texts) } ?? ""))
        // Chosen.
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Colors that can be chosen.
struct PetSwatches: View {
    /// What they're for.
    let title: String
    /// The colors.
    let colors: [UInt32]
    /// The chosen one.
    let selection: Int
    /// Chooses one.
    let choose: (Int) -> Void

    /// Circles in a row.
    var body: some View {
        // Side by side.
        HStack(spacing: 8) {
            // What they're for.
            Text(verbatim: title).font(.caption).foregroundStyle(.secondary)
            // Each.
            ForEach(colors.indices, id: \.self) { index in
                // A button.
                Button {
                    // This one.
                    choose(index)
                } label: {
                    // A circle.
                    Circle().fill(Color(pixel: colors[index])).frame(width: 20, height: 20)
                        // A line around the chosen one.
                        .overlay { Circle().strokeBorder(.primary, lineWidth: index == selection ? 2 : 0) }
                }
                // Without a frame.
                .buttonStyle(.plain)
                // They have no names.
                .accessibilityLabel(Text("\(title) \(index + 1)", bundle: .texts))
                // Chosen.
                .accessibilityAddTraits(index == selection ? .isSelected : [])
            }
        }
    }
}

/// Chooses a pet and its coat.
private struct PetChooser: View {
    /// The feature.
    let feature: DesktopPetFeature

    /// All kinds, then the coats.
    var body: some View {
        // The pets.
        let book = feature.model.book
        // From the top.
        VStack(alignment: .leading, spacing: 10) {
            // Several in a row.
            PetGrid {
                // Each kind.
                ForEach(PetSpecies.allCases) { species in
                    // With its own coat, if it lives here.
                    let pet = book.pets.first { $0.species == species } ?? Pet(species: species, adopted: Date())
                    // Its name, or its kind.
                    PetTile(
                        title: book.pets.contains { $0.species == species } ? pet.name : species.title, level: nil,
                        isOn: book.current == species, action: { feature.choose(species) },
                        picture: { PixelImage(image: PetSprite.image(of: pet, pose: .stand), scale: 1.4) })
                }
            }
            // Its coats.
            PetSwatches(
                title: String(localized: "Coat", bundle: .texts), colors: book.pet.species.coatColors,
                selection: book.pet.coat
            ) { index in feature.edit { $0.pet.coat = index } }
            // What a new one means.
            IslandNote(
                Text("Every kind of pet has its own name, coat and level. The others wait at home.", bundle: .texts))
        }
    }
}

extension PetSpecies {
    /// The main color of each coat.
    var coatColors: [UInt32] {
        // The body's color, from the coat or from the drawing.
        drawing.coats.map { $0["b"] ?? drawing.body.colors["b"] ?? 0 }
    }
}

/// The field guide: a page for everything that can happen.
private struct PetGuide: View {
    /// The feature.
    let feature: DesktopPetFeature
    /// The island's colors and fonts.
    @Environment(\.islandTheme) private var theme

    /// How many pages are filled in, then the pages.
    var body: some View {
        // The filled ones.
        let seen = feature.model.book.seen
        // From the top.
        VStack(alignment: .leading, spacing: 8) {
            // How many.
            IslandNote(Text("\(seen.count) of \(PetMoment.allCases.count) seen", bundle: .texts))
            // Each page.
            ForEach(PetMoment.allCases) { moment in
                // Side by side.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // Seen or not.
                    Image(systemName: seen.contains(moment) ? "checkmark.circle.fill" : "questionmark.circle")
                        // Said below.
                        .foregroundStyle(theme.secondary).accessibilityHidden(true)
                    // The words.
                    VStack(alignment: .leading, spacing: 1) {
                        // Its name, once it was seen.
                        Text(verbatim: seen.contains(moment) ? moment.title : "???")
                            // Larger.
                            .font(theme.font(.body)).foregroundStyle(theme.primary)
                        // What happens, or a hint.
                        IslandNote(Text(verbatim: seen.contains(moment) ? moment.explanation : moment.hint))
                    }
                    // Read together.
                    .accessibilityElement(children: .combine)
                    // Apart.
                    Spacer(minLength: 4)
                    // Again.
                    if seen.contains(moment) {
                        // On the screen.
                        Button(String(localized: "Show Me", bundle: .texts)) { feature.show(moment) }
                            // Like all buttons in the island. It has to be out for it.
                            .buttonStyle(IslandPillButtonStyle()).disabled(!feature.model.isAwake)
                    }
                }
            }
        }
    }
}
