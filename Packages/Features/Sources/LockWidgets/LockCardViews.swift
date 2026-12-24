// NotchKit provides the data and the small views.
import NotchKit
// NotchUI provides the backgrounds.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// One card's content in one line: a symbol, what it is, and the number that matters. Compact cards and
/// the strip show this.
struct LockLineView: View {
    /// Which card.
    let kind: GlanceKind
    /// What there is to show.
    let data: LockWidgetsData
    /// The time.
    let now: Date
    /// Whether events and reminders say what they're about.
    let showsTitles: Bool

    /// The line.
    var body: some View {
        // Symbol, name, number.
        HStack(spacing: 8) {
            // Each kind has its own.
            switch kind {
            // The cover, the title and the pause button.
            case .music:
                // A track.
                if let music = data.music {
                    // Its cover.
                    GlanceCover(music.artwork, side: 24)
                    // Its title.
                    title(music.title)
                    // Pause or go on.
                    Button {
                        // Do it.
                        music.control(.playPause)
                    } label: {
                        // Easy to hit.
                        Image(systemName: music.isPlaying ? "pause.fill" : "play.fill").frame(width: 26, height: 26)
                            // All of it.
                            .contentShape(Rectangle())
                    }
                    // Without a frame.
                    .buttonStyle(.plain)
                    // For VoiceOver.
                    .accessibilityLabel(
                        music.isPlaying ? Text("Pause", bundle: .module) : Text("Play", bundle: .module))
                }
            // The first timer.
            case .timers:
                // Any.
                if let timer = data.timers.first {
                    // Its symbol.
                    symbol(timer.systemImage, .orange)
                    // Which one.
                    title(timer.title)
                    // The time left.
                    GlanceTimerTime(timer: timer).fontWeight(.semibold)
                }
            // The next event.
            case .events:
                // Any.
                if let event = data.events.first {
                    // Its calendar's color.
                    symbol("calendar", event.color?.color ?? .red)
                    // What, or only that there is one.
                    title(showsTitles ? event.title : kind.title)
                    // When.
                    Text(verbatim: GlanceText.time(of: event, now: now)).fontWeight(.semibold).lineLimit(1)
                }
            // How many are due.
            case .reminders:
                // A list.
                symbol("checklist", .blue)
                // The first one, or only the name.
                title(showsTitles ? data.reminders.first?.title ?? kind.title : kind.title)
                // How many.
                Text(verbatim: data.reminders.count.formatted()).fontWeight(.semibold).monospacedDigit()
            // Which Focus.
            case .focus:
                // On.
                if let focus = data.focus {
                    // Its symbol.
                    symbol(focus.systemImage, .indigo)
                    // Its name.
                    title(focus.name)
                }
            // The temperature.
            case .weather:
                // A report.
                if let weather = data.weather {
                    // The sky.
                    Image(systemName: weather.systemImage).symbolRenderingMode(.multicolor)
                    // In words.
                    title(weather.condition)
                    // In degrees.
                    Text(verbatim: weather.temperature).fontWeight(.semibold)
                }
            // The level.
            case .battery:
                // A battery.
                if let battery = data.battery {
                    // Charging or not.
                    symbol(
                        battery.isCharging ? "bolt.fill" : "battery.100percent",
                        GlanceBatteryRing.tint(percent: battery.percent, isCharging: battery.isCharging))
                    // What it is.
                    title(kind.title)
                    // How full.
                    Text(verbatim: LockCardText.percent(battery.percent)).fontWeight(.semibold).monospacedDigit()
                }
            // The device with the least left.
            case .devices:
                // The emptiest one matters most.
                if let device = data.devices.min(by: { $0.percent < $1.percent }) {
                    // What it is.
                    symbol(device.systemImage, GlanceBatteryRing.tint(percent: device.percent, isCharging: false))
                    // Its name.
                    title(device.name)
                    // How full.
                    Text(verbatim: LockCardText.percent(device.percent)).fontWeight(.semibold).monospacedDigit()
                }
            // Not on the lock screen.
            case .system, .clocks: EmptyView()
            }
        }
        // Readable from a step away.
        .font(.system(size: 14, weight: .medium, design: .rounded))
        // One thing for VoiceOver.
        .accessibilityElement(children: .combine)
    }

    /// A symbol in a color.
    /// - Parameters:
    ///   - name: The symbol.
    ///   - color: Its color.
    private func symbol(_ name: String, _ color: Color) -> some View {
        // Always as wide, so lines are aligned.
        Image(systemName: name).foregroundStyle(color).frame(width: 20)
    }

    /// The words in the middle, which give way when it gets tight.
    /// - Parameter text: The words.
    private func title(_ text: String) -> some View {
        // From the left, one line.
        Text(verbatim: text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One card with everything it knows.
struct LockCardView: View {
    /// Which card.
    let kind: GlanceKind
    /// What there is to show.
    let data: LockWidgetsData
    /// The time.
    let now: Date
    /// Whether events and reminders say what they're about.
    let showsTitles: Bool

    /// Its content.
    var body: some View {
        // Each kind has its own.
        Group {
            // One each.
            switch kind {
            // The player.
            case .music: if let music = data.music { player(music) }
            // The timer and its bar.
            case .timers: if let timer = data.timers.first { countdown(timer) }
            // Two events.
            case .events: events
            // Two reminders.
            case .reminders: reminders
            // The Focus.
            case .focus:
                // On.
                if let focus = data.focus {
                    // Its name, and that it's on.
                    fact(focus.name, Text("On", bundle: .module)) {
                        // Its symbol in a circle.
                        Image(systemName: focus.systemImage).font(.system(size: 20, weight: .semibold))
                            // Night colors.
                            .frame(width: 44, height: 44).background(.indigo, in: Circle())
                    }
                }
            // The weather.
            case .weather: if let weather = data.weather { sky(weather) }
            // The battery.
            case .battery:
                // A battery.
                if let battery = data.battery {
                    // The level, and how long.
                    fact(
                        LockCardText.percent(battery.percent),
                        Text(verbatim: battery.detail.isEmpty ? kind.title : battery.detail)
                    ) {
                        // The ring.
                        GlanceBatteryRing(
                            percent: battery.percent, systemImage: battery.isCharging ? "bolt.fill" : "laptopcomputer",
                            isCharging: battery.isCharging, side: 48)
                    }
                }
            // The devices.
            case .devices: devices
            // Not on the lock screen.
            case .system, .clocks: EmptyView()
            }
        }
        // Readable from a step away.
        .font(.system(size: 14, weight: .medium, design: .rounded))
    }

    /// The player: cover, title, position and buttons.
    /// - Parameter music: What's playing.
    private func player(_ music: MusicGlance) -> some View {
        // The cover next to the rest.
        HStack(spacing: 12) {
            // The cover.
            GlanceCover(music.artwork, side: 64)
            // The rest.
            VStack(alignment: .leading, spacing: 3) {
                // The title.
                Text(verbatim: music.title).fontWeight(.semibold).lineLimit(1)
                // Who.
                Text(verbatim: music.subtitle).font(.system(size: 12, design: .rounded)).lineLimit(1)
                    // Quieter.
                    .foregroundStyle(.white.opacity(0.7))
                // Where it is, and the buttons.
                HStack(spacing: 10) {
                    // The bar.
                    GlanceMusicProgress(music: music)
                    // The buttons.
                    GlanceMusicButtons(music: music, size: 14)
                }
            }
        }
    }

    /// A timer with its time and its bar.
    /// - Parameter timer: The timer.
    private func countdown(_ timer: TimerGlance) -> some View {
        // Name, time, bar.
        VStack(alignment: .leading, spacing: 4) {
            // The name, and how many more there are.
            HStack {
                // Which one.
                Label(timer.title, systemImage: timer.systemImage).foregroundStyle(.orange)
                // To the right.
                Spacer(minLength: 4)
                // It stands still.
                if timer.isPaused { Text("Paused", bundle: .module).foregroundStyle(.white.opacity(0.7)) }
                // Others.
                if data.timers.count > 1 {
                    // How many.
                    Text(verbatim: "+\(data.timers.count - 1)").foregroundStyle(.white.opacity(0.7))
                }
            }
            // Small.
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            // Large.
            GlanceTimerTime(timer: timer).font(.system(size: 28, weight: .semibold, design: .rounded))
            // How far a countdown is.
            GlanceTicker(every: 1, isRunning: !timer.isPaused) { date in
                // Only countdowns have an end.
                if let progress = timer.progress(date) { GlanceBar(level: progress, tint: .orange) }
            }
        }
    }

    /// Up to two events.
    private var events: some View {
        // Each with its color and time.
        VStack(alignment: .leading, spacing: 8) {
            // Two fit.
            ForEach(data.events.prefix(2)) { event in
                // Color, words, time.
                row(event.color?.color ?? .red, showsTitles ? event.title : GlanceKind.events.title) {
                    // When.
                    Text(verbatim: GlanceText.time(of: event, now: now))
                }
            }
        }
    }

    /// Up to two reminders, or how many there are.
    @ViewBuilder private var reminders: some View {
        // What they're about.
        if showsTitles {
            // Each with its date.
            VStack(alignment: .leading, spacing: 8) {
                // Two fit.
                ForEach(data.reminders.prefix(2)) { reminder in
                    // Words and date.
                    row(.blue, reminder.title) { Text(verbatim: GlanceText.due(reminder, now: now) ?? "") }
                }
            }
        } else {
            // Only the number.
            fact(data.reminders.count.formatted(), Text(verbatim: GlanceKind.reminders.title)) {
                // A list in a circle.
                Image(systemName: "checklist").font(.system(size: 20, weight: .semibold))
                    // Blue.
                    .frame(width: 44, height: 44).background(.blue, in: Circle())
            }
        }
    }

    /// The weather: the sky, the degrees, and the day's range.
    /// - Parameter weather: The weather.
    private func sky(_ weather: WeatherGlance) -> some View {
        // The symbol next to the rest.
        HStack(spacing: 12) {
            // The sky, large.
            Image(systemName: weather.systemImage).symbolRenderingMode(.multicolor).font(.system(size: 32))
                // As wide as other symbols.
                .frame(width: 48)
            // The degrees and the words.
            VStack(alignment: .leading, spacing: 2) {
                // Now.
                Text(verbatim: weather.temperature).font(.system(size: 24, weight: .semibold, design: .rounded))
                // In words.
                Text(verbatim: weather.condition).lineLimit(1).foregroundStyle(.white.opacity(0.8))
            }
            // To the right.
            Spacer(minLength: 4)
            // The day.
            if let high = weather.high, let low = weather.low {
                // Up and down.
                VStack(alignment: .trailing, spacing: 2) {
                    // The highest.
                    Text(verbatim: "↑ \(high)")
                    // The lowest.
                    Text(verbatim: "↓ \(low)").foregroundStyle(.white.opacity(0.7))
                }
                // Small.
                .font(.system(size: 12, weight: .medium, design: .rounded))
            }
        }
    }

    /// Up to four devices, each a ring with its number.
    private var devices: some View {
        // Next to each other.
        HStack(spacing: 14) {
            // Four fit.
            ForEach(data.devices.prefix(4)) { device in
                // The ring above the number.
                VStack(spacing: 4) {
                    // How full.
                    GlanceBatteryRing(percent: device.percent, systemImage: device.systemImage, side: 40)
                    // In numbers.
                    Text(verbatim: LockCardText.percent(device.percent)).font(.system(size: 11, weight: .semibold))
                        // Digits don't jump.
                        .monospacedDigit()
                }
                // Its name, for VoiceOver.
                .accessibilityElement(children: .combine).accessibilityLabel(Text(verbatim: device.name))
            }
        }
        // In the middle.
        .frame(maxWidth: .infinity)
    }

    /// A symbol, a large fact and a small explanation.
    /// - Parameters:
    ///   - text: The fact.
    ///   - detail: The explanation.
    ///   - symbol: The symbol.
    private func fact(_ text: String, _ detail: Text, @ViewBuilder symbol: () -> some View) -> some View {
        // The symbol next to the words.
        HStack(spacing: 12) {
            // The symbol.
            symbol()
            // The words.
            VStack(alignment: .leading, spacing: 2) {
                // Large.
                Text(verbatim: text).font(.system(size: 20, weight: .semibold, design: .rounded)).lineLimit(1)
                // Small.
                detail.font(.system(size: 12, design: .rounded)).lineLimit(1).foregroundStyle(.white.opacity(0.7))
            }
            // To the left.
            Spacer(minLength: 0)
        }
    }

    /// A colored bar, words and something at the end.
    /// - Parameters:
    ///   - color: The bar's color.
    ///   - text: The words.
    ///   - trailing: What's at the end.
    private func row(_ color: Color, _ text: String, @ViewBuilder trailing: () -> some View) -> some View {
        // In one line.
        HStack(spacing: 8) {
            // The bar.
            Capsule().fill(color).frame(width: 4, height: 22)
            // The words.
            Text(verbatim: text).lineLimit(1)
            // To the right.
            Spacer(minLength: 6)
            // The time.
            trailing().foregroundStyle(.white.opacity(0.8)).lineLimit(1).layoutPriority(1)
        }
    }
}

/// How the cards write numbers.
enum LockCardText {
    /// "82%", the way the user's region writes it.
    /// - Parameter percent: The number.
    static func percent(_ percent: Int) -> String {
        // From a share.
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
    }
}
