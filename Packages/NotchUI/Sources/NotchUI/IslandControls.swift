// SwiftUI provides the views.
import SwiftUI

/// A button drawn as a faint capsule, for actions inside the island.
public struct IslandPillButtonStyle: ButtonStyle {
    /// Whether it stands out: the one thing to do, or something on.
    let isProminent: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether it can be pressed.
    @Environment(\.isEnabled) private var isEnabled

    /// Creates the style.
    /// - Parameter isProminent: Whether it stands out.
    public init(isProminent: Bool = false) {
        // Kept.
        self.isProminent = isProminent
    }

    /// The label in its capsule.
    /// - Parameter configuration: The button.
    public func makeBody(configuration: Configuration) -> some View {
        // The label.
        configuration.label
            // Small.
            .font(theme.font(.caption))
            // One line.
            .lineLimit(1)
            // Bright.
            .foregroundStyle(theme.primary)
            // Room around it.
            .padding(.horizontal, 10)
            // A comfortable height.
            .padding(.vertical, 4)
            // The capsule.
            .background(Capsule().fill(isProminent ? theme.accent.opacity(0.7) : theme.subtle))
            // Dimmed while pressed or off.
            .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.4)
            // The whole capsule takes clicks.
            .contentShape(Capsule())
    }
}

/// A short dim line in a tab or card: why it's empty, or what went wrong.
public struct IslandNote: View {
    /// The words.
    let text: Text
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Creates the note.
    /// - Parameter text: The words.
    public init(_ text: Text) {
        // Kept.
        self.text = text
    }

    /// The words, small and dim.
    public var body: some View {
        // The words.
        text
            // Small.
            .font(theme.font(.caption))
            // Dim.
            .foregroundStyle(theme.secondary)
            // All of them, however narrow the card.
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A name on the left and its value on the right.
public struct IslandValueRow: View {
    /// The name.
    let title: String
    /// The value.
    let value: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Creates the row.
    /// - Parameters:
    ///   - title: The name.
    ///   - value: The value.
    public init(_ title: String, value: String) {
        // Kept.
        self.title = title
        // Kept.
        self.value = value
    }

    /// Both, on one line.
    public var body: some View {
        // Side by side.
        HStack(spacing: 6) {
            // The name, dim.
            Text(title).foregroundStyle(theme.secondary)
            // Apart.
            Spacer(minLength: 4)
            // The value, with digits that don't jiggle.
            Text(value).monospacedDigit().foregroundStyle(theme.primary)
        }
        // One line.
        .lineLimit(1)
        // Small.
        .font(theme.font(.caption))
        // Read together.
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar filled to a level.
public struct IslandMeter: View {
    /// The level, 0…1.
    let level: Double
    /// Whether more is better (a battery) or worse (a full disk).
    let higherIsBetter: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Creates the bar.
    /// - Parameters:
    ///   - level: The level; kept within 0…1.
    ///   - higherIsBetter: Whether more is better, for the color.
    public init(level: Double, higherIsBetter: Bool = false) {
        // Within the bar.
        self.level = min(max(level, 0), 1)
        // Kept.
        self.higherIsBetter = higherIsBetter
    }

    /// The track and the fill.
    public var body: some View {
        // As wide as it gets.
        GeometryReader { proxy in
            // The fill over the track.
            ZStack(alignment: .leading) {
                // The track.
                Capsule().fill(theme.subtle)
                // The fill.
                Capsule().fill(theme.levelColor(level, higherIsBetter: higherIsBetter))
                    // To its level.
                    .frame(width: proxy.size.width * level)
            }
        }
        // Thin.
        .frame(height: 4)
        // The text beside it says the number.
        .accessibilityHidden(true)
    }
}

/// A little line chart of the last readings, oldest on the left.
public struct IslandSparkline: View {
    /// The readings, 0…1.
    let values: [Double]
    /// How many readings fill the width.
    let capacity: Int
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Creates the chart.
    /// - Parameters:
    ///   - values: The readings, 0…1, oldest first.
    ///   - capacity: How many readings fill the width.
    public init(_ values: [Double], capacity: Int) {
        // Kept.
        self.values = values
        // At least two, for a line.
        self.capacity = max(capacity, 2)
    }

    /// The line.
    public var body: some View {
        // Drawn in one go.
        Canvas { context, size in
            // One reading isn't a line.
            guard values.count > 1 else { return }
            // Between readings.
            let step = size.width / CGFloat(capacity - 1)
            // The newest sits at the right edge.
            let start = size.width - step * CGFloat(values.count - 1)
            // The line.
            var line = Path()
            // Through every reading, higher is up.
            line.addLines(
                values.enumerated().map { index, value in
                    // Its place.
                    CGPoint(
                        x: start + step * CGFloat(index), y: size.height * (1 - min(max(value, 0), 1)))
                })
            // Drawn.
            context.stroke(line, with: .color(theme.accent), lineWidth: 1.5)
        }
        // The text beside it says the number.
        .accessibilityHidden(true)
    }
}

/// A search field in a faint box.
public struct IslandSearchField: View {
    /// What's typed.
    @Binding var text: String
    /// What to type, shown while it's empty.
    let prompt: String
    /// Runs on Return.
    let onSubmit: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Creates the field.
    /// - Parameters:
    ///   - text: What's typed.
    ///   - prompt: What to type, shown while it's empty.
    ///   - onSubmit: Runs on Return.
    public init(text: Binding<String>, prompt: String, onSubmit: @escaping @MainActor () -> Void = {}) {
        // Kept.
        _text = text
        // Kept.
        self.prompt = prompt
        // Kept.
        self.onSubmit = onSubmit
    }

    /// The icon and the field.
    public var body: some View {
        // Side by side.
        HStack(spacing: 6) {
            // What it's for.
            Image(systemName: "magnifyingglass").foregroundStyle(theme.secondary).accessibilityHidden(true)
            // The field.
            TextField(prompt, text: $text)
                // No box of its own.
                .textFieldStyle(.plain)
                // Bright.
                .foregroundStyle(theme.primary)
                // Return.
                .onSubmit { onSubmit() }
        }
        // Readable.
        .font(theme.font(.body))
        // Inside the box.
        .padding(.horizontal, 10)
        // A comfortable height.
        .padding(.vertical, 5)
        // The box.
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.subtle))
    }
}

/// Does something again and again while the view it's on is on screen.
private struct VisibleWork: ViewModifier {
    /// The time between two runs.
    let interval: Duration
    /// What to do.
    let work: @MainActor () async -> Void

    /// The view with the work tied to it.
    /// - Parameter content: The view.
    func body(content: Content) -> some View {
        // Cancelled when the view goes; started over when the interval changes.
        content.task(id: interval) {
            // Until then.
            while !Task.isCancelled {
                // Once.
                await work()
                // A pause macOS may stretch a little; cancelled with the view.
                try? await Task.sleep(for: interval, tolerance: interval / 10)
            }
        }
    }
}

extension View {
    /// Runs `work` right away and then again and again, only while this view is on screen.
    ///
    /// Readings that cost something (processor load, open ports) use this, so a closed island
    /// costs nothing.
    /// - Parameters:
    ///   - interval: The time between two runs.
    ///   - work: What to do.
    public func whileVisible(
        every interval: Duration, perform work: @escaping @MainActor () async -> Void
    ) -> some View {
        // A modifier of its own, not `task` right here: SwiftUI compiles `task(id:)` into each module
        // that calls it, and the Release optimizer would have features look for NotchUI's copy.
        modifier(VisibleWork(interval: interval, work: work))
    }

    /// Keeps left on the left, also in languages that are read from the right: for playback controls, which look the
    /// same everywhere, and for pictures of the screen. SwiftUI would mirror what's drawn, but not where the
    /// pointer is.
    public func keepsLeftOnLeft() -> some View {
        // For everything inside.
        environment(\.layoutDirection, .leftToRight)
    }

    /// How a feature's tab sits in the island: from the top, away from the sides.
    public func islandTabLayout() -> some View {
        // Away from the sides.
        padding(.horizontal, 12)
            // A little less above and below.
            .padding(.vertical, 6)
            // From the top.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
