// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the meter.
import SwiftUI
// SystemBridge says whether the sensor can be read.
import SystemBridge

extension KnockFeature {
    /// The Knock page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let actions = String(localized: "Actions", bundle: .texts)
        // The chassis.
        let chassis = String(localized: "Knock on the Mac", bundle: .texts)
        // The trackpad.
        let trackpad = String(localized: "Tap the trackpad", bundle: .texts)
        // A key.
        let key = String(localized: "Tap a key", bundle: .texts)
        // Row titles.
        let titles = [
            String(localized: "Once", bundle: .texts), String(localized: "Twice", bundle: .texts),
            String(localized: "Three times", bundle: .texts),
        ]
        // How light.
        let sensitivity = String(localized: "Sensitivity", bundle: .texts)
        // The meter.
        let meter = String(localized: "Try it", bundle: .texts)
        // How many.
        let fingers = String(localized: "Fingers", bundle: .texts)
        // Which.
        let modifier = String(localized: "Key", bundle: .texts)
        // One action per count.
        let actionRows = zip(titles, KnockSettings.actions).enumerated().map { index, pair in
            // The command's row.
            SettingsRow(
                id: "action\(index + 1)", title: pair.0, section: actions, keywords: ["knock", "double", "command"]
            ) {
                // Any action or app.
                CommandRow(
                    settings: settings, key: pair.1, title: pair.0, registry: context.island.commands)
            }
        }
        // The sensors' rows.
        let sensorRows = [
            // The chassis.
            SettingsRow(id: "chassis", title: chassis, section: chassis, keywords: ["accelerometer", "chassis"]) {
                // On or off.
                SettingToggleRow(
                    settings: settings, key: KnockSettings.usesChassis, title: chassis,
                    detail: String(
                        localized: "For Apple silicon laptops. Knocks while you type don't count.", bundle: .texts))
            },
            // How light.
            SettingsRow(
                id: "sensitivity", title: sensitivity, section: chassis, keywords: ["strength", "threshold"],
                isMore: true
            ) {
                // From firm to light.
                NumberSliderRow(
                    settings: settings, key: KnockSettings.sensitivity, title: sensitivity, range: 0...1, step: 0.05
                ) { $0.formatted(.percent.precision(.fractionLength(0))) }
            },
            // The meter.
            SettingsRow(
                id: "meter", title: meter, section: chassis, keywords: ["calibrate", "meter", "test"], isMore: true
            ) {
                // Live.
                KnockMeterRow(settings: settings, title: meter)
            },
            // The trackpad.
            SettingsRow(id: "trackpad", title: trackpad, section: trackpad, keywords: ["touch", "fingers"]) {
                // On or off.
                SettingToggleRow(settings: settings, key: KnockSettings.usesTrackpad, title: trackpad)
            },
            // How many fingers.
            SettingsRow(
                id: "fingers", title: fingers, section: trackpad, keywords: ["three", "four", "five"], isMore: true
            ) {
                // Three to five: fewer are everyday clicks.
                ChoicePickerRow(
                    settings: settings, key: KnockSettings.fingers, title: fingers,
                    detail: String(localized: "macOS may use three fingers for Look Up.", bundle: .texts),
                    choices: (3...5).map { SettingChoice($0, $0.formatted()) }, segmented: true)
            },
            // A key.
            SettingsRow(id: "modifier", title: key, section: key, keywords: ["modifier", "double tap"]) {
                // On or off.
                SettingToggleRow(
                    settings: settings, key: KnockSettings.usesModifier, title: key,
                    detail: String(localized: "Pressing it with other keys works as usual.", bundle: .texts))
            },
            // Which key.
            SettingsRow(
                id: "key", title: modifier, section: key, keywords: ["command", "option", "control", "fn"], isMore: true
            ) {
                // Left and right are told apart.
                ChoicePickerRow(
                    settings: settings, key: KnockSettings.modifier, title: modifier,
                    choices: KnockKey.allCases.map { SettingChoice($0.rawValue, $0.title) })
            },
        ]
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "hand.tap",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + actionRows + sensorRows
                + context.permissionRows([.inputMonitoring], section: key))
    }
}

extension KnockKey {
    /// Its name in the picker.
    var title: String {
        // With its side.
        switch self {
        // ⌃.
        case .leftControl: String(localized: "Left ⌃", bundle: .texts)
        // ⌥.
        case .leftOption: String(localized: "Left ⌥", bundle: .texts)
        // ⌘.
        case .leftCommand: String(localized: "Left ⌘", bundle: .texts)
        // ⌘ on the right.
        case .rightCommand: String(localized: "Right ⌘", bundle: .texts)
        // ⌥ on the right.
        case .rightOption: String(localized: "Right ⌥", bundle: .texts)
        // fn.
        case .function: String(localized: "fn or 🌐", bundle: .texts)
        }
    }
}

/// Shows how hard the Mac is knocked, and how hard it needs to be.
struct KnockMeterRow: View {
    /// The store, for the sensitivity.
    let settings: SettingsStore
    /// The label.
    let title: String
    /// What it shows.
    @State private var meter = KnockMeter.shared

    /// What to tell the user under the bar.
    private var note: String {
        // Counted, by any sensor.
        if let knock = meter.lastKnock {
            // Where.
            return switch knock.source {
            // The chassis.
            case .chassis: String(localized: "Knocks: \(knock.count)", bundle: .texts)
            // The trackpad.
            case .trackpad: String(localized: "Trackpad taps: \(knock.count)", bundle: .texts)
            // The key.
            case .modifier: String(localized: "Key taps: \(knock.count)", bundle: .texts)
            }
        }
        // Whether there's anything to feel.
        return switch meter.availability {
        // Kept by macOS.
        case .restricted:
            String(
                localized:
                    "This version of macOS doesn't let apps read the motion sensor, so knocking on the Mac doesn't work. Tapping the trackpad or a key does.",
                bundle: .texts)
        // None built in.
        case .missing:
            String(localized: "This Mac has no motion sensor. Tap the trackpad or a key instead.", bundle: .texts)
        // Turned off by hand.
        case .killed: String(localized: "The motion sensor is turned off for BetterNotchOut.", bundle: .texts)
        // Usable.
        case .available, nil:
            meter.isRunning
                ? String(localized: "Knock next to the trackpad. The bar has to pass the line.", bundle: .texts)
                : String(localized: "Turn this on to try it.", bundle: .texts)
        }
    }

    /// The bar with the line, and what it means.
    var body: some View {
        // How hard it needs to be.
        let needed = KnockMeter.position(
            of: ChassisDetector.threshold(sensitivity: settings.value(KnockSettings.sensitivity)))
        // Label and bar.
        LabeledContent {
            // The bar.
            GeometryReader { space in
                // The level over the track.
                ZStack(alignment: .leading) {
                    // The track.
                    Capsule().fill(.quaternary)
                    // The level.
                    Capsule()
                        // Green once it's enough.
                        .fill(meter.level >= needed ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                        // As far as it goes.
                        .frame(width: space.size.width * meter.level)
                    // The line.
                    Rectangle()
                        // Clear against both.
                        .fill(.primary)
                        // Thin.
                        .frame(width: 2)
                        // Where it's enough.
                        .offset(x: space.size.width * needed - 1)
                }
            }
            // A thin bar.
            .frame(width: 180, height: 10)
            // Spoken as a percentage.
            .accessibilityElement()
            // Its name.
            .accessibilityLabel(Text(verbatim: title))
            // Its value.
            .accessibilityValue(Text(meter.level, format: .percent.precision(.fractionLength(0))))
        } label: {
            // The title.
            Text(verbatim: title)
            // What it means.
            Text(verbatim: note)
        }
        // Somebody is looking.
        .onAppear { meter.watch(true) }
        // Nobody is.
        .onDisappear { meter.watch(false) }
        // Known even while the feature is off.
        .task { meter.availability = await MotionBridge.shared.availability() }
    }
}
