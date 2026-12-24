// NotchKit provides the settings page types.
import NotchKit
// SwiftUI provides the rows' views.
import SwiftUI

extension LockSound {
    /// The name in the menu.
    var name: String {
        // Our own names.
        switch self {
        // Silence.
        case .none: String(localized: "None", bundle: .texts)
        // The bolt.
        case .latch: String(localized: "Latch", bundle: .texts)
        // Down.
        case .dusk: String(localized: "Dusk", bundle: .texts)
        // Wood.
        case .drum: String(localized: "Drum", bundle: .texts)
        }
    }
}

extension UnlockSound {
    /// The name in the menu.
    var name: String {
        // Our own names.
        switch self {
        // Silence.
        case .none: String(localized: "None", bundle: .texts)
        // The bolt.
        case .release: String(localized: "Release", bundle: .texts)
        // Up.
        case .dawn: String(localized: "Dawn", bundle: .texts)
        // Glass.
        case .ripple: String(localized: "Ripple", bundle: .texts)
        }
    }
}

extension LockScreenFeature {
    /// The page: the pill, the padlock and the sounds.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The way onto the lock screen.
        let screenLock = context.island.screenLock
        // The headings.
        let island = String(localized: "Island", bundle: .texts)
        // The second one.
        let sounds = String(localized: "Sounds", bundle: .texts)
        // The titles, which are also what the search finds.
        let pill = String(localized: "Show the pill on the lock screen", bundle: .texts)
        // The padlock.
        let padlock = String(localized: "Padlock when locking and unlocking", bundle: .texts)
        // Locking.
        let lock = String(localized: "Locking", bundle: .texts)
        // Unlocking.
        let unlock = String(localized: "Unlocking", bundle: .texts)
        // Both.
        let volume = String(localized: "Volume", bundle: .texts)
        // Plays a sound as soon as it's chosen.
        let preview = SystemLockSoundPlayer()
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "lock.display",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Whether it works here.
                SettingsRow(id: "space", title: displayName, section: nil, keywords: ["macOS"]) {
                    LockSpaceStatusRow(screenLock: screenLock)
                },
                // The pill.
                SettingsRow(id: "pill", title: pill, section: island, keywords: ["screen saver", "notch"]) {
                    SettingToggleRow(
                        settings: settings, key: LockScreenSettings.pill, title: pill,
                        detail: String(
                            localized:
                                "And over the screen saver. Only music, timers and the padlock are shown there, and it can't be opened.",
                            bundle: .texts))
                },
                // The padlock.
                SettingsRow(id: "padlock", title: padlock, section: island, keywords: ["animation"]) {
                    SettingToggleRow(settings: settings, key: LockScreenSettings.padlock, title: padlock)
                },
                // The sound for locking.
                SettingsRow(id: "lockSound", title: lock, section: sounds, keywords: ["sound"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockScreenSettings.lockSound, title: lock,
                        choices: LockSound.allCases.map { SettingChoice($0, $0.name) }
                    )
                    // Heard when chosen.
                    .onChange(of: settings[LockScreenSettings.lockSound]) { _, sound in
                        // As loud as it will be.
                        preview.play(LockSoundSynth.notes(for: sound), volume: settings[LockScreenSettings.volume])
                    }
                },
                // The sound for unlocking.
                SettingsRow(id: "unlockSound", title: unlock, section: sounds, keywords: ["sound"]) {
                    ChoicePickerRow(
                        settings: settings, key: LockScreenSettings.unlockSound, title: unlock,
                        choices: UnlockSound.allCases.map { SettingChoice($0, $0.name) }
                    )
                    // Heard when chosen.
                    .onChange(of: settings[LockScreenSettings.unlockSound]) { _, sound in
                        // As loud as it will be.
                        preview.play(LockSoundSynth.notes(for: sound), volume: settings[LockScreenSettings.volume])
                    }
                },
                // How loud.
                SettingsRow(id: "volume", title: volume, section: sounds, keywords: ["loud", "quiet"]) {
                    NumberSliderRow(
                        settings: settings, key: LockScreenSettings.volume, title: volume, range: 0...1, step: 0.05
                    ) { $0.formatted(.percent.precision(.fractionLength(0))) }
                },
            ])
    }
}
