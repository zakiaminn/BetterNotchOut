// NotchKit provides the Feature protocol, context and focus session.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the tab's view.
import SwiftUI

/// Focus Sounds' settings (TIME-05). Keys start with `focusSounds.`.
enum FocusSoundsSettings {
    /// The sound picked last.
    static let sound = SettingKey<FocusSound>("focusSounds.sound", default: .rain)
    /// The volume, 0 to 1.
    static let volume = SettingKey<Double>("focusSounds.volume", default: 0.5)
    /// Play the sound by itself during Pomodoro focus sessions.
    static let playDuringFocus = SettingKey<Bool>("focusSounds.playDuringFocus", default: false)
}

/// Rain, brown noise, wind and waves, synthesized live (TIME-05). A tab to pick and play them,
/// and an option to play during Pomodoro focus sessions.
@MainActor
final class FocusSoundsFeature: Feature {
    /// Stable key; also names its settings (`focusSounds.*`) and its tab.
    static let id: FeatureID = "focusSounds"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Focus Sounds", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Rain, brown noise, wind and waves to help you concentrate.", bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Plays the sounds.
    let player = FocusSoundPlayer()
    /// The focus signal to follow.
    private let focusSession: FocusSession
    /// Whether the current sound was started by a focus session (so its end stops it).
    private var startedByFocus = false

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The shared focus signal.
        self.init(context: context, focusSession: .shared)
    }

    /// Creates the feature with a focus signal (tests pass their own).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - focusSession: The focus signal to follow.
    init(context: FeatureContext, focusSession: FocusSession) {
        // Keep the context.
        self.context = context
        // Keep the signal.
        self.focusSession = focusSession
    }

    /// Adds the tab and follows the focus signal.
    func start() async throws {
        // The settings store.
        let settings = context.settings
        // The saved volume.
        player.volume = settings[FocusSoundsSettings.volume]
        // The tab.
        context.addTab(
            IslandTab(
                id: "focusSounds", title: String(localized: "Sounds", bundle: .texts), systemImage: "headphones",
                preferredHeight: 120
            ) { [player, settings, weak self] in
                // Tiles and volume.
                FocusSoundsView(player: player, settings: settings) { sound in
                    // Play or stop the tapped sound and remember it.
                    self?.tapped(sound)
                }
            })
        // An optional Home card: the four tiles, off until the user adds it in Home's settings.
        context.addHomeCard(
            HomeCard(
                id: "focusSounds.card", title: String(localized: "Focus Sounds", bundle: .texts),
                systemImage: "headphones", order: 60, showsByDefault: false, defaultSpan: .wide,
                maximumSpan: HomeCardSpan(columns: 4, rows: 1)
            ) { [player, weak self] _ in
                // The tiles in a row.
                HStack(spacing: 6) {
                    // One per sound.
                    ForEach(FocusSound.allCases, id: \.self) { sound in
                        // A tile.
                        SoundTile(sound: sound, isPlaying: player.playing == sound) { self?.tapped(sound) }
                    }
                }
                // Room inside the card.
                .padding(8)
            })
        // Volume changes apply live.
        context.onSettingChange(FocusSoundsSettings.volume) { [weak self] volume in self?.player.volume = volume }
        // Follow focus sessions.
        context.resources.own(
            focusSession.onChange { [weak self] focusing in
                // Start or stop with focus.
                self?.focusChanged(focusing)
            })
        // A session may already be running.
        focusChanged(focusSession.isFocusing)
        // Note the start.
        context.logger.info("focus sounds feature started")
    }

    /// Silences the sound and releases everything.
    func stop() async {
        // Release the audio engine at once.
        player.tearDown()
        // Nothing started by focus any more.
        startedByFocus = false
        // Tab and subscriptions.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("focus sounds feature stopped")
    }

    /// Plays a tapped sound, or stops it when it's the one playing.
    /// - Parameter sound: The tapped sound.
    func tapped(_ sound: FocusSound) {
        // The user took over from focus.
        startedByFocus = false
        // Tapping the playing sound stops it.
        if player.playing == sound {
            // Fade out.
            player.stop()
        } else {
            // Remember the choice.
            context.settings[FocusSoundsSettings.sound] = sound
            // Play it.
            player.play(sound)
        }
    }

    /// Starts or stops the sound with a focus session, when that's wanted.
    /// - Parameter focusing: Whether a session runs now.
    private func focusChanged(_ focusing: Bool) {
        // Only when the option is on.
        guard context.settings[FocusSoundsSettings.playDuringFocus] else { return }
        // Start with focus, unless something already plays.
        if focusing && player.playing == nil {
            // The saved sound.
            player.play(context.settings[FocusSoundsSettings.sound])
            // Remember focus started it.
            startedByFocus = true
        } else if !focusing && startedByFocus {
            // Stop what focus started.
            player.stop()
            // Done.
            startedByFocus = false
        }
    }
}

/// The Sounds tab: one tile per sound and a volume slider.
struct FocusSoundsView: View {
    /// The player, for what's playing.
    let player: FocusSoundPlayer
    /// Settings, for the volume and the focus option.
    let settings: SettingsStore
    /// Plays or stops a sound.
    let onTap: @MainActor (FocusSound) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Tiles over a slider.
    var body: some View {
        // Stacked.
        VStack(spacing: 10) {
            // The tiles.
            HStack(spacing: 8) {
                // One per sound.
                ForEach(FocusSound.allCases, id: \.self) { sound in
                    // A tile.
                    SoundTile(sound: sound, isPlaying: player.playing == sound) { onTap(sound) }
                }
            }
            // Volume.
            HStack(spacing: 8) {
                // Quiet end.
                Image(systemName: "speaker.fill").font(theme.font(.caption)).foregroundStyle(theme.secondary)
                // The slider.
                Slider(value: settings.binding(FocusSoundsSettings.volume), in: 0...1)
                    // Labelled for VoiceOver.
                    .accessibilityLabel(Text("Volume", bundle: .texts))
                // Loud end.
                Image(systemName: "speaker.wave.3.fill").font(theme.font(.caption)).foregroundStyle(theme.secondary)
            }
            // Not too wide.
            .frame(maxWidth: 280)
            // The focus option.
            Toggle(isOn: settings.binding(FocusSoundsSettings.playDuringFocus)) {
                // The label.
                Text("Play during Pomodoro focus", bundle: .texts).font(theme.font(.caption))
            }
            // A small switch.
            .toggleStyle(.switch)
            // Small.
            .controlSize(.mini)
        }
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Padding.
        .padding(.horizontal, 12)
    }
}

/// One sound's tile: its symbol and name, lit while playing.
struct SoundTile: View {
    /// The sound.
    let sound: FocusSound
    /// Whether it's playing.
    let isPlaying: Bool
    /// What a click does.
    let action: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tile.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // Symbol over name.
            VStack(spacing: 4) {
                // The symbol.
                Image(systemName: sound.systemImage).font(.system(size: 18, weight: .medium))
                // The name.
                Text(Self.name(sound)).font(theme.font(.caption))
            }
            // A fixed tile size.
            .frame(width: 68, height: 52)
            // Lit while playing.
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    // Accent while playing, faint otherwise.
                    .fill(isPlaying ? theme.accent.opacity(0.85) : theme.primary.opacity(0.1))
            )
            // White on the accent.
            .foregroundStyle(isPlaying ? Color.white : theme.primary)
            // The whole tile is clickable.
            .contentShape(Rectangle())
        }
        // No default chrome.
        .buttonStyle(.plain)
        // VoiceOver says whether it plays.
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
    }

    /// A sound's name.
    /// - Parameter sound: The sound.
    static func name(_ sound: FocusSound) -> String {
        // One name each.
        switch sound {
        case .rain:
            // Rain.
            return String(localized: "Rain", bundle: .texts)
        case .brownNoise:
            // Brown noise.
            return String(localized: "Brown Noise", bundle: .texts)
        case .wind:
            // Wind.
            return String(localized: "Wind", bundle: .texts)
        case .waves:
            // Waves.
            return String(localized: "Waves", bundle: .texts)
        }
    }
}
