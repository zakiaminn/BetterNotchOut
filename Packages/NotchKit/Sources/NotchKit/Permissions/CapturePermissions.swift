import AVFoundation
import CoreGraphics
import Foundation
import Speech

extension Permission {
    /// Screen Recording: screenshots, recordings, QR codes and text from the screen.
    public static let screenRecording = Permission("screenRecording")
    /// The camera: the mirror and Face Unlock.
    public static let camera = Permission("camera")
    /// The microphone: a voice track in recordings, and the teleprompter following your voice.
    public static let microphone = Permission("microphone")
    /// On-device speech recognition: the teleprompter following your voice.
    public static let speechRecognition = Permission("speechRecognition")
}

extension PermissionDescriptor {
    /// Where to go when a link to a pane can't be built.
    private static let settingsApp = URL(fileURLWithPath: "/System/Applications/System Settings.app")

    /// Screen Recording, asked for only when a capture feature is used.
    public static let screenRecording = PermissionDescriptor(
        permission: .screenRecording,
        title: String(localized: "Screen Recording", bundle: .module),
        reason: String(
            localized:
                "Lets BetterNotchOut take the screenshots and recordings you ask for, read QR codes and text from the area you pick, and show pictures of your windows when you switch between them. Nothing leaves your Mac unless you ask.",
            bundle: .module),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
            ?? settingsApp,
        suggestsRestartAfterGrant: true,
        check: {
            // The system's answer for this process; it doesn't prompt.
            CGPreflightScreenCaptureAccess() ? .granted : .denied
        },
        request: {
            // Shows the system prompt, or opens System Settings after a refusal.
            _ = CGRequestScreenCaptureAccess()
        })

    /// The camera, asked for when the mirror is first opened or Face Unlock is set up.
    public static let camera = PermissionDescriptor(
        permission: .camera,
        title: String(localized: "Camera", bundle: .module),
        reason: String(
            localized:
                "Shows your camera in the notch while the mirror is open and, if you set up Face Unlock, looks for you when the locked Mac wakes up. The camera is off the rest of the time and nothing is recorded.",
            bundle: .module),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
            ?? settingsApp,
        suggestsRestartAfterGrant: false,
        check: {
            // The system's answer; it doesn't prompt.
            captureState(AVCaptureDevice.authorizationStatus(for: .video))
        },
        request: {
            // macOS ends a process that asks without a reason in its Info.plist.
            guard UsageReason.isDeclared(UsageReason.camera) else { return }
            // Shows the prompt.
            _ = await AVCaptureDevice.requestAccess(for: .video)
        })

    /// The microphone, asked for when a feature that records the voice is used.
    public static let microphone = PermissionDescriptor(
        permission: .microphone,
        title: String(localized: "Microphone", bundle: .module),
        reason: String(
            localized:
                "Types what you dictate, adds your voice to screen recordings when you turn that on, lets the teleprompter follow your voice, and shows how loud you are in a meeting if you want. Nothing is kept except the recordings you make.",
            bundle: .module),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
            ?? settingsApp,
        suggestsRestartAfterGrant: false,
        check: {
            // The system's answer; it doesn't prompt.
            captureState(AVCaptureDevice.authorizationStatus(for: .audio))
        },
        request: {
            // macOS ends a process that asks without a reason in its Info.plist.
            guard UsageReason.isDeclared(UsageReason.microphone) else { return }
            // Shows the prompt.
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        })

    /// Speech recognition, asked for when the teleprompter is set to follow your voice.
    public static let speechRecognition = PermissionDescriptor(
        permission: .speechRecognition,
        title: String(localized: "Speech Recognition", bundle: .module),
        reason: String(
            localized:
                "Types what you dictate and scrolls the teleprompter as you read. Speech is recognized on this Mac and never sent anywhere.",
            bundle: .module),
        settingsURL: URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
            ?? settingsApp,
        suggestsRestartAfterGrant: false,
        check: {
            // The system's answer; it doesn't prompt.
            speechState(SFSpeechRecognizer.authorizationStatus())
        },
        request: {
            // macOS ends a process that asks without a reason in its Info.plist.
            guard UsageReason.isDeclared(UsageReason.speechRecognition) else { return }
            // Shows the prompt and waits for the answer.
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                // The answer arrives on a background queue.
                SFSpeechRecognizer.requestAuthorization { _ in
                    // Done either way; the next check reads it.
                    done.resume()
                }
            }
        })

    /// Reads a camera or microphone status: authorized is granted, never asked is unknown, anything else
    /// is denied.
    /// - Parameter status: The status from AVFoundation.
    static func captureState(_ status: AVAuthorizationStatus) -> PermissionState {
        // One case per answer.
        switch status {
        // Allowed.
        case .authorized: .granted
        // Never asked: the prompt can still be shown.
        case .notDetermined: .unknown
        // Refused or restricted: only System Settings can change it.
        default: .denied
        }
    }

    /// Reads a speech recognition status: authorized is granted, never asked is unknown, anything else is
    /// denied.
    /// - Parameter status: The status from Speech.
    static func speechState(_ status: SFSpeechRecognizerAuthorizationStatus) -> PermissionState {
        // One case per answer.
        switch status {
        // Allowed.
        case .authorized: .granted
        // Never asked: the prompt can still be shown.
        case .notDetermined: .unknown
        // Refused or restricted: only System Settings can change it.
        default: .denied
        }
    }
}

/// The Info.plist reasons macOS requires before a privacy prompt. A process that asks without one is
/// ended on the spot, which is why every request checks first (test runners have none).
public enum UsageReason {
    /// The camera's reason key.
    public static let camera = "NSCameraUsageDescription"
    /// The microphone's reason key.
    public static let microphone = "NSMicrophoneUsageDescription"
    /// Speech recognition's reason key.
    public static let speechRecognition = "NSSpeechRecognitionUsageDescription"

    /// Whether this process's Info.plist gives the reason.
    /// - Parameter key: The reason's Info.plist key.
    public static func isDeclared(_ key: String) -> Bool {
        // Present and not empty.
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).map { !$0.isEmpty } ?? false
    }
}
