// AppKit provides NSImage.
import AppKit
// NotchUI provides the meter colors.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

extension EnvironmentValues {
    /// Whether widgets may tick. False while a widget can't be seen: then nothing in it runs.
    @Entry public var glancesAreLive = true
}

/// Shows something that depends on the time: again at every tick while it runs and can be seen, and once
/// otherwise.
public struct GlanceTicker<Content: View>: View {
    /// The time between two ticks, in seconds; sixty ticks on the minute.
    let interval: TimeInterval
    /// Whether the thing itself moves.
    let isRunning: Bool
    /// Draws one moment.
    let content: (Date) -> Content
    /// Whether anybody can see it.
    @Environment(\.glancesAreLive) private var isLive

    /// Creates a ticking view.
    /// - Parameters:
    ///   - interval: The time between two ticks, in seconds; sixty ticks on the minute.
    ///   - isRunning: Whether the thing itself moves.
    ///   - content: Draws one moment.
    public init(every interval: TimeInterval, isRunning: Bool, @ViewBuilder content: @escaping (Date) -> Content) {
        // How often.
        self.interval = interval
        // Whether at all.
        self.isRunning = isRunning
        // What.
        self.content = content
    }

    /// One of three.
    public var body: some View {
        // Nothing moves, or nobody looks.
        if !isRunning || !isLive {
            // Once.
            content(Date())
        } else if interval == 60 {
            // When the clock on the wall changes.
            TimelineView(.everyMinute) { content($0.date) }
        } else {
            // From now on.
            TimelineView(.periodic(from: .now, by: interval)) { content($0.date) }
        }
    }
}

/// The cover of what's playing, or a note when there's none.
public struct GlanceCover: View {
    /// The cover.
    let artwork: NSImage?
    /// Its side, in points.
    let side: CGFloat

    /// Creates the picture.
    /// - Parameters:
    ///   - artwork: The cover.
    ///   - side: Its side, in points.
    public init(_ artwork: NSImage?, side: CGFloat) {
        // The cover.
        self.artwork = artwork
        // Its size.
        self.side = side
    }

    /// A square with round corners.
    public var body: some View {
        // The picture or a stand-in.
        Group {
            // There is one.
            if let artwork {
                // Filling the square.
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else {
                // A note on gray.
                Image(systemName: "music.note").font(.system(size: side * 0.4, weight: .semibold))
                    // Quiet.
                    .foregroundStyle(.white.opacity(0.6))
                    // The whole square.
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.12))
            }
        }
        // Square.
        .frame(width: side, height: side)
        // Rounded in proportion.
        .clipShape(RoundedRectangle(cornerRadius: max(4, side * 0.14), style: .continuous))
        // The title says it all.
        .accessibilityHidden(true)
    }
}

/// Back, play or pause, and forward.
public struct GlanceMusicButtons: View {
    /// What's playing.
    let music: MusicGlance
    /// How large the middle symbol is, in points.
    let size: CGFloat

    /// Creates the buttons.
    /// - Parameters:
    ///   - music: What's playing.
    ///   - size: How large the middle symbol is, in points.
    public init(music: MusicGlance, size: CGFloat) {
        // What they control.
        self.music = music
        // How large.
        self.size = size
    }

    /// Three in a row.
    public var body: some View {
        // Apart enough to hit.
        HStack(spacing: size * 0.7) {
            // Back.
            button("backward.fill", scale: 0.8, label: Text("Previous track", bundle: .texts), .previous)
            // Pause or go on.
            button(
                music.isPlaying ? "pause.fill" : "play.fill", scale: 1,
                label: music.isPlaying ? Text("Pause", bundle: .texts) : Text("Play", bundle: .texts), .playPause)
            // Forward.
            button("forward.fill", scale: 0.8, label: Text("Next track", bundle: .texts), .next)
        }
        // Back is on the left everywhere.
        .keepsLeftOnLeft()
    }

    /// One button.
    /// - Parameters:
    ///   - symbol: What it looks like.
    ///   - scale: How large it is next to the middle one.
    ///   - label: What it's called.
    ///   - control: What it does.
    private func button(_ symbol: String, scale: CGFloat, label: Text, _ control: GlanceMusicControl) -> some View {
        // Asks the player.
        Button {
            // Do it.
            music.control(control)
        } label: {
            // The symbol, in an area that's easy to hit.
            Image(systemName: symbol).font(.system(size: size * scale, weight: .semibold))
                // The symbol changes in place.
                .contentTransition(.symbolEffect(.replace))
                // A finger's worth around it.
                .frame(width: size * 1.6, height: size * 1.6).contentShape(Rectangle())
        }
        // Without a frame.
        .buttonStyle(.plain)
        // For VoiceOver.
        .accessibilityLabel(label)
    }
}

/// How far the track is.
public struct GlanceMusicProgress: View {
    /// What's playing.
    let music: MusicGlance

    /// Creates the bar.
    /// - Parameter music: What's playing.
    public init(music: MusicGlance) {
        // What it follows.
        self.music = music
    }

    /// A thin bar; nothing when the length isn't known.
    public var body: some View {
        // A known length.
        if let duration = music.duration, duration > 0 {
            // A step each second is as fine as the bar can show.
            GlanceTicker(every: 1, isRunning: music.isPlaying) { date in
                // How far.
                GlanceBar(level: (music.position(date) ?? 0) / duration, tint: music.accent?.color ?? .white)
            }
        }
    }
}

/// A thin bar that's filled up to a level.
public struct GlanceBar: View {
    /// How full, from 0 to 1.
    let level: Double
    /// The color of the filled part.
    let tint: Color
    /// How thick it is, in points.
    let height: CGFloat

    /// Creates the bar.
    /// - Parameters:
    ///   - level: How full, from 0 to 1.
    ///   - tint: The color of the filled part.
    ///   - height: How thick it is, in points.
    public init(level: Double, tint: Color = .white, height: CGFloat = 4) {
        // Never past either end; a broken number is empty.
        self.level = level.isFinite ? min(max(level, 0), 1) : 0
        // Its color.
        self.tint = tint
        // Its thickness.
        self.height = height
    }

    /// The groove and what's in it.
    public var body: some View {
        // The groove.
        Capsule().fill(.white.opacity(0.18))
            // The filled part.
            .overlay(alignment: .leading) {
                // As wide as the level says.
                GeometryReader { proxy in
                    // At least a dot.
                    Capsule().fill(tint).frame(width: max(height, proxy.size.width * level))
                }
            }
            // Thin.
            .frame(height: height)
            // The number is written next to it.
            .accessibilityHidden(true)
    }
}

/// The line that's being sung, or what to show instead.
public struct GlanceLyricLine: View {
    /// What's playing.
    let music: MusicGlance
    /// Whether anybody can see it.
    @Environment(\.glancesAreLive) private var isLive

    /// Creates the line.
    /// - Parameter music: What's playing.
    public init(music: MusicGlance) {
        // What it follows.
        self.music = music
    }

    /// Changes when the next line starts, and not in between.
    public var body: some View {
        // The changes to come.
        let dates = music.isPlaying && isLive ? music.lyricDates(Date()) : []
        // One update per line.
        TimelineView(.explicit([.now] + dates)) { context in
            // The line at this moment.
            let index = music.lyricIndex(music.isPlaying ? context.date : Date())
            // Its words.
            let text = index.flatMap { music.lyrics.indices.contains($0) ? music.lyrics[$0].text : nil } ?? ""
            // A note while nobody sings.
            Text(verbatim: text.isEmpty ? "♪" : text)
        }
    }
}

/// The time left on a timer, or the time a stopwatch has run.
public struct GlanceTimerTime: View {
    /// The timer.
    let timer: TimerGlance

    /// Creates the time.
    /// - Parameter timer: The timer.
    public init(timer: TimerGlance) {
        // Which one.
        self.timer = timer
    }

    /// Ticks while the timer runs.
    public var body: some View {
        // Once a second.
        GlanceTicker(every: 1, isRunning: !timer.isPaused) { date in
            // As a clock would write it.
            Text(verbatim: GlanceText.clock(timer.seconds(date), countsUp: timer.countsUp))
        }
        // Digits don't jump.
        .monospacedDigit()
    }
}

/// A battery as a ring around a symbol.
public struct GlanceBatteryRing: View {
    /// The level in percent.
    let percent: Int
    /// The symbol in the middle.
    let systemImage: String
    /// Whether it's being charged.
    let isCharging: Bool
    /// Its width, in points.
    let side: CGFloat

    /// Creates the ring.
    /// - Parameters:
    ///   - percent: The level in percent.
    ///   - systemImage: The symbol in the middle.
    ///   - isCharging: Whether it's being charged.
    ///   - side: Its width, in points.
    public init(percent: Int, systemImage: String, isCharging: Bool = false, side: CGFloat = 40) {
        // How full.
        self.percent = percent
        // What.
        self.systemImage = systemImage
        // Whether it gets fuller.
        self.isCharging = isCharging
        // How large.
        self.side = side
    }

    /// The color for a level: red when it's low, green while charging.
    /// - Parameters:
    ///   - percent: The level in percent.
    ///   - isCharging: Whether it's being charged.
    public static func tint(percent: Int, isCharging: Bool) -> Color {
        // Charging wins.
        isCharging ? .green : percent <= 20 ? .red : .white
    }

    /// The ring and the symbol.
    public var body: some View {
        // The groove.
        Circle().stroke(.white.opacity(0.18), lineWidth: side * 0.1)
            // The filled part, from the top.
            .overlay {
                // As far as the level says.
                Circle().trim(from: 0, to: Double(min(max(percent, 0), 100)) / 100)
                    // Round ends.
                    .stroke(
                        Self.tint(percent: percent, isCharging: isCharging),
                        style: StrokeStyle(lineWidth: side * 0.1, lineCap: .round)
                    )
                    // It starts at the top.
                    .rotationEffect(.degrees(-90))
            }
            // What it is.
            .overlay { Image(systemName: systemImage).font(.system(size: side * 0.36, weight: .semibold)) }
            // Its size; the line stays inside.
            .padding(side * 0.05).frame(width: side, height: side)
            // The number is written next to it.
            .accessibilityHidden(true)
    }
}

/// How widgets write times.
public enum GlanceText {
    /// A timer's time as a clock would write it.
    /// - Parameters:
    ///   - seconds: The seconds left, or passed.
    ///   - countsUp: Whether they are passed: then part of a second doesn't count yet.
    public static func clock(_ seconds: TimeInterval, countsUp: Bool) -> String {
        // A broken number is zero.
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        // A countdown shows a second until it's over.
        let whole = Int(countsUp ? seconds.rounded(.down) : seconds.rounded(.up))
        // Hours only when there are any.
        return whole >= 3600
            ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// When an event is: "9:30", "Now" or "Tomorrow, 9:30".
    /// - Parameters:
    ///   - event: The event.
    ///   - now: The time.
    ///   - calendar: The calendar that knows days.
    public static func time(of event: EventGlance, now: Date, calendar: Calendar = .current) -> String {
        // It's on.
        if event.start <= now && now < event.end { return String(localized: "Now", bundle: .texts) }
        // Its time.
        let time = event.start.formatted(date: .omitted, time: .shortened)
        // Today.
        if calendar.isDate(event.start, inSameDayAs: now) { return time }
        // Another day.
        let day = event.start.formatted(.dateTime.weekday(.abbreviated))
        // Both.
        return "\(day) \(time)"
    }

    /// When a reminder is due: a time, "Today", or a day; nil when it has no date.
    /// - Parameters:
    ///   - reminder: The reminder.
    ///   - now: The time.
    ///   - calendar: The calendar that knows days.
    public static func due(_ reminder: ReminderGlance, now: Date, calendar: Calendar = .current) -> String? {
        // No date.
        guard let due = reminder.due else { return nil }
        // Too late.
        if reminder.hasTime ? due < now : due < calendar.startOfDay(for: now) {
            // Said plainly.
            return String(localized: "Overdue", bundle: .texts)
        }
        // Today: the time, or the word.
        if calendar.isDate(due, inSameDayAs: now) {
            // The time if there is one.
            return reminder.hasTime
                ? due.formatted(date: .omitted, time: .shortened) : String(localized: "Today", bundle: .texts)
        }
        // Another day.
        return due.formatted(.dateTime.weekday(.abbreviated))
    }

    /// The next sunrise or sunset: "Sunset 16:32".
    /// - Parameters:
    ///   - weather: The weather, which knows the sun.
    ///   - now: The time.
    public static func sun(_ weather: WeatherGlance, now: Date) -> (text: String, systemImage: String)? {
        // The next of the two.
        guard let next = weather.nextSun(after: now) else { return nil }
        // At the clock of the place.
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        // Its time zone.
        style.timeZone = weather.timeZone
        // Written out.
        let time = next.date.formatted(style)
        // Up or down.
        return next.isRise
            ? (String(localized: "Sunrise \(time)", bundle: .texts), "sunrise.fill")
            : (String(localized: "Sunset \(time)", bundle: .texts), "sunset.fill")
    }
}
