import NotchKit
import SwiftUI
import SystemBridge

extension ScreenRecorderFeature {
    /// The Screen Recorder page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let recording = String(localized: "Recording", bundle: .texts)
        // Keys.
        let keys = String(localized: "Shortcuts", bundle: .texts)
        // Files.
        let files = String(localized: "Saving", bundle: .texts)
        // macOS 15 extras.
        let newer = ScreenRecordingOptions.supportsMicrophoneAndClicks
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "record.circle",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Sound.
                SettingsRow(
                    id: "systemAudio", title: String(localized: "Record what the Mac plays", bundle: .texts),
                    section: recording, keywords: ["audio", "sound"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.systemAudio,
                        title: String(localized: "Record what the Mac plays", bundle: .texts),
                        detail: String(localized: "BetterNotchOut's own sounds are left out.", bundle: .texts))
                },
                // The microphone.
                SettingsRow(
                    id: "microphone", title: String(localized: "Record the microphone", bundle: .texts),
                    section: recording, keywords: ["mic", "voice"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.microphone,
                        title: String(localized: "Record the microphone", bundle: .texts),
                        detail: newer
                            ? String(localized: "Asks for the microphone the first time.", bundle: .texts)
                            : String(localized: "Needs macOS 15 or later.", bundle: .texts))
                },
                // The pointer.
                SettingsRow(
                    id: "cursor", title: String(localized: "Show the pointer", bundle: .texts), section: recording,
                    keywords: ["cursor", "pointer"], isMore: true
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.showCursor,
                        title: String(localized: "Show the pointer", bundle: .texts))
                },
                // Clicks.
                SettingsRow(
                    id: "clicks", title: String(localized: "Show clicks", bundle: .texts), section: recording,
                    keywords: ["clicks", "mouse"], isMore: true
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.showClicks,
                        title: String(localized: "Show clicks", bundle: .texts),
                        detail: newer ? nil : String(localized: "Needs macOS 15 or later.", bundle: .texts))
                },
                // Frame rate.
                SettingsRow(
                    id: "frameRate", title: String(localized: "Frame rate", bundle: .texts), section: recording,
                    keywords: ["fps", "frames"], isMore: true
                ) {
                    // 30 or 60.
                    ChoicePickerRow(
                        settings: settings, key: ScreenRecorderSettings.frameRate,
                        title: String(localized: "Frame rate", bundle: .texts),
                        choices: [SettingChoice(30, "30 fps"), SettingChoice(60, "60 fps")], segmented: true)
                },
                // Screen.
                SettingsRow(
                    id: "screenKey", title: String(localized: "Record the screen", bundle: .texts), section: keys,
                    keywords: ["hotkey", "record"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(
                        screenShortcut, title: String(localized: "Record the screen (or stop)", bundle: .texts))
                },
                // Area.
                SettingsRow(
                    id: "areaKey", title: String(localized: "Record an area", bundle: .texts), section: keys,
                    keywords: ["hotkey", "record", "area"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(
                        areaShortcut, title: String(localized: "Record an area (or stop)", bundle: .texts))
                },
                // The folder.
                SettingsRow(
                    id: "folder", title: String(localized: "Save to", bundle: .texts), section: files,
                    keywords: ["folder", "location"]
                ) {
                    // Shared with screenshots.
                    CaptureFolderRow(settings: settings)
                },
                // The file name.
                SettingsRow(
                    id: "pattern", title: String(localized: "File name", bundle: .texts), section: files,
                    keywords: ["name", "pattern"], isMore: true
                ) {
                    // The recording pattern.
                    CapturePatternRow(
                        settings: settings, key: CaptureSettings.recordingPattern,
                        title: String(localized: "File name", bundle: .texts))
                },
            ],
            // The file name of recordings is on this page too.
            settingPrefixes: [
                "screenRecorder.", CaptureSettings.recordingPattern.name,
                "\(AppTraces.shortcutPrefix)feature.screenRecorder.",
            ])
    }
}
