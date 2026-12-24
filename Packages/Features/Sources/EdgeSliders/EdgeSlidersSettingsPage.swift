import NotchKit
import SwiftUI

extension EdgeSlidersFeature {
    /// The Trackpad Edge Sliders page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The section.
        let edges = String(localized: "Edges", bundle: .texts)
        // The choices for every edge.
        let choices = [
            SettingChoice(EdgeAction.none.rawValue, String(localized: "Nothing", bundle: .texts)),
            SettingChoice(EdgeAction.volume.rawValue, String(localized: "Volume", bundle: .texts)),
            SettingChoice(EdgeAction.brightness.rawValue, String(localized: "Brightness", bundle: .texts)),
            SettingChoice(EdgeAction.backlight.rawValue, String(localized: "Backlight", bundle: .texts)),
        ]
        // One row per edge.
        let rows: [(TrackpadEdge, String)] = [
            (.left, String(localized: "Left edge", bundle: .texts)),
            (.right, String(localized: "Right edge", bundle: .texts)),
            (.top, String(localized: "Top edge", bundle: .texts)),
            (.bottom, String(localized: "Bottom edge", bundle: .texts)),
        ]
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName,
            systemImage: "rectangle.and.hand.point.up.left",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()]
                + rows.map { edge, title in
                    // The edge's row.
                    SettingsRow(
                        id: edge.rawValue, title: title, section: edges,
                        keywords: ["trackpad", "slide", "volume", "brightness"]
                    ) {
                        // A choice.
                        ChoicePickerRow(
                            settings: settings, key: EdgeSlidersSettings.key(for: edge), title: title,
                            detail: edge == .left
                                ? String(
                                    localized:
                                        "Slide one finger up or down along the edge. Top and bottom edges slide left and right.",
                                    bundle: .texts)
                                : nil,
                            choices: choices)
                    }
                })
    }
}
