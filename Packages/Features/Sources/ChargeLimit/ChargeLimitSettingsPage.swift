// NotchKit provides the settings rows.
import NotchKit
// SwiftUI provides the text.
import SwiftUI

/// The Charge Limit page.
@MainActor
enum ChargeLimitSettingsPage {
    /// Builds the page.
    /// - Parameter context: What the page reads and changes.
    static func make(_ context: FeatureSettingsContext) -> SettingsPage {
        // Shorthand.
        let settings = context.settings
        // The limit.
        let limit = String(localized: "Limit", bundle: .module)
        // What only the helper can do.
        let more = String(localized: "With the helper", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: ChargeLimitFeature.id), title: ChargeLimitFeature.displayName,
            systemImage: "battery.75percent", order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The limit's own switch.
                SettingsRow(
                    id: "isOn", title: String(localized: "Limit charging", bundle: .module), section: limit,
                    keywords: ["battery", "health", "stop"]
                ) {
                    // It works without the app.
                    SettingToggleRow(
                        settings: settings, key: ChargeLimitSettings.isOn,
                        title: String(localized: "Limit charging", bundle: .module),
                        detail: String(
                            localized:
                                "Stays in place when BetterNotchOut isn't running. Turning this feature off removes it.",
                            bundle: .module))
                },
                // The level.
                SettingsRow(
                    id: "percent", title: String(localized: "Stop at", bundle: .module), section: limit,
                    keywords: ["percent", "level"]
                ) {
                    // Half to nearly full.
                    NumberSliderRow(
                        settings: settings, key: ChargeLimitSettings.percent,
                        title: String(localized: "Stop at", bundle: .module), range: ChargeLimitSettings.range, step: 5,
                        format: { "\(Int($0))%" })
                },
                // Drifting.
                SettingsRow(
                    id: "sails", title: String(localized: "Drift before recharging", bundle: .module), section: more,
                    keywords: ["sailing", "drift"]
                ) {
                    // What it's for.
                    SettingToggleRow(
                        settings: settings, key: ChargeLimitSettings.sails,
                        title: String(localized: "Drift before recharging", bundle: .module),
                        detail: String(
                            localized:
                                "Lets the level sink a good way below the limit before charging again, instead of topping up all the time.",
                            bundle: .module))
                },
                // How far.
                SettingsRow(
                    id: "gap", title: String(localized: "Drift by", bundle: .module), section: more,
                    keywords: ["sailing", "range"]
                ) {
                    // A little to a lot.
                    NumberSliderRow(
                        settings: settings, key: ChargeLimitSettings.gap,
                        title: String(localized: "Drift by", bundle: .module), range: ChargeLimitSettings.gaps, step: 5,
                        format: { "\(Int($0))%" })
                },
                // Running down.
                SettingsRow(
                    id: "discharges", title: String(localized: "Run down to the limit", bundle: .module), section: more,
                    keywords: ["discharge", "above"]
                ) {
                    // What it's for.
                    SettingToggleRow(
                        settings: settings, key: ChargeLimitSettings.discharges,
                        title: String(localized: "Run down to the limit", bundle: .module),
                        detail: String(
                            localized:
                                "Above the limit, your Mac runs from its battery even while it's plugged in. Not every Mac can.",
                            bundle: .module))
                },
                // The helper.
                context.helperRow(section: more),
                // What to expect.
                SettingsRow(
                    id: "sleep", title: String(localized: "While your Mac sleeps", bundle: .module), section: more,
                    keywords: ["sleep", "lid", "overnight"]
                ) {
                    // Why a closed Mac may not charge.
                    Text(
                        "The helper can't watch the level while your Mac sleeps, so charging waits below the limit until it wakes. Your Mac stays awake until the limit is reached, unless you close the lid or put it to sleep. On Macs with a charge limit of their own, macOS keeps limits from 80% up itself, and they work during sleep too.",
                        bundle: .module
                    )
                    // Dim.
                    .font(.callout).foregroundStyle(.secondary)
                },
            ])
    }
}
