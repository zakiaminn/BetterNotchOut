import AVFoundation
import AppKit
import NotchKit
import Observation
import SwiftUI

/// The mirror's settings.
enum CameraMirrorSettings {
    /// Flip the picture like a mirror.
    static let mirrored = SettingKey<Bool>("cameraMirror.mirrored", default: true)
    /// "rounded" or "circle".
    static let shape = SettingKey<String>("cameraMirror.shape", default: "rounded")
}

/// A camera the mirror can show. The real one runs only between `start` and `stop`.
@MainActor
protocol MirrorCamera: AnyObject {
    /// The layer showing the picture.
    var previewLayer: CALayer { get }
    /// Turns the camera on; false when there's no camera or it isn't allowed.
    func start() async -> Bool
    /// Turns the camera off.
    func stop()
}

/// The Mac's camera through AVFoundation.
@MainActor
final class SystemMirrorCamera: MirrorCamera {
    /// The capture session, made on first start.
    private var session: AVCaptureSession?
    /// The preview, attached to the session once it exists.
    private let preview = AVCaptureVideoPreviewLayer()
    /// Starting and stopping block, so they run here, in order.
    private let queue = DispatchQueue(label: "betternotchout.camera-mirror")

    /// The layer showing the picture.
    var previewLayer: CALayer { preview }

    /// Creates the camera (nothing runs yet).
    init() {
        // Fill the frame.
        preview.videoGravity = .resizeAspectFill
    }

    /// Turns the camera on.
    func start() async -> Bool {
        // Never ask without the reason in Info.plist (the system would stop the app).
        guard UsageReason.isDeclared(UsageReason.camera),
            // Only once allowed; the tab asks first.
            AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        else { return false }
        // The session, built once.
        let session: AVCaptureSession
        // Already built.
        if let existing = self.session {
            // Reused.
            session = existing
        } else {
            // The front camera, else any.
            guard let device = AVCaptureDevice.default(for: .video),
                let input = try? AVCaptureDeviceInput(device: device)
            else { return false }
            // A new session.
            let fresh = AVCaptureSession()
            // A quality that suits a small preview.
            fresh.sessionPreset = .high
            // The camera feeds it.
            guard fresh.canAddInput(input) else { return false }
            // Connected.
            fresh.addInput(input)
            // Kept.
            self.session = fresh
            // Shown.
            preview.session = fresh
            // Used.
            session = fresh
        }
        // The camera guard doesn't warn about us.
        OwnCameraUse.shared.begin()
        // Started off the main thread (it blocks).
        let box = SessionBox(session: session)
        // In order with stops.
        queue.async { box.session.startRunning() }
        // On.
        return true
    }

    /// Turns the camera off.
    func stop() {
        // Nothing to stop.
        guard let session else { return }
        // Wrapped to cross to the queue.
        let box = SessionBox(session: session)
        // Stopped off the main thread, in order with starts.
        queue.async { box.session.stopRunning() }
        // Somebody else's from now on.
        OwnCameraUse.shared.end()
    }
}

/// Carries a session to the camera queue, which is the only place it's started or stopped.
private struct SessionBox: @unchecked Sendable {
    /// The session.
    let session: AVCaptureSession
}

/// What the tab shows.
@MainActor
@Observable
final class CameraMirrorModel {
    /// Whether the camera is on.
    var isRunning = false
    /// Whether the camera is allowed.
    var permission: PermissionState = .unknown
}

/// A quick look at yourself in the notch; the camera runs only while the tab is showing.
@MainActor
final class CameraMirrorFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "cameraMirror"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Camera Mirror", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Check how you look before a call. The camera is on only while the mirror is open.",
            bundle: .texts)
    }
    /// Opens the mirror.
    static let openShortcut = FeatureShortcut(id, "openMirror")
    /// The tab's identifier.
    static let tabID = "cameraMirror"

    /// The feature's context.
    let context: FeatureContext
    /// The camera.
    let camera: any MirrorCamera
    /// What the tab shows.
    let model = CameraMirrorModel()
    /// Whether the tab is on screen.
    private var isVisible = false
    /// The start under way, so a second show doesn't start twice.
    private var startTask: Task<Void, Never>?

    /// Creates the feature with the real camera.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // The system camera.
        self.init(context: context, camera: SystemMirrorCamera())
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - camera: The camera.
    init(context: FeatureContext, camera: any MirrorCamera) {
        // Keep the context.
        self.context = context
        // Keep the camera.
        self.camera = camera
    }

    /// Adds the tab and the shortcut; the camera stays off.
    func start() async throws {
        // Asked for from the tab.
        context.permissions.register(.camera)
        // Read without prompting.
        model.permission = context.permissions.state(of: .camera)
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Mirror", bundle: .texts), systemImage: "person.crop.square",
                preferredHeight: 210
            ) {
                [model, settings = context.settings, weak self] in
                // The tab's view.
                CameraMirrorView(
                    model: model, settings: settings, layer: self?.camera.previewLayer,
                    onShow: { self?.tabShown() }, onHide: { self?.tabHidden() }, onAllow: { self?.requestAccess() })
            })
        // The shortcut.
        context.onShortcut(Self.openShortcut) { [weak self] in self?.context.openTab(Self.tabID) }
        // Note it.
        context.logger.info("camera mirror started")
    }

    /// Turns the camera off and releases everything.
    func stop() async {
        // Off.
        tabHidden()
        // Tab and shortcut.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("camera mirror stopped")
    }

    /// The tab came on screen: the camera turns on, if allowed.
    func tabShown() {
        // On screen.
        isVisible = true
        // Not twice.
        guard !model.isRunning, startTask == nil else { return }
        // Checked, then started.
        startTask = Task {
            // Whatever happens, the next show may try again.
            defer { startTask = nil }
            // Read the permission again (it may have changed in System Settings).
            await context.permissions.refresh()
            // The answer.
            model.permission = context.permissions.state(of: .camera)
            // Only when allowed and still shown.
            guard model.permission == .granted, isVisible else { return }
            // Started.
            let started = await camera.start()
            // Hidden while starting: straight back off.
            guard isVisible else {
                // Off.
                if started { camera.stop() }
                // Done.
                return
            }
            // On.
            model.isRunning = started
        }
    }

    /// The tab went away: the camera turns off.
    func tabHidden() {
        // Off screen.
        isVisible = false
        // Only if on.
        guard model.isRunning else { return }
        // Off.
        camera.stop()
        // Recorded.
        model.isRunning = false
    }

    /// Asks for the camera, then turns it on if allowed.
    func requestAccess() {
        // Asynchronously.
        Task {
            // The system's prompt, or System Settings.
            await context.permissions.request(.camera)
            // Read again.
            await context.permissions.refresh()
            // Allowed now: start.
            tabShown()
        }
    }
}
