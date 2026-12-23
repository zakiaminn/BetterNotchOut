// NotchKit provides typed settings.
import NotchKit

/// Settings of Face Unlock. None of them is a secret: the password and the face are in the Keychain.
enum FaceUnlockSettings {
    /// Whether the password and the face were stored. The Keychain itself is only read when it's needed.
    static let isSetUp = SettingKey<Bool>("faceUnlock.isSetUp", default: false)
    /// Whether the stored password may be wrong. It's set before each time the password is typed and only
    /// taken back when that unlocked the Mac. While it's set, nothing is typed.
    static let needsPassword = SettingKey<Bool>("faceUnlock.needsPassword", default: false)
    /// How sure a match has to be, from 0 to 1.
    static let strictness = SettingKey<Double>("faceUnlock.strictness", default: 0.4)
    /// The ID of the camera for the setup; empty for the best one there is. The lock screen doesn't go by it.
    static let camera = SettingKey<String>("faceUnlock.camera", default: "")
    /// Whether to look when the display wakes up.
    static let scansOnWake = SettingKey<Bool>("faceUnlock.scansOnWake", default: true)
    /// Whether to look after a single key press.
    static let scansOnKey = SettingKey<Bool>("faceUnlock.scansOnKey", default: true)
    /// How often Touch ID is needed, in days.
    static let authorizationDays = SettingKey<Int>("faceUnlock.authorizationDays", default: 3)
    /// Whether the screen lights up the face in the dark.
    static let screenLight = SettingKey<Bool>("faceUnlock.screenLight", default: true)
}
