// NotchKit provides the data and the settings.
import NotchKit
// NotchUI provides the backgrounds.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Everything between the clock and the password field: the line under the clock, the lyrics and the
/// widgets.
struct LockWidgetsView: View {
    /// What features offer.
    let glances: GlanceCenter
    /// How it should look.
    let settings: SettingsStore
    /// The screen it's on.
    let geometry: LockWidgetsGeometry
    /// Whether examples stand in for what's missing.
    let isPreview: Bool

    /// Drawn again each minute, and when something changes.
    var body: some View {
        // Events begin and end, the sun sets.
        TimelineView(.everyMinute) { context in
            // What there is right now.
            let data = LockWidgetsData(glances, now: context.date, isPreview: isPreview)
            // The song's words take the room when they're wanted and there are any.
            let song = settings[LockWidgetsSettings.lyrics] ? data.music : nil
            // Only with words.
            let lyrics = song.flatMap { $0.lyrics.isEmpty ? nil : $0 }
            // From the clock down.
            VStack(spacing: 0) {
                // Right under the clock.
                LockGlanceLine(data: data, settings: settings, now: context.date)
                // The lyrics, with the widgets in one strip under them.
                if let lyrics {
                    // The words.
                    LockLyricsView(
                        music: lyrics, size: settings[LockWidgetsSettings.lyricsSize],
                        showsTranslation: settings[LockWidgetsSettings.lyricsTranslation])
                    // The rest.
                    strip(data, now: context.date)
                } else {
                    // The widgets, where they were put.
                    VerticalPlacement(position: settings[LockWidgetsSettings.height]) {
                        // Cards or a strip.
                        if settings[LockWidgetsSettings.layout] == .strip {
                            // One line.
                            strip(data, now: context.date)
                        } else {
                            // Many cards.
                            cards(data, now: context.date)
                        }
                    }
                    // Left, center or right.
                    .frame(
                        maxWidth: .infinity,
                        alignment: Alignment(horizontal: settings[LockWidgetsSettings.side].alignment, vertical: .top))
                }
            }
        }
        // Away from the edges.
        .padding(.horizontal, LockWidgetsGeometry.margin)
        // White on dark, whatever the wallpaper is.
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        // Places on the screen don't change with the language.
        .environment(\.layoutDirection, .leftToRight)
    }

    /// The cards that are on and have something to show.
    /// - Parameter data: What there is.
    private func shown(_ data: LockWidgetsData) -> [GlanceKind] {
        // In the chosen order.
        LockWidgetsSettings.shownCards(in: settings).filter(data.has)
    }

    /// The cards in rows.
    /// - Parameters:
    ///   - data: What there is.
    ///   - now: The time.
    private func cards(_ data: LockWidgetsData, now: Date) -> some View {
        // What's shown.
        let kinds = shown(data)
        // How much each says.
        let density = settings[LockWidgetsSettings.density]
        // How large each is.
        let size = LockWidgetsGeometry.cardSize(density)
        // Where they are.
        let side = settings[LockWidgetsSettings.side]
        // Cut into rows.
        let rows = LockWidgetsGeometry.rows(
            kinds, columns: geometry.columns(count: kinds.count, side: side, density: density))
        // Above each other.
        return VStack(alignment: side.alignment, spacing: LockWidgetsGeometry.spacing) {
            // Each row.
            ForEach(rows, id: \.self) { row in
                // Next to each other.
                HStack(spacing: LockWidgetsGeometry.spacing) {
                    // Each card.
                    ForEach(row, id: \.self) { kind in
                        // One line, or everything.
                        Group {
                            // As chosen.
                            if density == .compact {
                                // One line.
                                LockLineView(
                                    kind: kind, data: data, now: now,
                                    showsTitles: settings[LockWidgetsSettings.showsTitles])
                            } else {
                                // Everything.
                                LockCardView(
                                    kind: kind, data: data, now: now,
                                    showsTitles: settings[LockWidgetsSettings.showsTitles])
                            }
                        }
                        // All the same size.
                        .padding(.horizontal, 14).frame(width: size.width, height: size.height)
                        // On its background.
                        .widgetPlate(
                            settings[LockWidgetsSettings.plate].style, cornerRadius: density == .compact ? 16 : 22)
                    }
                }
            }
        }
    }

    /// Everything in one line.
    /// - Parameters:
    ///   - data: What there is.
    ///   - now: The time.
    @ViewBuilder
    private func strip(_ data: LockWidgetsData, now: Date) -> some View {
        // What's shown.
        let kinds = shown(data)
        // Nothing at all needs no strip.
        if !kinds.isEmpty {
            // Next to each other.
            HStack(spacing: 14) {
                // Each part.
                ForEach(kinds, id: \.self) { kind in
                    // A thin line between two.
                    if kind != kinds.first { Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 20) }
                    // One line each.
                    LockLineView(
                        kind: kind, data: data, now: now, showsTitles: settings[LockWidgetsSettings.showsTitles]
                    )
                    // Wide enough to read, and no wider than a card.
                    .frame(minWidth: 70, maxWidth: kinds.count > 5 ? 180 : 230)
                }
            }
            // Room inside.
            .padding(.horizontal, 18).frame(height: 48)
            // On its background.
            .widgetPlate(settings[LockWidgetsSettings.plate].style, cornerRadius: 24)
        }
    }
}

/// The small line under the clock: the weather, the sun and the time of the next event.
struct LockGlanceLine: View {
    /// What there is to show.
    let data: LockWidgetsData
    /// Which parts are on.
    let settings: SettingsStore
    /// The time.
    let now: Date

    /// Up to three parts; no room is taken while there's none.
    var body: some View {
        // Next to each other.
        HStack(spacing: 16) {
            // The weather.
            if settings[LockWidgetsSettings.glanceWeather], let weather = data.weather {
                // Degrees next to the sky.
                Label {
                    // The degrees.
                    Text(verbatim: weather.temperature)
                } icon: {
                    // The sky.
                    Image(systemName: weather.systemImage).symbolRenderingMode(.multicolor)
                }
            }
            // The sun.
            if settings[LockWidgetsSettings.glanceSun],
                let sun = data.weather.flatMap({ GlanceText.sun($0, now: now) })
            {
                // Up or down, and when.
                Label(sun.text, systemImage: sun.systemImage)
            }
            // The next event, always without its title.
            if settings[LockWidgetsSettings.glanceEvent], let event = data.events.first {
                // Only when.
                Label(GlanceText.time(of: event, now: now), systemImage: "calendar")
            }
        }
        // Like the date above the clock.
        .font(.system(size: 17, weight: .semibold, design: .rounded))
        // Readable on any wallpaper.
        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
    }
}

/// Places its content between the top (0) and the bottom (1) of the room it gets.
struct VerticalPlacement: Layout {
    /// Where, from 0 to 1.
    let position: Double

    /// Takes all the height, and only the width it needs.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // What the content needs.
        let content = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        // All the height there is.
        return CGSize(width: content.width, height: proposal.height ?? content.height)
    }

    /// Puts the content where it belongs.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // There's one.
        guard let view = subviews.first else { return }
        // Its size.
        let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        // The room that's left, shared out.
        let y = bounds.minY + max(0, bounds.height - size.height) * min(max(position, 0), 1)
        // There.
        view.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
    }
}
