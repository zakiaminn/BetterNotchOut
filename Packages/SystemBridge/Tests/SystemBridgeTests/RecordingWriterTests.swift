import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing

@testable import SystemBridge

/// The movie writer makes files QuickTime can play.
@Suite("Recording writer")
struct RecordingWriterTests {
    /// Thirty frames at 30 a second make a one-second H.264 movie.
    @Test func writesAPlayableMovie() async throws {
        // A fresh file.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        // A small writer with no audio.
        let writer = try RecordingWriter(
            url: url, width: 64, height: 48, frameRate: 30, audio: false, microphone: false)
        // Thirty frames.
        for index in 0..<30 {
            // A frame at index / 30 seconds.
            let sample = try #require(
                Self.frame(
                    width: 64, height: 48, gray: UInt8(index * 8),
                    time: CMTime(value: CMTimeValue(index), timescale: 30)))
            // Written.
            writer.appendVideo(sample)
            // Real-time inputs need a moment between frames.
            try await Task.sleep(for: .milliseconds(5))
        }
        // Closed.
        #expect(await writer.finish())
        // Every frame made it.
        #expect(writer.frames == 30)
        // Opened as a movie.
        let asset = AVURLAsset(url: url)
        // Its video track.
        let tracks = try await asset.loadTracks(withMediaType: .video)
        // One.
        #expect(tracks.count == 1)
        // Its length: 29 frame gaps, close to a second.
        let duration = try await asset.load(.duration).seconds
        // Within a frame.
        #expect(duration > 0.9 && duration < 1.05)
        // H.264.
        let formats = try await tracks[0].load(.formatDescriptions)
        // The codec.
        #expect(formats.first.map(CMFormatDescriptionGetMediaSubType) == kCMVideoCodecType_H264)
        // Cleaned up.
        try? FileManager.default.removeItem(at: url)
    }

    /// Stopping before any frame leaves no movie.
    @Test func emptyRecording() async throws {
        // A fresh file.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        // A writer.
        let writer = try RecordingWriter(url: url, width: 64, height: 48, frameRate: 30, audio: true, microphone: false)
        // Nothing written.
        #expect(await writer.finish() == false)
    }

    /// A solid gray BGRA frame as a sample with a time.
    /// - Parameters:
    ///   - width: Pixels across.
    ///   - height: Rows.
    ///   - gray: The gray level.
    ///   - time: Its presentation time.
    static func frame(width: Int, height: Int, gray: UInt8, time: CMTime) -> CMSampleBuffer? {
        // A pixel buffer.
        var buffer: CVPixelBuffer?
        // BGRA.
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        // Made.
        guard let buffer else { return nil }
        // Writable.
        CVPixelBufferLockBaseAddress(buffer, [])
        // Filled with the gray.
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, Int32(gray), CVPixelBufferGetDataSize(buffer))
        }
        // Done writing.
        CVPixelBufferUnlockBaseAddress(buffer, [])
        // Its format.
        var format: CMVideoFormatDescription?
        // Described.
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
        // Made.
        guard let format else { return nil }
        // One frame long at 30 a second.
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        // The sample.
        var sample: CMSampleBuffer?
        // Wrapped.
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sample)
        // It.
        return sample
    }
}
