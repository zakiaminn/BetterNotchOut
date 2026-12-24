import NotchKit
import SwiftUI

extension ScreenshotsFeature {
    /// The Screenshots page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let app = String(localized: "Capture", bundle: .module)
        // Keys.
        let keys = String(localized: "Shortcuts", bundle: .module)
        // Files.
        let files = String(localized: "Saving", bundle: .module)
        // The preview.
        let preview = String(localized: "Preview", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "camera.viewfinder",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Which app takes them.
                SettingsRow(
                    id: "engine", title: String(localized: "Take screenshots with", bundle: .module), section: app,
                    keywords: ["shottr", "cleanshot", "app", "engine"]
                ) {
                    // The three choices.
                    ChoicePickerRow(
                        settings: settings, key: ScreenshotsSettings.engine,
                        title: String(localized: "Take screenshots with", bundle: .module),
                        detail: String(
                            localized:
                                "Shottr and CleanShot X are asked through their URL schemes; in Shottr, turn on its URL scheme in Settings → Advanced first. Their own settings then decide where files go.",
                            bundle: .module),
                        choices: [
                            SettingChoice(
                                ScreenshotEngine.builtIn.rawValue, String(localized: "BetterNotchOut", bundle: .module)),
                            SettingChoice(ScreenshotEngine.shottr.rawValue, "Shottr"),
                            SettingChoice(ScreenshotEngine.cleanShot.rawValue, "CleanShot X"),
                        ])
                },
                // Area.
                SettingsRow(
                    id: "areaKey", title: String(localized: "Capture an area", bundle: .module), section: keys,
                    keywords: ["hotkey", "area"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(areaShortcut, title: String(localized: "Capture an area", bundle: .module))
                },
                // Window.
                SettingsRow(
                    id: "windowKey", title: String(localized: "Capture a window", bundle: .module), section: keys,
                    keywords: ["hotkey", "window"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(windowShortcut, title: String(localized: "Capture a window", bundle: .module))
                },
                // Screen.
                SettingsRow(
                    id: "screenKey", title: String(localized: "Capture the screen", bundle: .module), section: keys,
                    keywords: ["hotkey", "screen", "display"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(screenShortcut, title: String(localized: "Capture the screen", bundle: .module))
                },
                // Scrolling.
                SettingsRow(
                    id: "scrollingKey", title: String(localized: "Scrolling capture", bundle: .module), section: keys,
                    keywords: ["hotkey", "scrolling", "long"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(
                        scrollingShortcut, title: String(localized: "Scrolling capture", bundle: .module))
                },
                // The folder.
                SettingsRow(
                    id: "folder", title: String(localized: "Save to", bundle: .module), section: files,
                    keywords: ["folder", "location", "desktop"]
                ) {
                    // The shared folder row.
                    CaptureFolderRow(settings: settings)
                },
                // The file name.
                SettingsRow(
                    id: "pattern", title: String(localized: "File name", bundle: .module), section: files,
                    keywords: ["name", "pattern"]
                ) {
                    // The shared pattern row.
                    CapturePatternRow(
                        settings: settings, key: CaptureSettings.screenshotPattern,
                        title: String(localized: "File name", bundle: .module))
                },
                // The format.
                SettingsRow(
                    id: "format", title: String(localized: "Format", bundle: .module), section: files,
                    keywords: ["png", "jpeg", "jpg"]
                ) {
                    // PNG or JPEG.
                    ChoicePickerRow(
                        settings: settings, key: ScreenshotsSettings.format,
                        title: String(localized: "Format", bundle: .module),
                        choices: [SettingChoice("png", "PNG"), SettingChoice("jpg", "JPEG")], segmented: true)
                },
                // The clipboard.
                SettingsRow(
                    id: "clipboard", title: String(localized: "Also copy to the clipboard", bundle: .module),
                    section: files, keywords: ["copy", "clipboard"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CaptureSettings.copyToClipboard,
                        title: String(localized: "Also copy to the clipboard", bundle: .module))
                },
                // Placement.
                SettingsRow(
                    id: "preview", title: String(localized: "Show a preview", bundle: .module), section: preview,
                    keywords: ["preview", "thumbnail", "corner"]
                ) {
                    // Corner, notch or none.
                    ChoicePickerRow(
                        settings: settings, key: CaptureSettings.preview,
                        title: String(localized: "Show a preview", bundle: .module),
                        choices: [
                            SettingChoice(
                                CapturePreviewPlacement.corner.rawValue,
                                String(localized: "In a corner", bundle: .module)),
                            SettingChoice(
                                CapturePreviewPlacement.notch.rawValue,
                                String(localized: "From the notch", bundle: .module)),
                            SettingChoice(
                                CapturePreviewPlacement.none.rawValue, String(localized: "Don't show", bundle: .module)),
                        ])
                },
                // Which corner.
                SettingsRow(
                    id: "corner", title: String(localized: "Corner", bundle: .module), section: preview,
                    keywords: ["corner", "left", "right"]
                ) {
                    // Left or right.
                    ChoicePickerRow(
                        settings: settings, key: CaptureSettings.previewCorner,
                        title: String(localized: "Corner", bundle: .module),
                        choices: [
                            SettingChoice("bottomTrailing", String(localized: "Bottom right", bundle: .module)),
                            SettingChoice("bottomLeading", String(localized: "Bottom left", bundle: .module)),
                        ], segmented: true)
                },
                // How long.
                SettingsRow(
                    id: "seconds", title: String(localized: "Preview stays for", bundle: .module), section: preview,
                    keywords: ["seconds", "time"]
                ) {
                    // Seconds.
                    SecondsSliderRow(
                        settings: settings, key: CaptureSettings.previewSeconds,
                        title: String(localized: "Preview stays for", bundle: .module), range: 2...20)
                },
                // Clear the list.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear recent screenshots", bundle: .module), section: files,
                    keywords: ["clear", "recent"]
                ) {
                    // Confirmed first.
                    ConfirmedClearRow(
                        detail: String(
                            localized: "Empties the list in the Capture tab. The files stay where they are.",
                            bundle: .module),
                        isAvailable: { ScreenshotsFeature.running != nil },
                        clear: { ScreenshotsFeature.running?.clearRecent() })
                },
            ],
            // Where captures go and what they're called is on this page too.
            settingPrefixes: ["screenshots.", "capture.", "\(AppTraces.shortcutPrefix)feature.screenshots."])
    }
}
