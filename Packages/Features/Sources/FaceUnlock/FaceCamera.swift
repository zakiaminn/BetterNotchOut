// AVFoundation provides the camera.
import AVFoundation
// NotchKit provides the note that this app uses the camera, and the permission check.
import NotchKit
// QuartzCore provides layers.
import QuartzCore

/// A camera the user can choose.
struct FaceCameraChoice: Identifiable, Equatable, Sendable {
    /// Its ID, which stays the same.
    let id: String
    /// Its name.
    let name: String
}

/// Something that looks at faces.
@MainActor
protocol FaceCamera: AnyObject {
    /// What it sees, for the setup.
    var previewLayer: CALayer? { get }
    /// The cameras there are.
    func choices() -> [FaceCameraChoice]
    /// Turns a camera on.
    /// - Parameters:
    ///   - id: Which one; empty for the best one there is.
    ///   - ratesQuality: Whether to rate how sharp faces are.
    /// - Returns: One sample per frame until `stop()`; nil when there's no camera or no permission.
    func start(id: String, ratesQuality: Bool) async -> AsyncStream<FaceSample>?
    /// Turns it off.
    func stop()
}

/// The Mac's own camera, or one that's plugged in. An iPhone isn't used: it isn't always the user's desk.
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

    /// What it sees.
    var previewLayer: CALayer? { preview }

    /// Creates it. The camera stays off.
    init() {}

    /// All cameras.
    private static func devices() -> [AVCaptureDevice] {
        // Built in, or plugged in.
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified
        ).devices
    }

    /// The cameras there are.
    func choices() -> [FaceCameraChoice] {
        // Names and IDs.
        Self.devices().map { FaceCameraChoice(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The camera to use.
    /// - Parameter id: Which one; empty for the best one there is.
    private static func device(_ id: String) -> AVCaptureDevice? {
        // All that work right now. The built-in one is suspended while the lid is closed.
        let devices = devices().filter { !$0.isSuspended }
        // The chosen one, or the built-in one, or any.
        return devices.first { $0.uniqueID == id } ?? devices.first { $0.deviceType == .builtInWideAngleCamera }
            ?? devices.first
    }

    /// Turns a camera on.
    func start(id: String, ratesQuality: Bool) async -> AsyncStream<FaceSample>? {
        // One at a time.
        stop()
        // Allowed, and there's a camera.
        guard UsageReason.isDeclared(UsageReason.camera),
            AVCaptureDevice.authorizationStatus(for: .video) == .authorized, let device = Self.device(id),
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
        (self.session, self.receiver, self.preview) = (nil, nil, nil)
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
