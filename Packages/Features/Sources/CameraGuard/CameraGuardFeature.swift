// NotchKit provides the Feature protocol, popups and status icons.
import NotchKit
// NotchUI provides colors.
import NotchUI
// SwiftUI provides the settings rows.
import SwiftUI
// SystemBridge says which cameras and microphones are in use.
import SystemBridge

/// The settings for the camera guard (NOTI-06).
enum CameraGuardSettings {
    /// Say when a camera turns on.
    static let warns = SettingKey<Bool>("cameraGuard.warns", default: true)
    /// A green camera beside the notch while one is on.
    static let showsCamera = SettingKey<Bool>("cameraGuard.showsCamera", default: true)
    /// An orange microphone beside the notch while an app records.
    static let showsMicrophone = SettingKey<Bool>("cameraGuard.showsMicrophone", default: false)
}

/// What the camera guard needs from the outside world.
struct CameraGuardEnvironment {
    /// The cameras.
    var cameras: any CameraUseWatching
    /// Which apps record.
    var microphones: any MicrophoneUseWatching
    /// Whether this app uses the camera itself.
    var ownCamera: OwnCameraUse
    /// The app in front, by name.
    var frontmost: @MainActor () -> String?
    /// How long a camera has to be on before it counts, and off before it doesn't.
    var settling: Duration

    /// The real world.
    @MainActor static var live: CameraGuardEnvironment {
        // Real everything.
        CameraGuardEnvironment(
            cameras: CoreMediaCameraUse(), microphones: CoreAudioMicrophoneUse(), ownCamera: .shared,
            frontmost: { OtherApp.frontmost()?.name }, settling: .milliseconds(500))
    }
}

/// Says when any app turns a camera on, and shows a green camera and an orange microphone beside
/// the notch while they're in use (NOTI-06).
@MainActor
final class CameraGuardFeature: Feature {
    /// Stable key; also names its settings (`cameraGuard.*`).
    static let id: FeatureID = "cameraGuard"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Camera Guard", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Says when an app turns on the camera or the microphone.", bundle: .texts)
    }
    /// The camera icon.
    static let cameraID = "cameraGuard.camera"
    /// The microphone icon.
    static let microphoneID = "cameraGuard.microphone"
    /// Green, like the camera's own light.
    static let green = RGBAColor(red: 0.2, green: 0.78, blue: 0.35)
    /// Orange, like macOS's dot.
    static let orange = RGBAColor(red: 1, green: 0.58, blue: 0)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The outside world.
    private let environment: CameraGuardEnvironment
    /// The icons shown, by ID.
    private var icons: [String: ResourceLedger.Token] = [:]
    /// The cameras other apps use, once that's steady.
    private lazy var cameras = SteadySignal<[String]>([]) { [weak self] in self?.camerasChanged($0) }
    /// The apps that record, once that's steady.
    private lazy var recorders = SteadySignal<[String]>([]) { [weak self] _ in self?.updateIcons() }
    /// The cameras known to be on; only another one is news.
    private var known: Set<String> = []

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // Real everything.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: CameraGuardEnvironment) {
        // Kept.
        self.context = context
        // Kept.
        self.environment = environment
    }

    /// Follows cameras and microphones.
    func start() async throws {
        // Every camera.
        let cameraUse = environment.cameras.observe { [weak self] in self?.checkCameras() }
        // Released with the feature.
        context.resources.track(.observer) { cameraUse.cancel() }
        // Ours doesn't count.
        context.resources.own(environment.ownCamera.observe { [weak self] in self?.checkCameras() })
        // Every recording app.
        let microphoneUse = environment.microphones.observe { [weak self] in self?.checkMicrophones() }
        // Released with the feature.
        context.resources.track(.observer) { microphoneUse.cancel() }
        // Each icon can be turned off.
        for key in [CameraGuardSettings.showsCamera, CameraGuardSettings.showsMicrophone] {
            // At once.
            context.onSettingChange(key) { [weak self] _ in self?.updateIcons() }
        }
        // One that's on already is no news, but it shows.
        let inUse = environment.ownCamera.isInUse ? [] : environment.cameras.camerasInUse()
        // Known.
        known = Set(inUse)
        // Steady as it is.
        cameras.reset(to: inUse)
        // The same.
        recorders.reset(to: names())
        // Shown.
        updateIcons()
        // Noted.
        context.logger.info("camera guard started")
    }

    /// Takes the icons down.
    func stop() async {
        // Nothing is waited for.
        cameras.reset(to: [])
        // The same.
        recorders.reset(to: [])
        // Nothing is followed, and no icons are left.
        context.resources.releaseAll()
        // Forgotten.
        icons = [:]
        // Forgotten.
        known = []
        // Noted.
        context.logger.info("camera guard stopped")
    }

    /// The names of the recording apps.
    private func names() -> [String] {
        // By name, or by bundle ID when there's none.
        environment.microphones.users().map { $0.name.isEmpty ? $0.bundleID : $0.name }
    }

    /// Looks at the cameras.
    private func checkCameras() {
        // While ours is on, nothing can be told about others: as it was, until ours is off.
        guard !environment.ownCamera.isInUse else { return }
        // Steady after a moment: apps switch a camera on and off while they look for the best one.
        cameras.set(environment.cameras.camerasInUse(), after: environment.settling)
    }

    /// Looks at the microphones.
    private func checkMicrophones() {
        // The same.
        recorders.set(names(), after: environment.settling)
    }

    /// Cameras turned on or off.
    /// - Parameter inUse: The ones that are on.
    private func camerasChanged(_ inUse: [String]) {
        // The ones that weren't.
        let new = inUse.filter { !known.contains($0) }
        // Known from now on; one that's off may be news again.
        known = Set(inUse)
        // The icon.
        updateIcons()
        // Said, if wanted.
        guard let camera = new.first, context.settings[CameraGuardSettings.warns] else { return }
        // Which one, and who may have done it.
        let title =
            environment.frontmost().map { app in
                // The app in front is the best guess, and said as one.
                String(localized: "\(camera) turned on · \(app) is in front", bundle: .texts)
            } ?? String(localized: "\(camera) turned on", bundle: .texts)
        // Over everything, also during a Focus.
        context.showPopup(IslandPopup(systemImage: "video.fill", title: title, duration: 5, alert: .camera))
        // Noted, without the app.
        context.logger.info("camera turned on")
    }

    /// Shows the icons for what's in use.
    private func updateIcons() {
        // The camera.
        set(
            Self.cameraID,
            to: cameras.value.isEmpty || !context.settings[CameraGuardSettings.showsCamera]
                ? nil
                : IslandStatusItem(
                    id: Self.cameraID, systemImage: "video.fill", tint: Self.green, side: .trailing, priority: 20,
                    accessibilityLabel: String(localized: "The camera is on", bundle: .texts)))
        // The microphone.
        set(
            Self.microphoneID,
            to: recorders.value.isEmpty || !context.settings[CameraGuardSettings.showsMicrophone]
                ? nil
                : IslandStatusItem(
                    id: Self.microphoneID, systemImage: "mic.fill", tint: Self.orange, side: .leading, priority: 20,
                    accessibilityLabel: String(
                        localized: "\(recorders.value.joined(separator: ", ")) uses the microphone", bundle: .texts)))
    }

    /// Shows, changes or removes an icon.
    /// - Parameters:
    ///   - id: The icon.
    ///   - item: What it looks like, or nil for none.
    private func set(_ id: String, to item: IslandStatusItem?) {
        // Changed or taken down.
        switch (icons[id], item) {
        // New.
        case (nil, .some(let item)): icons[id] = context.showStatus(item)
        // Different words.
        case (.some, .some(let item)): context.updateStatus(item)
        // Gone.
        case (.some(let token), nil):
            // Off the island.
            context.resources.release(token)
            // Forgotten.
            icons[id] = nil
        // Nothing before or after.
        case (nil, nil): break
        }
    }

    /// The page: the warning and the two icons.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The heading.
        let showing = String(localized: "When something is on", bundle: .texts)
        // One toggle row.
        func toggle(_ id: String, _ key: SettingKey<Bool>, _ title: String, _ detail: String) -> SettingsRow {
            // The row.
            SettingsRow(
                id: id, title: title, section: showing, keywords: ["camera", "microphone", "privacy", "indicator"]
            ) { SettingToggleRow(settings: context.settings, key: key, title: title, detail: detail) }
        }
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "web.camera",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The popup.
                toggle(
                    "warns", CameraGuardSettings.warns,
                    String(localized: "Say when a camera turns on", bundle: .texts),
                    String(
                        localized: "macOS doesn't tell which app did it, so the popup names the one in front.",
                        bundle: .texts)),
                // The green icon.
                toggle(
                    "camera", CameraGuardSettings.showsCamera,
                    String(localized: "Green camera beside the notch", bundle: .texts),
                    String(localized: "For as long as any app uses a camera.", bundle: .texts)),
                // The orange icon.
                toggle(
                    "microphone", CameraGuardSettings.showsMicrophone,
                    String(localized: "Orange microphone beside the notch", bundle: .texts),
                    String(
                        localized: "For as long as any app records. Needs macOS 14.4 or later.", bundle: .texts)),
            ])
    }
}
