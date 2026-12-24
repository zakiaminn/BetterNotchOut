// NotchUI draws the island in the user's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The picture of the user's island: their colors, their font and their tabs, with made-up contents. What's really
/// on the island (songs, messages, events) never gets into it.
struct NotchCard: View {
    /// The picture's size in points; twice that in pixels.
    static let size = CGSize(width: 960, height: 540)

    /// The island's look.
    let theme: IslandTheme
    /// The symbols of the tabs in the bar.
    let tabs: [String]

    /// The look, without what a picture can't show: glass needs something behind it.
    private var look: IslandTheme {
        // A copy.
        var look = theme
        // Its fill instead.
        look.material = .solid
        // Nothing shines through a picture.
        look.fill.opacity = 1
        // At its usual size.
        look.layoutScale = 1
        // Ready.
        return look
    }

    /// The island at the top edge, and the app's name below.
    var body: some View {
        // On a colored ground.
        ZStack(alignment: .top) {
            // The ground.
            ShareBackdrop()
            // The island, larger than life.
            island.frame(width: 580, height: 224).scaleEffect(1.4, anchor: .top)
            // Below it.
            VStack(spacing: 4) {
                // Down.
                Spacer()
                // Whose.
                Text("My notch", bundle: .module).font(.system(size: 34, weight: .bold, design: .rounded))
                // A name, not translated.
                Text(verbatim: "BetterNotchOut").font(.system(size: 19, weight: .semibold, design: .rounded))
                    // Quieter.
                    .opacity(0.8)
            }
            // On the ground.
            .foregroundStyle(.white).padding(.bottom, 44)
        }
        // For the tiles.
        .environment(\.islandTheme, look)
    }

    /// An open island.
    private var island: some View {
        // The bar above the contents.
        VStack(spacing: 14) {
            // Beside the notch.
            HStack(spacing: 14) {
                // As many as fit on one side.
                ForEach(Array(tabs.prefix(7).enumerated()), id: \.offset) { index, symbol in
                    // The first one is open.
                    Image(systemName: symbol).foregroundStyle(index == 0 ? look.primary : look.secondary)
                }
                // The notch and the other side.
                Spacer()
                // Like the button there.
                Image(systemName: "gearshape").foregroundStyle(look.secondary)
            }
            // Small, as in the bar.
            .font(.system(size: 12, weight: .medium)).frame(height: 20)
            // Three cards.
            HStack(spacing: 10) {
                // Music.
                NotchCardTile(systemImage: "music.note", title: Text("Your music", bundle: .module)) {
                    // Half way through.
                    IslandMeter(level: 0.55, higherIsBetter: true)
                }
                // Weather.
                NotchCardTile(systemImage: "sun.max.fill", title: Text("Your weather", bundle: .module)) {
                    // A sunny week.
                    IslandSparkline([0.2, 0.45, 0.35, 0.65, 0.85, 0.7, 1], capacity: 7)
                }
                // A timer.
                NotchCardTile(systemImage: "timer", title: Text("Your day", bundle: .module)) {
                    // Nearly there.
                    IslandMeter(level: 0.8, higherIsBetter: true)
                }
            }
        }
        // Off the edges.
        .padding(.top, 8).padding(.horizontal, 30).padding(.bottom, 20)
        // All of it.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The user's fill in the island's shape.
        .background {
            // As open as it gets.
            IslandBackground(theme: look, shape: IslandShape(topCornerRadius: 12, bottomCornerRadius: 28), expansion: 1)
        }
    }
}

/// A made-up card on the island in the picture.
private struct NotchCardTile<Content: View>: View {
    /// Its symbol.
    let systemImage: String
    /// Its name.
    let title: Text
    /// What it shows.
    @ViewBuilder let content: Content
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A symbol, a name and something that moves.
    var body: some View {
        // One below the other.
        VStack(alignment: .leading, spacing: 10) {
            // Large.
            Image(systemName: systemImage).font(.system(size: 26, weight: .medium)).foregroundStyle(theme.accent)
            // Apart.
            Spacer(minLength: 0)
            // The name.
            title.font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(1).minimumScaleFactor(0.7)
            // The rest, as high in every card.
            content.frame(height: 20)
        }
        // Off its edges.
        .padding(14)
        // As large as its neighbors.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Its plate.
        .background(theme.subtle, in: .rect(cornerRadius: 16))
    }
}
