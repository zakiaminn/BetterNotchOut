// AVFoundation provides the camera.
import AVFoundation
// CoreAudio provides the names of the ways a device can be attached; cameras use the same ones.
import CoreAudio
// NotchKit provides the note that this app uses the camera, and the permission check.
import NotchKit
// QuartzCore provides layers.
import QuartzCore

/// A camera that may be used.
struct FaceCameraChoice: Equatable, Sendable {
    /// Which one it is.
    let id: FaceCameraID
    /// Its name.
    let name: String

    /// Whether a camera is a real one that's wired to this Mac.
    ///
    /// Cameras made of software and phones aren't: a program or somebody else decides what they show. A
    /// camera says itself how it's attached, so this keeps out the honest ones. macOS asks the user before a
    /// program may add a camera.
    /// - Parameters:
    ///   - transport: How it's attached.
    ///   - isPhone: Whether it's an iPhone or iPad.
    static func isTrusted(transport: UInt32, isPhone: Bool) -> Bool {
        // The ways that need a wire.
        let wires = [
            kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypePCI,
            kAudioDeviceTransportTypeThunderbolt,
        ]
        // One of them.
        return !isPhone && wires.contains(transport)
    }
}

/// Which camera to turn on.
enum FaceCameraWish: Equatable, Sendable {
    /// For the setup: the one the user chose, by its ID, or the best one if that's empty or not there.
    case setup(String)
    /// For the lock screen: the one from the setup, or else the Mac's own. Never any other.
    case scan(FaceCameraID)

    /// The camera that fits.
    /// - Parameter choices: The cameras that work right now.
    func pick(from choices: [FaceCameraChoice]) -> FaceCameraChoice? {
        // The Mac's own, unless the lid is closed.
        let own = choices.first(where: \.id.isOwn)
        // Whatever it's for.
        switch self {
        // The chosen one, or the Mac's own, or any.
        case .setup(let device):
            // If two have the same number, the Mac's own is the real one.
            return own.flatMap { $0.id.device == device ? $0 : nil } ?? choices.first { $0.id.device == device }
                ?? own ?? choices.first
        // The known one, or the Mac's own. A camera with the same number that isn't built in isn't the one.
        case .scan(let id): return choices.first { $0.id == id } ?? own
        }
    }
}

/// Something that looks at faces.
@MainActor
protocol FaceCamera: AnyObject {
    /// What it sees, for the setup.
    var previewLayer: CALayer? { get }
    /// The camera that's on; nil while none is.
    var current: FaceCameraID? { get }
    /// The cameras there are.
    func choices() -> [FaceCameraChoice]
    /// Turns a camera on.
    /// - Parameters:
    ///   - wish: Which one.
    ///   - ratesQuality: Whether to rate how sharp faces are.
    /// - Returns: One sample per frame until `stop()`; nil when there's no camera or no permission.
    func start(_ wish: FaceCameraWish, ratesQuality: Bool) async -> AsyncStream<FaceSample>?
    /// Turns it off.
    func stop()
}

/// The Mac's own camera, or one that's plugged in. Neither an iPhone nor a camera made of software is used.
@MainActor
final class SystemFaceCamera: FaceCamera {
    /// The running session.
    private var session: AVCaptureSession?
    /// Takes the frames.
    private var receiver: FrameReceiver?
    /// What the camera sees.
    private var preview: AVCaptureVideoPreviewLayer?
    /// Where the camera is started and stopped, since both take a while.
    private let queue = DispatchQueue(label: "betternotchout.face-camera")

    /// The camera that's on.
    private(set) var current: FaceCameraID?

    /// What it sees.
    var previewLayer: CALayer? { preview }

    /// Creates it. The camera stays off.
    init() {}

    /// All cameras that may be used.
    private static func devices() -> [AVCaptureDevice] {
        // Built in, or plugged in.
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified
        ).devices.filter { device in
            // Real ones.
            FaceCameraChoice.isTrusted(
                transport: UInt32(bitPattern: device.transportType), isPhone: device.isContinuityCamera)
        }
    }

    /// Describes a camera.
    /// - Parameter device: The camera.
    private static func choice(_ device: AVCaptureDevice) -> FaceCameraChoice {
        // Built into this Mac, by its type and by how it's attached.
        let isOwn =
            device.deviceType == .builtInWideAngleCamera
            && UInt32(bitPattern: device.transportType) == kAudioDeviceTransportTypeBuiltIn
        // Its names.
        return FaceCameraChoice(
            id: FaceCameraID(device: device.uniqueID, model: device.modelID, isOwn: isOwn), name: device.localizedName)
    }

    /// The cameras there are.
    func choices() -> [FaceCameraChoice] {
        // Described.
        Self.devices().map(Self.choice)
    }

    /// The camera to use.
    /// - Parameter wish: Which one.
    private static func device(_ wish: FaceCameraWish) -> AVCaptureDevice? {
        // All that work right now. The built-in one is suspended while the lid is closed.
        let devices = devices().filter { !$0.isSuspended }
        // The one that fits.
        guard let choice = wish.pick(from: devices.map(Self.choice)) else { return nil }
        // Found again, by everything that's known about it and not only by its number.
        return devices.first { Self.choice($0).id == choice.id }
    }

    /// Turns a camera on.
    func start(_ wish: FaceCameraWish, ratesQuality: Bool) async -> AsyncStream<FaceSample>? {
        // One at a time.
        stop()
        // Allowed, and there's a camera.
        guard UsageReason.isDeclared(UsageReason.camera),
            AVCaptureDevice.authorizationStatus(for: .video) == .authorized, let device = Self.device(wish),
            let input = try? AVCaptureDeviceInput(device: device)
        else { return nil }
        // A new session.
        let session = AVCaptureSession()
        // Large enough for a face at arm's length, and no larger.
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        // The frames.
        let output = AVCaptureVideoDataOutput()
        // A slow Mac skips frames instead of falling behind.
        output.alwaysDiscardsLateVideoFrames = true
        // With brightness as a plane of its own.
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        // Both fit.
        guard session.canAddInput(input), session.canAddOutput(output) else { return nil }
        // The camera.
        session.addInput(input)
        // The frames.
        session.addOutput(output)
        // The stream of samples; a few may wait while the main thread is busy.
        let (stream, continuation) = AsyncStream.makeStream(of: FaceSample.self, bufferingPolicy: .bufferingNewest(8))
        // Looks at each frame.
        let receiver = FrameReceiver(continuation: continuation, ratesQuality: ratesQuality)
        // On a queue of its own.
        output.setSampleBufferDelegate(receiver, queue: receiver.queue)
        // What the camera sees.
        let preview = AVCaptureVideoPreviewLayer(session: session)
        // Filling the round window.
        preview.videoGravity = .resizeAspectFill
        // Kept until `stop()`.
        (self.session, self.receiver, self.preview) = (session, receiver, preview)
        // Which one it is.
        current = Self.choice(device).id
        // Camera Guard should know it's us.
        OwnCameraUse.shared.begin()
        // Off the main thread.
        let box = FaceSessionBox(session: session)
        // On.
        queue.async { box.session.startRunning() }
        // The samples.
        return stream
    }

    /// Turns it off.
    func stop() {
        // It's on.
        guard let session else { return }
        // No more samples.
        receiver?.finish()
        // Off the main thread.
        let box = FaceSessionBox(session: session)
        // Off.
        queue.async { box.session.stopRunning() }
        // Forgotten.
        (self.session, self.receiver, self.preview, current) = (nil, nil, nil, nil)
        // Not us any more.
        OwnCameraUse.shared.end()
    }
}

/// Carries a session to the queue that starts and stops it. Sessions may be started and stopped anywhere.
private struct FaceSessionBox: @unchecked Sendable {
    /// The session.
    let session: AVCaptureSession
}

/// Gets the camera's frames, takes the numbers from each one and lets the picture go.
private final class FrameReceiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Where the frames arrive. Everything below is only used there.
    let queue = DispatchQueue(label: "betternotchout.face-frames", qos: .userInitiated)
    /// Where the samples go.
    private let continuation: AsyncStream<FaceSample>.Continuation
    /// Looks at the pictures.
    private var analyzer: FaceAnalyzer

    /// Creates it.
    /// - Parameters:
    ///   - continuation: Where the samples go.
    ///   - ratesQuality: Whether to rate how sharp faces are.
    init(continuation: AsyncStream<FaceSample>.Continuation, ratesQuality: Bool) {
        // Kept.
        self.continuation = continuation
        // Ready.
        analyzer = FaceAnalyzer(ratesQuality: ratesQuality)
    }

    /// No more samples. Frames that are still on their way go nowhere.
    func finish() {
        // Ended.
        continuation.finish()
    }

    /// One frame arrived.
    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        // Vision leaves things behind that should go right away.
        autoreleasepool {
            // The picture.
            guard let frame = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            // When it was taken.
            let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            // The numbers, and nothing else.
            continuation.yield(analyzer.sample(frame, at: time))
        }
    }
}
