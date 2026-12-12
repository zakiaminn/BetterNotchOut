import NotchKit
import SwiftUI

extension EdgeSlidersFeature {
    /// The Trackpad Edge Sliders page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The section.
        let edges = String(localized: "Edges", bundle: .module)
        // The choices for every edge.
        let choices = [
            SettingChoice(EdgeAction.none.rawValue, String(localized: "Nothing", bundle: .module)),
            SettingChoice(EdgeAction.volume.rawValue, String(localized: "Volume", bundle: .module)),
            SettingChoice(EdgeAction.brightness.rawValue, String(localized: "Brightness", bundle: .module)),
            SettingChoice(EdgeAction.backlight.rawValue, String(localized: "Backlight", bundle: .module)),
        ]
        // One row per edge.
        let rows: [(TrackpadEdge, String)] = [
            (.left, String(localized: "Left edge", bundle: .module)),
            (.right, String(localized: "Right edge", bundle: .module)),
            (.top, String(localized: "Top edge", bundle: .module)),
            (.bottom, String(localized: "Bottom edge", bundle: .module)),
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
                                    bundle: .module)
                                : nil,
                            choices: choices)
                    }
                })
    }
}
