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
        let recording = String(localized: "Recording", bundle: .module)
        // Keys.
        let keys = String(localized: "Shortcuts", bundle: .module)
        // Files.
        let files = String(localized: "Saving", bundle: .module)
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
                    id: "systemAudio", title: String(localized: "Record what the Mac plays", bundle: .module),
                    section: recording, keywords: ["audio", "sound"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.systemAudio,
                        title: String(localized: "Record what the Mac plays", bundle: .module),
                        detail: String(localized: "BetterNotchOut's own sounds are left out.", bundle: .module))
                },
                // The microphone.
                SettingsRow(
                    id: "microphone", title: String(localized: "Record the microphone", bundle: .module),
                    section: recording, keywords: ["mic", "voice"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.microphone,
                        title: String(localized: "Record the microphone", bundle: .module),
                        detail: newer
                            ? String(localized: "Asks for the microphone the first time.", bundle: .module)
                            : String(localized: "Needs macOS 15 or later.", bundle: .module))
                },
                // The pointer.
                SettingsRow(
                    id: "cursor", title: String(localized: "Show the pointer", bundle: .module), section: recording,
                    keywords: ["cursor", "pointer"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.showCursor,
                        title: String(localized: "Show the pointer", bundle: .module))
                },
                // Clicks.
                SettingsRow(
                    id: "clicks", title: String(localized: "Show clicks", bundle: .module), section: recording,
                    keywords: ["clicks", "mouse"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenRecorderSettings.showClicks,
                        title: String(localized: "Show clicks", bundle: .module),
                        detail: newer ? nil : String(localized: "Needs macOS 15 or later.", bundle: .module))
                },
                // Frame rate.
                SettingsRow(
                    id: "frameRate", title: String(localized: "Frame rate", bundle: .module), section: recording,
                    keywords: ["fps", "frames"]
                ) {
                    // 30 or 60.
                    ChoicePickerRow(
                        settings: settings, key: ScreenRecorderSettings.frameRate,
                        title: String(localized: "Frame rate", bundle: .module),
                        choices: [SettingChoice(30, "30 fps"), SettingChoice(60, "60 fps")], segmented: true)
                },
                // Screen.
                SettingsRow(
                    id: "screenKey", title: String(localized: "Record the screen", bundle: .module), section: keys,
                    keywords: ["hotkey", "record"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(
                        screenShortcut, title: String(localized: "Record the screen (or stop)", bundle: .module))
                },
                // Area.
                SettingsRow(
                    id: "areaKey", title: String(localized: "Record an area", bundle: .module), section: keys,
                    keywords: ["hotkey", "record", "area"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(
                        areaShortcut, title: String(localized: "Record an area (or stop)", bundle: .module))
                },
                // The folder.
                SettingsRow(
                    id: "folder", title: String(localized: "Save to", bundle: .module), section: files,
                    keywords: ["folder", "location"]
                ) {
                    // Shared with screenshots.
                    CaptureFolderRow(settings: settings)
                },
                // The file name.
                SettingsRow(
                    id: "pattern", title: String(localized: "File name", bundle: .module), section: files,
                    keywords: ["name", "pattern"]
                ) {
                    // The recording pattern.
                    CapturePatternRow(
                        settings: settings, key: CaptureSettings.recordingPattern,
                        title: String(localized: "File name", bundle: .module))
                },
            ],
            // The file name of recordings is on this page too.
            settingPrefixes: [
                "screenRecorder.", CaptureSettings.recordingPattern.name,
                "\(AppTraces.shortcutPrefix)feature.screenRecorder.",
            ])
    }
}
