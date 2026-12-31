import NotchKit
import SwiftUI

extension ScreenshotsFeature {
    /// The Screenshots page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let app = String(localized: "Capture", bundle: .texts)
        // Keys.
        let keys = String(localized: "Shortcuts", bundle: .texts)
        // Files.
        let files = String(localized: "Saving", bundle: .texts)
        // The preview.
        let preview = String(localized: "Preview", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "camera.viewfinder",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Which app takes them.
                SettingsRow(
                    id: "engine", title: String(localized: "Take screenshots with", bundle: .texts), section: app,
                    keywords: ["shottr", "cleanshot", "app", "engine"], isMore: true
                ) {
                    // The three choices.
                    ChoicePickerRow(
                        settings: settings, key: ScreenshotsSettings.engine,
                        title: String(localized: "Take screenshots with", bundle: .texts),
                        detail: String(
                            localized:
                                "Shottr and CleanShot X are asked through their URL schemes; in Shottr, turn on its URL scheme in Settings → Advanced first. Their own settings then decide where files go.",
                            bundle: .texts),
                        choices: [
                            SettingChoice(
                                ScreenshotEngine.builtIn.rawValue, String(localized: "BetterNotchOut", bundle: .texts)),
                            SettingChoice(ScreenshotEngine.shottr.rawValue, "Shottr"),
                            SettingChoice(ScreenshotEngine.cleanShot.rawValue, "CleanShot X"),
                        ])
                },
                // Area.
                SettingsRow(
                    id: "areaKey", title: String(localized: "Capture an area", bundle: .texts), section: keys,
                    keywords: ["hotkey", "area"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(areaShortcut, title: String(localized: "Capture an area", bundle: .texts))
                },
                // Window.
                SettingsRow(
                    id: "windowKey", title: String(localized: "Capture a window", bundle: .texts), section: keys,
                    keywords: ["hotkey", "window"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(windowShortcut, title: String(localized: "Capture a window", bundle: .texts))
                },
                // Screen.
                SettingsRow(
                    id: "screenKey", title: String(localized: "Capture the screen", bundle: .texts), section: keys,
                    keywords: ["hotkey", "screen", "display"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(screenShortcut, title: String(localized: "Capture the screen", bundle: .texts))
                },
                // Scrolling.
                SettingsRow(
                    id: "scrollingKey", title: String(localized: "Scrolling capture", bundle: .texts), section: keys,
                    keywords: ["hotkey", "scrolling", "long"], isMore: true
                ) {
                    // Recorder.
                    FeatureShortcutRow(
                        scrollingShortcut, title: String(localized: "Scrolling capture", bundle: .texts))
                },
                // The folder.
                SettingsRow(
                    id: "folder", title: String(localized: "Save to", bundle: .texts), section: files,
                    keywords: ["folder", "location", "desktop"]
                ) {
                    // The shared folder row.
                    CaptureFolderRow(settings: settings)
                },
                // The file name.
                SettingsRow(
                    id: "pattern", title: String(localized: "File name", bundle: .texts), section: files,
                    keywords: ["name", "pattern"], isMore: true
                ) {
                    // The shared pattern row.
                    CapturePatternRow(
                        settings: settings, key: CaptureSettings.screenshotPattern,
                        title: String(localized: "File name", bundle: .texts))
                },
                // The format.
                SettingsRow(
                    id: "format", title: String(localized: "Format", bundle: .texts), section: files,
                    keywords: ["png", "jpeg", "jpg"], isMore: true
                ) {
                    // PNG or JPEG.
                    ChoicePickerRow(
                        settings: settings, key: ScreenshotsSettings.format,
                        title: String(localized: "Format", bundle: .texts),
                        choices: [SettingChoice("png", "PNG"), SettingChoice("jpg", "JPEG")], segmented: true)
                },
                // The clipboard.
                SettingsRow(
                    id: "clipboard", title: String(localized: "Also copy to the clipboard", bundle: .texts),
                    section: files, keywords: ["copy", "clipboard"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CaptureSettings.copyToClipboard,
                        title: String(localized: "Also copy to the clipboard", bundle: .texts))
                },
                // Placement.
                SettingsRow(
                    id: "preview", title: String(localized: "Show a preview", bundle: .texts), section: preview,
                    keywords: ["preview", "thumbnail", "corner"], isMore: true
                ) {
                    // Corner, notch or none.
                    ChoicePickerRow(
                        settings: settings, key: CaptureSettings.preview,
                        title: String(localized: "Show a preview", bundle: .texts),
                        choices: [
                            SettingChoice(
                                CapturePreviewPlacement.corner.rawValue,
                                String(localized: "In a corner", bundle: .texts)),
                            SettingChoice(
                                CapturePreviewPlacement.notch.rawValue,
                                String(localized: "From the notch", bundle: .texts)),
                            SettingChoice(
                                CapturePreviewPlacement.none.rawValue, String(localized: "Don't show", bundle: .texts)),
                        ])
                },
                // Which corner.
                SettingsRow(
                    id: "corner", title: String(localized: "Corner", bundle: .texts), section: preview,
                    keywords: ["corner", "left", "right"], isMore: true
                ) {
                    // Left or right.
                    ChoicePickerRow(
                        settings: settings, key: CaptureSettings.previewCorner,
                        title: String(localized: "Corner", bundle: .texts),
                        choices: [
                            SettingChoice("bottomTrailing", String(localized: "Bottom right", bundle: .texts)),
                            SettingChoice("bottomLeading", String(localized: "Bottom left", bundle: .texts)),
                        ], segmented: true)
                },
                // How long.
                SettingsRow(
                    id: "seconds", title: String(localized: "Preview stays for", bundle: .texts), section: preview,
                    keywords: ["seconds", "time"], isMore: true
                ) {
                    // Seconds.
                    SecondsSliderRow(
                        settings: settings, key: CaptureSettings.previewSeconds,
                        title: String(localized: "Preview stays for", bundle: .texts), range: 2...20)
                },
                // Clear the list.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear recent screenshots", bundle: .texts), section: files,
                    keywords: ["clear", "recent"]
                ) {
                    // Confirmed first.
                    ConfirmedClearRow(
                        detail: String(
                            localized: "Empties the list in the Capture tab. The files stay where they are.",
                            bundle: .texts),
                        isAvailable: { ScreenshotsFeature.running != nil },
                        clear: { ScreenshotsFeature.running?.clearRecent() })
                },
            ],
            // Where captures go and what they're called is on this page too.
            settingPrefixes: ["screenshots.", "capture.", "\(AppTraces.shortcutPrefix)feature.screenshots."])
    }
}
