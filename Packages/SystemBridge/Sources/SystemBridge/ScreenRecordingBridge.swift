import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

/// What a recording includes.
public struct ScreenRecordingOptions: Equatable, Sendable {
    /// Frames per second.
    public var frameRate: Int
    /// Whether the pointer is drawn.
    public var showsCursor: Bool
    /// Whether clicks are drawn (macOS 15 and later).
    public var showsClicks: Bool
    /// Whether what the Mac plays is recorded (this app's own sounds left out).
    public var systemAudio: Bool
    /// Whether the microphone is recorded (macOS 15 and later).
    public var microphone: Bool

    /// Creates options.
    /// - Parameters:
    ///   - frameRate: Frames per second.
    ///   - showsCursor: Draw the pointer.
    ///   - showsClicks: Draw clicks.
    ///   - systemAudio: Record what the Mac plays.
    ///   - microphone: Record the microphone.
    public init(
        frameRate: Int = 60, showsCursor: Bool = true, showsClicks: Bool = false, systemAudio: Bool = false,
        microphone: Bool = false
    ) {
        // Keep each.
        self.frameRate = frameRate
        // Keep.
        self.showsCursor = showsCursor
        // Keep.
        self.showsClicks = showsClicks
        // Keep.
        self.systemAudio = systemAudio
        // Keep.
        self.microphone = microphone
    }

    /// Whether this Mac can record the microphone and clicks through ScreenCaptureKit.
    public static var supportsMicrophoneAndClicks: Bool {
        // macOS 15 added both.
        if #available(macOS 15.0, *) { return true }
        // Not before.
        return false
    }
}

/// Records the screen into a movie file.
public protocol ScreenRecording: AnyObject, Sendable {
    /// Whether Screen Recording is allowed. Never prompts.
    func isAllowed() -> Bool
    /// Starts recording an area of a display.
    /// - Parameters:
    ///   - area: The area in global top-left points (a whole display's frame records all of it).
    ///   - options: What to include.
    ///   - file: Where to write the movie.
    func start(area: CGRect, options: ScreenRecordingOptions, file: URL) async throws
    /// Stops and finishes the movie.
    /// - Returns: The movie file.
    func stop() async throws -> URL
}

/// Writes video and audio samples into a QuickTime movie (H.264 video, AAC audio). Samples must arrive on
/// one queue, and `finish` is called only after the last one.
public final class RecordingWriter: @unchecked Sendable {
    /// The file being written.
    public let url: URL
    /// The writer.
    private let writer: AVAssetWriter
    /// The video track.
    private let video: AVAssetWriterInput
    /// The system audio track, if any.
    private let audio: AVAssetWriterInput?
    /// The microphone track, if any.
    private let microphone: AVAssetWriterInput?
    /// Whether the session has started (on the first video frame).
    private var started = false
    /// Frames written.
    public private(set) var frames = 0

    /// Creates a writer.
    /// - Parameters:
    ///   - url: The movie file (replaced if it exists).
    ///   - width: Video width in pixels.
    ///   - height: Video height in pixels.
    ///   - frameRate: The expected frame rate.
    ///   - audio: Add a track for what the Mac plays.
    ///   - microphone: Add a track for the microphone.
    public init(url: URL, width: Int, height: Int, frameRate: Int, audio: Bool, microphone: Bool) throws {
        // Start fresh.
        try? FileManager.default.removeItem(at: url)
        // Keep the file.
        self.url = url
        // A QuickTime movie.
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // H.264 plays everywhere; even sizes are required.
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width - width % 2,
            AVVideoHeightKey: height - height % 2,
            AVVideoCompressionPropertiesKey: [
                // About 6 bits a pixel each second keeps text sharp.
                AVVideoAverageBitRateKey: max(2_000_000, width * height * 6),
                // The rate frames arrive at.
                AVVideoExpectedSourceFrameRateKey: frameRate,
                // A keyframe a second, so seeking is quick.
                AVVideoMaxKeyFrameIntervalKey: frameRate,
            ],
        ]
        // The video track.
        video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        // Frames come live and can't wait.
        video.expectsMediaDataInRealTime = true
        // Add it.
        writer.add(video)
        // AAC stereo at 48 kHz.
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 160_000,
        ]
        // The system audio track, when asked.
        self.audio = audio ? AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings) : nil
        // The microphone track, when asked.
        self.microphone = microphone ? AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings) : nil
        // Each audio track.
        for input in [self.audio, self.microphone].compactMap({ $0 }) {
            // Live.
            input.expectsMediaDataInRealTime = true
            // Added.
            writer.add(input)
        }
    }

    /// Adds a video frame; the first one starts the movie's clock.
    /// - Parameter sample: The frame.
    public func appendVideo(_ sample: CMSampleBuffer) {
        // Starts on the first frame.
        if !started {
            // Open the file.
            guard writer.startWriting() else { return }
            // The movie starts at this frame's time.
            writer.startSession(atSourceTime: sample.presentationTimeStamp)
            // Started.
            started = true
        }
        // Dropped if the encoder is behind, as live capture must.
        guard video.isReadyForMoreMediaData, video.append(sample) else { return }
        // Counted.
        frames += 1
    }

    /// Adds system audio.
    /// - Parameter sample: The audio.
    public func appendAudio(_ sample: CMSampleBuffer) {
        // Only once the movie has started, and only with a track for it.
        guard started, let audio, audio.isReadyForMoreMediaData else { return }
        // Added.
        audio.append(sample)
    }

    /// Adds microphone audio.
    /// - Parameter sample: The audio.
    public func appendMicrophone(_ sample: CMSampleBuffer) {
        // Only once the movie has started, and only with a track for it.
        guard started, let microphone, microphone.isReadyForMoreMediaData else { return }
        // Added.
        microphone.append(sample)
    }

    /// Finishes the movie.
    /// - Returns: Whether a playable movie was written.
    public func finish() async -> Bool {
        // Nothing was recorded.
        guard started else { return false }
        // No more video.
        video.markAsFinished()
        // No more audio.
        audio?.markAsFinished()
        // No more microphone.
        microphone?.markAsFinished()
        // Write the index and close the file.
        await writer.finishWriting()
        // Written in full.
        return writer.status == .completed
    }
}

/// Why a recording failed.
public enum ScreenRecordingError: Error, Equatable, Sendable {
    /// Screen Recording isn't allowed.
    case notAllowed
    /// The area isn't on a display.
    case noDisplay
    /// Already recording, or not recording when stopping.
    case wrongState
    /// Nothing was written (stopped before the first frame).
    case empty
    /// ScreenCaptureKit or the writer failed.
    case failed(String)
}

/// The real recorder, built on a ScreenCaptureKit stream.
public final class ScreenCaptureKitRecorder: NSObject, ScreenRecording, SCStreamOutput, SCStreamDelegate,
    @unchecked Sendable
{
    /// Every sample arrives here, in order, and the writer is only touched here.
    private let queue = DispatchQueue(label: "betternotchout.screen-recording")
    /// The stream while recording.
    private var stream: SCStream?
    /// The writer while recording.
    private var writer: RecordingWriter?
    /// A stream error, reported at stop; read and written only on `queue`.
    private var streamError: String?

    /// Creates the recorder.
    override public init() {
        // Nothing to set up until a recording starts.
        super.init()
    }

    /// Whether Screen Recording is allowed. Never prompts.
    public func isAllowed() -> Bool {
        // The system's cached answer for this process.
        CGPreflightScreenCaptureAccess()
    }

    /// Starts recording.
    /// - Parameters:
    ///   - area: The area in global top-left points.
    ///   - options: What to include.
    ///   - file: Where to write the movie.
    public func start(area: CGRect, options: ScreenRecordingOptions, file: URL) async throws {
        // One at a time.
        guard stream == nil else { throw ScreenRecordingError.wrongState }
        // ScreenCaptureKit would prompt; the feature asks through its own flow instead.
        guard isAllowed() else { throw ScreenRecordingError.notAllowed }
        // What's on screen.
        let content: SCShareableContent
        // Errors become ours.
        do {
            // On-screen content.
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            // Usually permission turned off since the check.
            throw ScreenRecordingError.failed(error.localizedDescription)
        }
        // The display for the area.
        guard let display = ScreenCaptureKitCapturer.display(for: area, in: content.displays.map { ($0, $0.frame) })
        else { throw ScreenRecordingError.noDisplay }
        // The part on that display.
        let clipped = area.intersection(display.frame).integral
        // Something left.
        guard !clipped.isNull, clipped.width >= 2, clipped.height >= 2 else { throw ScreenRecordingError.noDisplay }
        // This app's windows (the island and its timer) stay out of the movie.
        let own = content.applications.filter { $0.processID == getpid() }
        // The display without them.
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        // Pixels per point there.
        let scale = ScreenCaptureKitCapturer.scale(of: display.displayID)
        // Full-resolution even sizes.
        let width = Int((clipped.width * scale).rounded()) & ~1
        // Even.
        let height = Int((clipped.height * scale).rounded()) & ~1
        // How to record.
        let configuration = SCStreamConfiguration()
        // The area on the display.
        configuration.sourceRect = clipped.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        // Its pixel width.
        configuration.width = width
        // Its pixel height.
        configuration.height = height
        // At most this many frames a second (none when nothing changes).
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, options.frameRate)))
        // BGRA frames for the encoder.
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        // Enough frames in flight to absorb a slow moment.
        configuration.queueDepth = 6
        // The pointer, as chosen.
        configuration.showsCursor = options.showsCursor
        // What the Mac plays, as chosen.
        configuration.capturesAudio = options.systemAudio
        // Never this app's own sounds.
        configuration.excludesCurrentProcessAudio = true
        // 48 kHz.
        configuration.sampleRate = 48_000
        // Stereo.
        configuration.channelCount = 2
        // Clicks and the microphone need macOS 15.
        if #available(macOS 15.0, *) {
            // Clicks, as chosen.
            configuration.showMouseClicks = options.showsClicks
            // The microphone, as chosen.
            configuration.captureMicrophone = options.microphone
        }
        // The movie.
        let writer: RecordingWriter
        // Errors become ours.
        do {
            // Tracks for what's recorded.
            writer = try RecordingWriter(
                url: file, width: width, height: height, frameRate: options.frameRate, audio: options.systemAudio,
                microphone: options.microphone && ScreenRecordingOptions.supportsMicrophoneAndClicks)
        } catch {
            // The file couldn't be made.
            throw ScreenRecordingError.failed(error.localizedDescription)
        }
        // The stream.
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        // Errors become ours.
        do {
            // Frames.
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            // System audio.
            if options.systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
            // The microphone.
            if #available(macOS 15.0, *), options.microphone {
                // Its own output.
                try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
            }
            // The writer, set before frames can arrive.
            queue.sync { self.writer = writer }
            // Kept.
            self.stream = stream
            // No error yet.
            queue.sync { streamError = nil }
            // Go.
            try await stream.startCapture()
        } catch {
            // Not recording.
            self.stream = nil
            // No writer.
            queue.sync { self.writer = nil }
            // Say why.
            throw ScreenRecordingError.failed(error.localizedDescription)
        }
    }

    /// Stops and finishes the movie.
    public func stop() async throws -> URL {
        // Recording.
        guard let stream else { throw ScreenRecordingError.wrongState }
        // Not anymore.
        self.stream = nil
        // Stop the frames (an error here still leaves what was written).
        try? await stream.stopCapture()
        // The writer and any stream error, taken on the recording queue (no samples arrive after the stop).
        let (writer, streamError) = queue.sync { () -> (RecordingWriter?, String?) in
            // Taken.
            defer { self.writer = nil }
            // Both.
            return (self.writer, self.streamError)
        }
        // Nothing was set up.
        guard let writer else { throw ScreenRecordingError.wrongState }
        // Close the file.
        let finished = await writer.finish()
        // Nothing usable was written.
        guard finished, writer.frames > 0 else {
            // No half file left behind.
            try? FileManager.default.removeItem(at: writer.url)
            // Say why.
            throw streamError.map(ScreenRecordingError.failed) ?? ScreenRecordingError.empty
        }
        // The movie.
        return writer.url
    }

    /// Receives a frame or audio from the stream, on the recording queue.
    /// - Parameters:
    ///   - stream: The stream.
    ///   - sampleBuffer: The sample.
    ///   - type: Frames, audio or microphone.
    public func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType
    ) {
        // Each kind.
        switch type {
        // A frame, written only when it carries a new picture.
        case .screen:
            // Complete frames only (idle ones have no picture).
            guard Self.isCompleteFrame(sampleBuffer) else { return }
            // Written.
            writer?.appendVideo(sampleBuffer)
        // What the Mac plays.
        case .audio:
            // Written.
            writer?.appendAudio(sampleBuffer)
        // The microphone and anything newer.
        default:
            // The microphone (macOS 15).
            if #available(macOS 15.0, *), type == .microphone { writer?.appendMicrophone(sampleBuffer) }
        }
    }

    /// Remembers a stream failure for `stop`.
    /// - Parameters:
    ///   - stream: The stream.
    ///   - error: What went wrong.
    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        // Kept for the report, on the recording queue.
        queue.async { self.streamError = error.localizedDescription }
    }

    /// Whether a frame from the stream carries a new picture.
    /// - Parameter sample: The frame.
    static func isCompleteFrame(_ sample: CMSampleBuffer) -> Bool {
        // The frame's info.
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
        else { return false }
        // Complete frames have a picture.
        return status == .complete
    }
}

/// A recorder for tests: writes nothing to the screen, just records calls and writes an empty file.
public final class MemoryScreenRecorder: ScreenRecording, @unchecked Sendable {
    /// Whether Screen Recording counts as granted.
    public var allowed: Bool
    /// Areas started, in order.
    public private(set) var started: [(CGRect, ScreenRecordingOptions)] = []
    /// The file while recording.
    private var file: URL?

    /// Creates the recorder.
    /// - Parameter allowed: Whether Screen Recording counts as granted.
    public init(allowed: Bool = true) {
        // Keep it.
        self.allowed = allowed
    }

    /// Whether Screen Recording counts as granted.
    public func isAllowed() -> Bool {
        // As set.
        allowed
    }

    /// Records the call.
    /// - Parameters:
    ///   - area: The area.
    ///   - options: The options.
    ///   - file: The movie file.
    public func start(area: CGRect, options: ScreenRecordingOptions, file: URL) async throws {
        // Refused like the real one.
        guard allowed else { throw ScreenRecordingError.notAllowed }
        // One at a time.
        guard self.file == nil else { throw ScreenRecordingError.wrongState }
        // Logged.
        started.append((area, options))
        // Kept.
        self.file = file
    }

    /// Writes a small placeholder movie file and returns it.
    public func stop() async throws -> URL {
        // Recording.
        guard let file else { throw ScreenRecordingError.wrongState }
        // Not anymore.
        self.file = nil
        // A placeholder.
        try Data("movie".utf8).write(to: file)
        // It.
        return file
    }
}
