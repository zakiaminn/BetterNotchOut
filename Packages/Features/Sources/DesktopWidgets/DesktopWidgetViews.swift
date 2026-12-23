// Foundation provides dates.
import Foundation
// NotchKit provides the glances and their small views.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// What a widget needs from other features, read in one go.
@MainActor
struct DesktopWidgetData {
    /// The song.
    var music: MusicGlance?
    /// The weather, with the sun.
    var weather: WeatherGlance?
    /// What's next.
    var events: [EventGlance] = []
    /// The Mac's battery.
    var battery: BatteryGlance?
    /// Other batteries.
    var devices: [DeviceGlance] = []
    /// Processor and the rest.
    var system: SystemGlance?
    /// The cities.
    var clocks: [ClockGlance] = []
    /// Whether one of the features behind it is on.
    var isOffered = true

    /// Nothing.
    init() {}

    /// Reads only what a kind shows, so a widget is drawn again only when that changes.
    /// - Parameters:
    ///   - kind: The kind.
    ///   - glances: Where the data is.
    init(_ kind: DesktopWidgetKind, from glances: GlanceCenter) {
        // Any of them is enough.
        isOffered = kind.glances.isEmpty || kind.glances.contains { glances.isOffered($0) }
        // One each.
        switch kind {
        // By themselves.
        case .clock, .photo: break
        // The cities.
        case .worldClock: clocks = glances.clocks?.read() ?? []
        // The song.
        case .music: music = glances.music?.read()
        // The weather.
        case .weather, .sun: weather = glances.weather?.read()
        // The events that aren't over.
        case .calendar: events = (glances.events?.read() ?? []).filter { $0.end > Date() }
        // All batteries.
        case .batteries: (battery, devices) = (glances.battery?.read(), glances.devices?.read() ?? [])
        // The meters.
        case .system: system = glances.system?.read()
        }
    }
}

/// The time here.
struct ClockWidgetView: View {
    /// How large it is.
    let size: DesktopWidgetSize

    /// Drawn once a minute.
    var body: some View {
        // On the minute.
        GlanceTicker(every: 60, isRunning: true) { date in
            // Digits, or a face.
            if size == .medium {
                // The time over the date.
                VStack(alignment: .leading, spacing: 2) {
                    // Large.
                    Text(date, format: .dateTime.hour().minute())
                        // As wide as it fits.
                        .font(.system(size: 72, weight: .semibold, design: .rounded)).monospacedDigit()
                        // Shorter with AM and PM.
                        .lineLimit(1).minimumScaleFactor(0.5)
                    // The date.
                    Text(date, format: .dateTime.weekday(.wide).month(.wide).day())
                        // Quieter.
                        .font(.system(size: 17, weight: .medium, design: .rounded)).foregroundStyle(
                            .white.opacity(0.75))
                }
                // To the left.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                // Round.
                ClockFace(date: date, timeZone: .current, showsNumbers: true)
            }
        }
    }
}

/// A clock with two hands. There's no second hand, which would have to move all day.
struct ClockFace: View {
    /// The moment.
    let date: Date
    /// Where.
    let timeZone: TimeZone
    /// Whether there's room for numbers.
    let showsNumbers: Bool

    /// The hour and the minute there.
    private var time: (hour: Double, minute: Double) {
        // In that time zone.
        var calendar = Calendar(identifier: .gregorian)
        // There.
        calendar.timeZone = timeZone
        // Both parts.
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        // The hour hand moves with the minutes.
        let minute = Double(parts.minute ?? 0)
        // Around twice a day.
        return (Double((parts.hour ?? 0) % 12) + minute / 60, minute)
    }

    /// The face.
    var body: some View {
        // In proportion.
        GeometryReader { proxy in
            // The radius.
            let radius = min(proxy.size.width, proxy.size.height) / 2
            // From the middle.
            ZStack {
                // The plate, darker at night.
                Circle().fill(.white.opacity(0.1))
                // The hours.
                ForEach(1..<13, id: \.self) { hour in
                    // A number, or a mark.
                    Group {
                        // Numbers.
                        if showsNumbers {
                            // Upright.
                            Text(verbatim: "\(hour)")
                                // In proportion.
                                .font(.system(size: radius * 0.2, weight: .semibold, design: .rounded))
                                // Against the turn below.
                                .rotationEffect(.degrees(Double(-hour) * 30))
                        } else if hour % 3 == 0 {
                            // Four marks.
                            Capsule().frame(width: radius * 0.05, height: radius * 0.14)
                        }
                    }
                    // Outwards.
                    .offset(y: -radius * 0.8)
                    // Around.
                    .rotationEffect(.degrees(Double(hour) * 30))
                }
                // Quieter than the hands.
                .foregroundStyle(.white.opacity(0.7))
                // The hours.
                hand(length: radius * 0.5, width: radius * 0.075, angle: time.hour * 30)
                // The minutes.
                hand(length: radius * 0.66, width: radius * 0.05, angle: time.minute * 6)
                // The middle.
                Circle().fill(.orange).frame(width: radius * 0.12)
            }
            // In the middle.
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // Read as a time.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ClockText.time(date, in: timeZone)))
    }

    /// One hand.
    /// - Parameters:
    ///   - length: From the middle outwards.
    ///   - width: How thick.
    ///   - angle: Clockwise from the top.
    private func hand(length: CGFloat, width: CGFloat, angle: Double) -> some View {
        // Pointing up, then turned.
        Capsule().frame(width: width, height: length).offset(y: -length / 2).rotationEffect(.degrees(angle))
    }
}

/// Times in other places.
enum ClockText {
    /// The time in a zone, the way the user writes times.
    /// - Parameters:
    ///   - date: The moment.
    ///   - zone: Where.
    static func time(_ date: Date, in zone: TimeZone) -> String {
        // Hours and minutes.
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        // There.
        style.timeZone = zone
        // As text.
        return date.formatted(style)
    }

    /// How far a zone is from here, as in "+6 h" or "tomorrow, +13 h".
    /// - Parameters:
    ///   - zone: Where.
    ///   - here: The user's zone.
    ///   - date: The moment.
    static func difference(of zone: TimeZone, from here: TimeZone, at date: Date) -> String {
        // In hours, some zones are half an hour off.
        let hours = Double(zone.secondsFromGMT(for: date) - here.secondsFromGMT(for: date)) / 3600
        // The same time.
        if hours == 0 { return String(localized: "Same time", bundle: .module) }
        // With a sign.
        let number = hours.formatted(.number.precision(.fractionLength(0...2)).sign(strategy: .always()))
        // In short.
        return String(localized: "\(number) h", bundle: .module)
    }
}

/// The time in other places.
struct WorldClockWidgetView: View {
    /// The cities.
    let clocks: [ClockGlance]
    /// How large it is.
    let size: DesktopWidgetSize

    /// Faces in a row, or a list.
    var body: some View {
        // On the minute.
        GlanceTicker(every: 60, isRunning: true) { date in
            // By size.
            switch size {
            // The first city.
            case .small: if let clock = clocks.first { city(clock, date) }
            // The first four.
            case .medium:
                // Side by side.
                HStack(spacing: 12) { ForEach(clocks.prefix(4)) { city($0, date) } }
            // A list.
            case .tall, .large, .extraLarge:
                // From the top.
                VStack(spacing: 12) {
                    // As many as fit.
                    ForEach(clocks.prefix(size == .tall ? 5 : 6)) { row($0, date) }
                    // At the top.
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// A face with its city.
    private func city(_ clock: ClockGlance, _ date: Date) -> some View {
        // From the top.
        VStack(spacing: 4) {
            // The face.
            ClockFace(date: date, timeZone: clock.timeZone, showsNumbers: false).aspectRatio(1, contentMode: .fit)
            // The city.
            Text(verbatim: clock.name).font(.system(size: 12, weight: .semibold, design: .rounded)).lineLimit(1)
            // The time.
            Text(verbatim: ClockText.time(date, in: clock.timeZone)).font(.system(size: 11, design: .rounded))
                // Quieter.
                .monospacedDigit().foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
        // The same width for each.
        .frame(maxWidth: .infinity)
    }

    /// A city in one line.
    private func row(_ clock: ClockGlance, _ date: Date) -> some View {
        // Next to each other, or on top of each other where it's narrow.
        HStack(alignment: .firstTextBaseline) {
            // The city and how far it is.
            VStack(alignment: .leading, spacing: 1) {
                // The city.
                Text(verbatim: clock.name).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
                // The distance.
                Text(verbatim: ClockText.difference(of: clock.timeZone, from: .current, at: date))
                    // Quieter.
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            // To the right.
            Spacer(minLength: 4)
            // The time.
            Text(verbatim: ClockText.time(date, in: clock.timeZone))
                // Larger where there's room.
                .font(.system(size: size == .tall ? 16 : 24, weight: .medium, design: .rounded)).monospacedDigit()
                // In one line.
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        // One thing for VoiceOver.
        .accessibilityElement(children: .combine)
    }
}

/// The song.
struct MusicWidgetView: View {
    /// The song.
    let music: MusicGlance
    /// How large it is.
    let size: DesktopWidgetSize
    /// Whether the line that's being sung is shown.
    let showsLyrics: Bool

    /// Whether there's a line to show.
    private var hasLyrics: Bool { showsLyrics && !music.lyrics.isEmpty }

    /// By size.
    var body: some View {
        // Each layout.
        switch size {
        // The cover with the buttons under it.
        case .small, .tall:
            // From the top.
            VStack(alignment: .leading, spacing: 6) {
                // The cover and the buttons.
                HStack(alignment: .top) {
                    // The cover.
                    GlanceCover(music.artwork, side: 58)
                    // To the right.
                    Spacer(minLength: 0)
                    // Play and pause.
                    playButton
                }
                // Down.
                Spacer(minLength: 0)
                // The song.
                titles(size: 14)
                // How far it is.
                GlanceMusicProgress(music: music)
            }
        // Side by side.
        case .medium:
            // The cover on the left.
            HStack(spacing: 14) {
                // As high as the widget.
                GlanceCover(music.artwork, side: 124)
                // The rest.
                VStack(alignment: .leading, spacing: 6) {
                    // The song.
                    titles(size: 15)
                    // Down.
                    Spacer(minLength: 0)
                    // The line.
                    if hasLyrics { lyric(size: 13, lines: 2) }
                    // How far it is.
                    GlanceMusicProgress(music: music)
                    // The buttons.
                    GlanceMusicButtons(music: music, size: 15).frame(maxWidth: .infinity)
                }
            }
        // On top of each other.
        case .large:
            // From the top.
            VStack(alignment: .leading, spacing: 10) {
                // Large, but smaller with a line under it.
                GlanceCover(music.largeArtwork() ?? music.artwork, side: hasLyrics ? 150 : 186)
                    // In the middle.
                    .frame(maxWidth: .infinity)
                // The song.
                titles(size: 17)
                // The line.
                if hasLyrics { lyric(size: 14, lines: 1) }
                // Down.
                Spacer(minLength: 0)
                // How far it is.
                GlanceMusicProgress(music: music)
                // The buttons.
                GlanceMusicButtons(music: music, size: 18).frame(maxWidth: .infinity)
            }
        // The cover, and words next to it.
        case .extraLarge:
            // Side by side.
            HStack(spacing: 22) {
                // As high as the widget.
                GlanceCover(music.largeArtwork() ?? music.artwork, side: 296)
                // The rest.
                VStack(alignment: .leading, spacing: 12) {
                    // The song.
                    titles(size: 22)
                    // Down.
                    Spacer(minLength: 0)
                    // The line, large.
                    if hasLyrics { lyric(size: 24, lines: 3) }
                    // Down.
                    Spacer(minLength: 0)
                    // How far it is.
                    GlanceMusicProgress(music: music)
                    // The buttons.
                    GlanceMusicButtons(music: music, size: 22).frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// Play or pause.
    private var playButton: some View {
        // One button.
        Button {
            // Passed on.
            music.control(.playPause)
        } label: {
            // What it would do.
            Image(systemName: music.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .semibold))
                // Large enough to hit.
                .frame(width: 34, height: 34).contentShape(Rectangle())
        }
        // Without a frame.
        .buttonStyle(.plain)
        // For VoiceOver.
        .accessibilityLabel(music.isPlaying ? Text("Pause", bundle: .module) : Text("Play", bundle: .module))
    }

    /// The title and who it's by.
    private func titles(size: CGFloat) -> some View {
        // On top of each other.
        VStack(alignment: .leading, spacing: 1) {
            // The title.
            Text(verbatim: music.title).font(.system(size: size, weight: .semibold, design: .rounded)).lineLimit(1)
            // The artist.
            Text(verbatim: music.subtitle).font(.system(size: size - 3, design: .rounded)).lineLimit(1)
                // Quieter.
                .foregroundStyle(.white.opacity(0.7))
        }
        // One thing for VoiceOver.
        .accessibilityElement(children: .combine)
    }

    /// The line that's being sung.
    private func lyric(size: CGFloat, lines: Int) -> some View {
        // It changes exactly when the next line begins.
        GlanceLyricLine(music: music).font(.system(size: size, weight: .semibold, design: .rounded))
            // In the cover's color.
            .foregroundStyle(music.accent?.color ?? .white).lineLimit(lines, reservesSpace: true)
            // To the left.
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The weather now, and on the next days.
struct WeatherWidgetView: View {
    /// The weather.
    let weather: WeatherGlance
    /// How large it is.
    let size: DesktopWidgetSize

    /// By size.
    var body: some View {
        // From the top.
        VStack(alignment: .leading, spacing: 8) {
            // Now.
            HStack(alignment: .top) {
                // The place and the temperature.
                VStack(alignment: .leading, spacing: 0) {
                    // The place.
                    Text(verbatim: weather.place).font(.system(size: 13, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    // The temperature.
                    Text(verbatim: weather.temperature).font(.system(size: 38, weight: .medium, design: .rounded))
                        // In one line.
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                // To the right.
                Spacer(minLength: 4)
                // Where there's room, the sky is up here.
                if size != .small { sky(alignment: .trailing) }
            }
            // Down.
            Spacer(minLength: 0)
            // The rest.
            switch size {
            // The sky under the temperature.
            case .small, .tall: sky(alignment: .leading)
            // The next days in a row.
            case .medium:
                // Side by side.
                HStack { ForEach(weather.days.prefix(6)) { day($0) } }
            // The next days as a list.
            case .large, .extraLarge:
                // From the top.
                VStack(spacing: 9) { ForEach(weather.days.prefix(6)) { row($0) } }
            }
        }
    }

    /// The symbol, the words, and the highest and lowest temperature.
    private func sky(alignment: HorizontalAlignment) -> some View {
        // On top of each other.
        VStack(alignment: alignment, spacing: 2) {
            // The symbol.
            Image(systemName: weather.systemImage).symbolRenderingMode(.multicolor).font(.system(size: 20))
                // The words say it.
                .accessibilityHidden(true)
            // The words.
            Text(verbatim: weather.condition).font(.system(size: 12, weight: .semibold, design: .rounded)).lineLimit(1)
            // Both ends.
            if let high = weather.high, let low = weather.low {
                // With arrows.
                Text(verbatim: "↑\(high)  ↓\(low)").font(.system(size: 12, design: .rounded))
                    // Quieter.
                    .foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
        }
    }

    /// The name of a day at that place.
    private func name(_ day: WeatherGlance.Day) -> String {
        // In short.
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        // There.
        style.timeZone = weather.timeZone
        // As text.
        return day.date.formatted(style)
    }

    /// One day in a row of days.
    private func day(_ day: WeatherGlance.Day) -> some View {
        // From the top.
        VStack(spacing: 4) {
            // Which.
            Text(verbatim: name(day)).font(.system(size: 11, weight: .medium, design: .rounded))
                // Quieter.
                .foregroundStyle(.white.opacity(0.7))
            // The sky.
            Image(systemName: day.systemImage).symbolRenderingMode(.multicolor).font(.system(size: 14)).frame(
                height: 16)
            // The highest temperature.
            Text(verbatim: day.high).font(.system(size: 12, weight: .semibold, design: .rounded))
        }
        // The same width for each.
        .lineLimit(1).frame(maxWidth: .infinity)
        // One thing for VoiceOver.
        .accessibilityElement(children: .combine)
    }

    /// One day in a list of days.
    private func row(_ day: WeatherGlance.Day) -> some View {
        // Side by side.
        HStack {
            // Which.
            Text(verbatim: name(day)).frame(width: 60, alignment: .leading)
            // The sky.
            Image(systemName: day.systemImage).symbolRenderingMode(.multicolor).frame(width: 30)
            // To the right.
            Spacer(minLength: 0)
            // The lowest.
            Text(verbatim: day.low).foregroundStyle(.white.opacity(0.65)).frame(width: 50, alignment: .trailing)
            // The highest.
            Text(verbatim: day.high).frame(width: 50, alignment: .trailing)
        }
        // The same for all.
        .font(.system(size: 14, weight: .medium, design: .rounded)).lineLimit(1)
        // One thing for VoiceOver.
        .accessibilityElement(children: .combine)
    }
}

/// The sun on its way.
struct SunWidgetView: View {
    /// The weather, which knows about the sun.
    let weather: WeatherGlance
    /// How large it is.
    let size: DesktopWidgetSize

    /// Drawn every minute; the sun moves less than a point in that time.
    var body: some View {
        // On the minute.
        GlanceTicker(every: 60, isRunning: true) { now in
            // Where the sun is.
            let arc = SunArc(rises: weather.sunrises, sets: weather.sunsets, now: now)
            // From the top.
            VStack(alignment: .leading, spacing: 6) {
                // What's next.
                if let next = GlanceText.sun(weather, now: now) {
                    // With its symbol.
                    Label(next.text, systemImage: next.systemImage)
                        // Small.
                        .font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1)
                        // In one line.
                        .minimumScaleFactor(0.8)
                }
                // The way.
                if let arc { SunPath(progress: arc.progress(now), isDay: arc.isDay) }
                // Both ends, where there's room.
                if size == .medium, let arc {
                    // Left and right.
                    HStack {
                        // Where it began.
                        Text(verbatim: ClockText.time(arc.start, in: weather.timeZone))
                        // Apart.
                        Spacer()
                        // How long until the end.
                        Text(verbatim: Self.remaining(until: arc.end, from: now))
                        // Apart.
                        Spacer()
                        // Where it ends.
                        Text(verbatim: ClockText.time(arc.end, in: weather.timeZone))
                    }
                    // Small.
                    .font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.75))
                }
            }
        }
    }

    /// How long it takes, as in "in 3 h 20 min".
    private static func remaining(until end: Date, from now: Date) -> String {
        // Hours and minutes.
        let length = Duration.seconds(max(0, end.timeIntervalSince(now)))
            // In short.
            .formatted(.units(allowed: [.hours, .minutes], width: .narrow))
        // In words.
        return String(localized: "in \(length)", bundle: .module)
    }
}

/// An arc with the sun, or the moon, on it.
private struct SunPath: View {
    /// How far it is, from 0 to 1.
    let progress: Double
    /// Whether it's the sun.
    let isDay: Bool

    /// The arc.
    var body: some View {
        // As wide as there's room.
        GeometryReader { proxy in
            // Room for the sun at the top and the bottom.
            let area = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 12, dy: 12)
            // The line it moves on.
            Path { path in
                // From point to point.
                for step in 0...40 {
                    // Where.
                    let point = Self.point(Double(step) / 40, in: area)
                    // Begin, or go on.
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            // Dotted.
            .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
            // The horizon.
            Path { path in
                // From the left.
                path.move(to: CGPoint(x: 0, y: area.maxY))
                // To the right.
                path.addLine(to: CGPoint(x: proxy.size.width, y: area.maxY))
            }
            // Thin.
            .stroke(.white.opacity(0.25), lineWidth: 1)
            // The sun.
            Image(systemName: isDay ? "sun.max.fill" : "moon.fill").font(.system(size: 18))
                // Yellow, or pale.
                .foregroundStyle(isDay ? Color.yellow : Color(red: 0.8, green: 0.85, blue: 1))
                // On its way.
                .position(Self.point(progress, in: area))
        }
        // The words say it.
        .accessibilityHidden(true)
    }

    /// A point on the arc.
    /// - Parameters:
    ///   - progress: From 0 to 1.
    ///   - area: The arc's rectangle.
    private static func point(_ progress: Double, in area: CGRect) -> CGPoint {
        // Half a wave: steep at the horizon and flat at noon.
        CGPoint(x: area.minX + area.width * progress, y: area.maxY - area.height * sin(progress * .pi))
    }
}

/// The month, and what's next.
struct CalendarWidgetView: View {
    /// What's next.
    let events: [EventGlance]
    /// Whether the calendar feature is on; without it there's only the month.
    let hasEvents: Bool
    /// How large it is.
    let size: DesktopWidgetSize

    /// By size.
    var body: some View {
        // On the minute, since "now" depends on it.
        GlanceTicker(every: 60, isRunning: true) { now in
            // Those that aren't over.
            let events = events.filter { $0.end > now }
            // Each layout.
            switch size {
            // Today and the next event.
            case .small:
                // From the top.
                VStack(alignment: .leading, spacing: 4) {
                    // Today.
                    today(now)
                    // Down.
                    Spacer(minLength: 0)
                    // The next one.
                    list(events.prefix(1), now)
                }
            // The month, and events next to it.
            case .medium, .extraLarge:
                // Side by side.
                HStack(alignment: .top, spacing: 16) {
                    // The month.
                    MonthView(date: now, fontSize: 11).frame(width: 140)
                    // The events.
                    VStack(alignment: .leading, spacing: 7) {
                        // As many as fit.
                        list(events.prefix(3), now)
                        // At the top.
                        Spacer(minLength: 0)
                    }
                    // The rest of the width.
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            // The month over the events.
            case .tall, .large:
                // From the top.
                VStack(alignment: .leading, spacing: 10) {
                    // The month.
                    MonthView(date: now, fontSize: size == .tall ? 10 : 14)
                    // Apart.
                    Divider().overlay(.white.opacity(0.2))
                    // The events.
                    list(events.prefix(3), now)
                    // At the top.
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// The day in large.
    private func today(_ now: Date) -> some View {
        // On top of each other.
        VStack(alignment: .leading, spacing: -4) {
            // The weekday.
            Text(now, format: .dateTime.weekday(.wide)).font(.system(size: 13, weight: .semibold, design: .rounded))
                // In a calendar's color.
                .foregroundStyle(.red)
            // The number.
            Text(now, format: .dateTime.day()).font(.system(size: 46, weight: .medium, design: .rounded))
        }
    }

    /// A few events, or a word that there are none.
    @ViewBuilder private func list(_ events: ArraySlice<EventGlance>, _ now: Date) -> some View {
        // Not without the feature.
        if !hasEvents {
            // Nothing: the month is enough.
            EmptyView()
        } else if events.isEmpty {
            // None.
            Text("No more events", bundle: .module).font(.system(size: 12, design: .rounded))
                // Quieter.
                .foregroundStyle(.white.opacity(0.65))
        } else {
            // Each.
            ForEach(events) { event in
                // A colored line next to it.
                HStack(spacing: 7) {
                    // The calendar's color.
                    Capsule().fill(event.color?.color ?? .red).frame(width: 3, height: 28)
                    // The title over the time.
                    VStack(alignment: .leading, spacing: 0) {
                        // The title.
                        Text(verbatim: event.title).font(.system(size: 13, weight: .semibold, design: .rounded))
                        // The time.
                        Text(verbatim: GlanceText.time(of: event, now: now)).font(.system(size: 11, design: .rounded))
                            // Quieter.
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    // In one line each.
                    .lineLimit(1)
                }
                // One thing for VoiceOver.
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The days of a month.
private struct MonthView: View {
    /// Any moment in the month.
    let date: Date
    /// How large the numbers are.
    let fontSize: CGFloat

    /// The grid.
    var body: some View {
        // Laid out for the user's calendar.
        let month = MonthGrid(date: date, calendar: .current)
        // From the top.
        VStack(spacing: fontSize * 0.35) {
            // The month's name.
            Text(date, format: .dateTime.month(.wide)).font(
                .system(size: fontSize + 2, weight: .semibold, design: .rounded)
            )
            // In a calendar's color, on the left.
            .foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
            // The days of the week.
            HStack(spacing: 0) {
                // Seven letters.
                ForEach(Array(month.weekdays.enumerated()), id: \.offset) { _, name in
                    // The same width for each.
                    Text(verbatim: name).frame(maxWidth: .infinity).foregroundStyle(.white.opacity(0.55))
                }
            }
            // The weeks.
            ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                // Seven days.
                HStack(spacing: 0) {
                    // Each.
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        // A number, or a gap.
                        Text(verbatim: day.map(String.init) ?? " ").monospacedDigit()
                            // The same width for each.
                            .frame(maxWidth: .infinity)
                            // Today stands out.
                            .background {
                                // A red spot.
                                if day == month.today {
                                    Circle().fill(.red).frame(width: fontSize * 1.75, height: fontSize * 1.75)
                                }
                            }
                    }
                }
            }
        }
        // The same for all.
        .font(.system(size: fontSize, weight: .medium, design: .rounded))
        // Thirty numbers are no help to VoiceOver.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month(.wide).day()))
    }
}

/// The batteries of the Mac and its devices.
struct BatteriesWidgetView: View {
    /// The Mac's.
    let battery: BatteryGlance?
    /// The others.
    let devices: [DeviceGlance]
    /// How large it is.
    let size: DesktopWidgetSize

    /// One battery, whoever it belongs to.
    private struct Item: Identifiable {
        /// Its ID.
        let id: String
        /// Whose it is.
        let name: String
        /// How full it is.
        let percent: Int
        /// Its symbol.
        let systemImage: String
        /// Whether it's charging.
        let isCharging: Bool
    }

    /// The Mac first, then the others.
    private var items: [Item] {
        // The Mac's.
        let mac = battery.map {
            // With a bolt while it charges.
            Item(
                id: "mac", name: String(localized: "This Mac", bundle: .module), percent: $0.percent,
                systemImage: $0.isCharging ? "bolt.fill" : "laptopcomputer", isCharging: $0.isCharging)
        }
        // Then the others.
        return [mac].compactMap { $0 }
            + devices.map {
                // Devices don't say whether they charge.
                Item(id: $0.id, name: $0.name, percent: $0.percent, systemImage: $0.systemImage, isCharging: false)
            }
    }

    /// By size.
    var body: some View {
        // Each layout.
        switch size {
        // Two by two.
        case .small, .tall:
            // A grid.
            LazyVGrid(columns: [GridItem(), GridItem()], spacing: 8) {
                // Four.
                ForEach(items.prefix(4)) { ring($0, side: 44) }
            }
        // In a row.
        case .medium:
            // Side by side.
            HStack(spacing: 10) {
                // Four, with names.
                ForEach(items.prefix(4)) { item in
                    // The ring over the name.
                    VStack(spacing: 4) {
                        // The ring.
                        ring(item, side: 56)
                        // Whose.
                        Text(verbatim: item.name).font(.system(size: 11, design: .rounded)).lineLimit(1)
                            // Quieter.
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    // The same width for each.
                    .frame(maxWidth: .infinity)
                }
            }
        // A list.
        case .large, .extraLarge:
            // From the top.
            VStack(spacing: 13) {
                // Six.
                ForEach(items.prefix(6)) { item in
                    // Side by side.
                    HStack(spacing: 10) {
                        // The ring.
                        GlanceBatteryRing(
                            percent: item.percent, systemImage: item.systemImage, isCharging: item.isCharging, side: 36)
                        // Whose.
                        Text(verbatim: item.name).lineLimit(1)
                        // To the right.
                        Spacer(minLength: 4)
                        // How full.
                        Text(verbatim: percent(item)).monospacedDigit()
                    }
                    // The same for all.
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    // One thing for VoiceOver.
                    .accessibilityElement(children: .combine)
                }
                // At the top.
                Spacer(minLength: 0)
            }
        }
    }

    /// A ring with its number.
    private func ring(_ item: Item, side: CGFloat) -> some View {
        // On top of each other.
        VStack(spacing: 2) {
            // The ring.
            GlanceBatteryRing(
                percent: item.percent, systemImage: item.systemImage, isCharging: item.isCharging, side: side)
            // How full.
            Text(verbatim: percent(item)).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        // For VoiceOver.
        .accessibilityElement(children: .combine).accessibilityLabel(Text(verbatim: "\(item.name), \(percent(item))"))
    }

    /// A number with a percent sign.
    private func percent(_ item: Item) -> String {
        // The way the user writes it.
        (Double(item.percent) / 100).formatted(.percent.precision(.fractionLength(0)))
    }
}

/// Processor, memory and the rest.
struct SystemWidgetView: View {
    /// The meters.
    let system: SystemGlance
    /// How large it is.
    let size: DesktopWidgetSize

    /// By size.
    var body: some View {
        // Each layout.
        switch size {
        // Two by two.
        case .small:
            // A grid.
            LazyVGrid(columns: [GridItem(), GridItem()], spacing: 8) {
                // Four.
                ForEach(system.meters.prefix(4)) { ring($0, side: 44) }
            }
        // In a row.
        case .medium:
            // Side by side.
            HStack(spacing: 10) {
                // Four, with names.
                ForEach(system.meters.prefix(4)) { meter in
                    // The ring over the name.
                    VStack(spacing: 4) {
                        // The ring.
                        ring(meter, side: 56)
                        // What.
                        Text(verbatim: meter.name).font(.system(size: 11, design: .rounded)).lineLimit(1)
                            // Quieter.
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    // The same width for each.
                    .frame(maxWidth: .infinity)
                }
            }
        // Bars.
        case .tall, .large, .extraLarge:
            // From the top.
            VStack(spacing: 14) {
                // As many as fit.
                ForEach(system.meters.prefix(6)) { meter in
                    // The words over the bar.
                    VStack(spacing: 5) {
                        // Side by side.
                        HStack {
                            // What.
                            Label(meter.name, systemImage: meter.systemImage).lineLimit(1)
                            // To the right.
                            Spacer(minLength: 4)
                            // How much.
                            Text(verbatim: meter.text).monospacedDigit().foregroundStyle(.white.opacity(0.8)).lineLimit(
                                1)
                        }
                        // The same for all.
                        .font(.system(size: size == .tall ? 11 : 13, weight: .medium, design: .rounded))
                        // How full.
                        GlanceBar(level: meter.level, tint: Self.tint(meter.level), height: 5)
                    }
                    // One thing for VoiceOver.
                    .accessibilityElement(children: .combine)
                }
                // At the top.
                Spacer(minLength: 0)
            }
        }
    }

    /// Calm, busy or nearly full.
    private static func tint(_ level: Double) -> Color {
        // Three steps.
        level >= 0.9 ? .red : level >= 0.7 ? .orange : .green
    }

    /// A ring with its number.
    private func ring(_ meter: SystemGlance.Meter, side: CGFloat) -> some View {
        // On top of each other.
        VStack(spacing: 2) {
            // The ring.
            Circle().stroke(.white.opacity(0.18), lineWidth: side * 0.1)
                // How full.
                .overlay {
                    // From the top.
                    Circle().trim(from: 0, to: min(max(meter.level, 0), 1))
                        // Colored.
                        .stroke(Self.tint(meter.level), style: StrokeStyle(lineWidth: side * 0.1, lineCap: .round))
                        // Clockwise.
                        .rotationEffect(.degrees(-90))
                }
                // What.
                .overlay { Image(systemName: meter.systemImage).font(.system(size: side * 0.3, weight: .semibold)) }
                // Inside.
                .padding(side * 0.05).frame(width: side, height: side)
            // How much.
            Text(verbatim: meter.text).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                // In one line.
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        // For VoiceOver.
        .accessibilityElement(children: .combine).accessibilityLabel(Text(verbatim: "\(meter.name), \(meter.text)"))
    }
}
