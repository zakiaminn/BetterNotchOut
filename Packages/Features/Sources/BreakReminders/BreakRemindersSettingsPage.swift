// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Break Reminders page in Settings.
extension BreakRemindersFeature {
    /// The page: each kind of reminder with its interval, the custom text and what counts as a break.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let reminders = String(localized: "Reminders", bundle: .module)
        // Breaks.
        let breaks = String(localized: "Breaks", bundle: .module)
        // One row per kind.
        let kindRows = BreakKind.allCases.map { kind in
            // The row.
            SettingsRow(
                id: "kind.\(kind.rawValue)", title: Self.kindName(kind), section: reminders,
                keywords: ["break", "reminder", "interval", kind.rawValue]
            ) {
                // On/off and the interval.
                BreakKindRow(settings: settings, kind: kind)
            }
        }
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "figure.stand",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + kindRows + [
                // The custom text.
                SettingsRow(
                    id: "customText", title: String(localized: "Custom reminder text", bundle: .module),
                    section: reminders, keywords: ["custom", "text", "message"]
                ) {
                    // A text field.
                    BreakTextRow(settings: settings)
                },
                // What counts as a break.
                SettingsRow(
                    id: "awayMinutes", title: String(localized: "Time away that counts as a break", bundle: .module),
                    section: breaks, keywords: ["away", "idle", "lock", "sleep"]
                ) {
                    // A few lengths.
                    ChoicePickerRow(
                        settings: settings, key: BreakSettings.awayMinutes,
                        title: String(localized: "Time away that counts as a break", bundle: .module),
                        detail: String(
                            localized:
                                "Reminders wait during calls, full-screen apps and presentations, and start over when you come back from a break.",
                            bundle: .module),
                        choices: [2, 5, 10, 15].map {
                            // n minutes.
                            SettingChoice($0, String(localized: "\($0) min", bundle: .module))
                        })
                },
            ], settingPrefixes: ["breaks."])
    }

    /// A kind's name in Settings.
    /// - Parameter kind: The kind.
    static func kindName(_ kind: BreakKind) -> String {
        // One each.
        switch kind {
        case .eyes:
            // 20-20-20.
            return String(localized: "Rest your eyes (20-20-20)", bundle: .module)
        case .stand:
            // Stand.
            return String(localized: "Stand up", bundle: .module)
        case .water:
            // Water.
            return String(localized: "Drink water", bundle: .module)
        case .custom:
            // The user's own.
            return String(localized: "Your own reminder", bundle: .module)
        }
    }
}

/// A kind's toggle and its interval.
struct BreakKindRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The kind.
    let kind: BreakKind

    /// The toggle with a stepper beside it.
    var body: some View {
        // The interval key.
        let minutesKey = BreakSettings.minutes(kind)
        // A binding that keeps the interval in range.
        let minutes = Binding<Int>(
            get: { settings[minutesKey] },
            set: {
                settings[minutesKey] = min(
                    max($0, BreakSettings.minutesRange.lowerBound), BreakSettings.minutesRange.upperBound)
            })
        // Whether this kind is on.
        let isOn = settings[BreakSettings.enabled(kind)]
        // The name, then the controls. Their own labels are hidden: Settings gives each label half
        // the row, which left the name a few letters wide.
        HStack {
            // The name.
            Text(BreakRemindersFeature.kindName(kind))
            // Controls on the right.
            Spacer()
            // Every n minutes.
            Text("Every \(minutes.wrappedValue) min", bundle: .module)
                // Digits don't jiggle.
                .monospacedDigit()
                // Dimmed while off.
                .foregroundStyle(isOn ? .primary : .secondary)
                // The stepper says it.
                .accessibilityHidden(true)
            // The interval.
            Stepper(value: minutes, in: BreakSettings.minutesRange, step: 5) {
                // Read aloud only.
                Text("Every \(minutes.wrappedValue) min", bundle: .module)
            }
            // Just the arrows.
            .labelsHidden()
            // Only while that kind is on.
            .disabled(!isOn)
            // On or off.
            Toggle(isOn: settings.binding(BreakSettings.enabled(kind))) {
                // Read aloud only.
                Text(BreakRemindersFeature.kindName(kind))
            }
            // Just the switch.
            .labelsHidden()
        }
    }
}

/// The custom reminder's text field.
struct BreakTextRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// The field.
    var body: some View {
        // Bound straight to the setting.
        TextField(
            String(localized: "Custom reminder text", bundle: .module),
            text: Binding(
                get: { settings[BreakSettings.customText] }, set: { settings[BreakSettings.customText] = $0 }),
            prompt: Text("Time for a break", bundle: .module))
    }
}
