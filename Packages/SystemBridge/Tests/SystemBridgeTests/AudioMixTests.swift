// CoreAudio provides buffer lists.
import CoreAudio
// Foundation provides sin and UserDefaults.
import Foundation
// Swift Testing.
import Testing

// The module under test.
@testable import SystemBridge

/// The mixer's DSP, sample layouts, clips and doubles. Nothing here taps real audio.
@MainActor
struct AudioMixTests {
    /// A sine wave.
    /// - Parameters:
    ///   - frequency: Hz.
    ///   - rate: Samples per second.
    ///   - count: How many samples.
    static func sine(_ frequency: Double, rate: Double = 48_000, count: Int = 48_000) -> [Float] {
        // Each sample.
        (0..<count).map { Float(sin(2 * Double.pi * frequency * Double($0) / rate)) * 0.25 }
    }

    /// The loudest sample in the second half (after the filter settles).
    /// - Parameter samples: The samples.
    static func peak(_ samples: [Float]) -> Float {
        // The settled half.
        samples.suffix(samples.count / 2).map(abs).max() ?? 0
    }

    /// Runs samples through a processor on one channel.
    /// - Parameters:
    ///   - samples: The input.
    ///   - mix: The mix.
    static func run(_ samples: [Float], _ mix: AudioMix) -> [Float] {
        // A processor.
        var processor = MixProcessor()
        // One channel.
        processor.prepare(channels: 1)
        // The mix at 48 kHz.
        processor.update(mix, sampleRate: 48_000)
        // Each sample.
        return samples.map { processor.process($0, channel: 0) }
    }

    /// Values clamp, flat is exact, and each band moves only its own range.
    @Test func eqBands() {
        // Out-of-range values clamp.
        #expect(
            AudioMix(volume: 2, bass: 20, mid: -30, treble: 5) == AudioMix(volume: 1, bass: 12, mid: -12, treble: 5))
        // A tone.
        let low = Self.sine(60)
        // Flat and full volume changes nothing at all.
        #expect(Self.run(low, .neutral) == low)
        // Half volume halves it.
        #expect(abs(Self.peak(Self.run(low, AudioMix(volume: 0.5))) - Self.peak(low) * 0.5) < 0.001)
        // +12 dB of bass makes 60 Hz about four times louder.
        let boosted = Self.peak(Self.run(low, AudioMix(bass: 12))) / Self.peak(low)
        // Between 3.4 and 4.2.
        #expect(boosted > 3.4 && boosted < 4.2)
        // …and leaves 10 kHz alone.
        let high = Self.sine(10_000)
        // Within 10 %.
        #expect(abs(Self.peak(Self.run(high, AudioMix(bass: 12))) / Self.peak(high) - 1) < 0.1)
        // -12 dB of treble cuts 12 kHz to about a quarter.
        let cut = Self.peak(Self.run(Self.sine(12_000), AudioMix(treble: -12))) / Self.peak(Self.sine(12_000))
        // Between 0.22 and 0.32.
        #expect(cut > 0.22 && cut < 0.32)
        // +12 dB of mid lifts 1 kHz about four times.
        let mid = Self.peak(Self.run(Self.sine(1_000), AudioMix(mid: 12))) / Self.peak(Self.sine(1_000))
        // Between 3.6 and 4.4.
        #expect(mid > 3.6 && mid < 4.4)
    }

    /// Interleaved and per-channel buffers read and write the same samples.
    @Test func sampleLayouts() {
        // Two interleaved frames: L0 R0 L1 R1.
        var interleaved: [Float] = [1, 2, 3, 4]
        // One per channel.
        var left: [Float] = [1, 3]
        // Right.
        var right: [Float] = [2, 4]
        // An interleaved list.
        let one = AudioBufferList.allocate(maximumBuffers: 1)
        // Freed at the end.
        defer { free(one.unsafeMutablePointer) }
        // A per-channel list.
        let two = AudioBufferList.allocate(maximumBuffers: 2)
        // Freed at the end.
        defer { free(two.unsafeMutablePointer) }
        // Point them at the arrays (the arrays outlive the checks below).
        interleaved.withUnsafeMutableBytes { bytes in
            // One stereo buffer.
            one[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
            // Left.
            left.withUnsafeMutableBytes { leftBytes in
                // Right.
                right.withUnsafeMutableBytes { rightBytes in
                    // Left buffer.
                    two[0] = AudioBuffer(
                        mNumberChannels: 1, mDataByteSize: UInt32(leftBytes.count), mData: leftBytes.baseAddress)
                    // Right buffer.
                    two[1] = AudioBuffer(
                        mNumberChannels: 1, mDataByteSize: UInt32(rightBytes.count), mData: rightBytes.baseAddress)
                    // Both layouts.
                    let a = SampleLayout(one)
                    // Per channel.
                    let b = SampleLayout(two)
                    // Same shape.
                    #expect(a.channels == 2 && a.frames == 2 && b.channels == 2 && b.frames == 2)
                    // Same samples.
                    #expect(a.sample(one, frame: 1, channel: 0) == 3 && b.sample(two, frame: 1, channel: 0) == 3)
                    // Right channel.
                    #expect(a.sample(one, frame: 0, channel: 1) == 2 && b.sample(two, frame: 0, channel: 1) == 2)
                    // Writing.
                    b.write(9, to: two, frame: 1, channel: 1)
                    // Landed in the right buffer.
                    #expect(b.sample(two, frame: 1, channel: 1) == 9)
                }
            }
        }
    }

    /// Clips become valid 16-bit mono WAV files.
    @Test func wavFiles() {
        // Three samples at 8 kHz.
        let clip = AudioClip(samples: [0, 1, -1], sampleRate: 8_000)
        // The file.
        let wav = [UInt8](clip.wavData())
        // 44 header bytes plus 6 of samples.
        #expect(wav.count == 50)
        // The magic words.
        #expect(Array(wav[0..<4]) == Array("RIFF".utf8) && Array(wav[8..<12]) == Array("WAVE".utf8))
        // The rate, little-endian.
        #expect(Array(wav[24..<28]) == [0x40, 0x1F, 0, 0])
        // Full scale, little-endian.
        #expect(Array(wav[46..<48]) == [0xFF, 0x7F])
        // Silence is spotted.
        #expect(AudioClip(samples: [0, 0.0001], sampleRate: 1).isSilent && !clip.isSilent)
        // Duration.
        #expect(AudioClip(samples: Array(repeating: 0, count: 100), sampleRate: 50).duration == 2)
    }

    /// The doubles record without tapping anything.
    @Test func doubles() async throws {
        // A process.
        let music = AudioProcess(id: 5, pid: 100, bundleID: "com.example.music", isPlaying: true)
        // The router.
        let router = MemoryAudioRouter()
        // Start a route.
        let route = try router.start(music, outputUID: "speakers", mix: AudioMix(volume: 0.5))
        // Change it.
        route.update(AudioMix(bass: 6))
        // Recorded.
        #expect(router.running.first?.mix == AudioMix(bass: 6))
        // Stop it.
        route.stop()
        // None left.
        #expect(router.running.isEmpty)
        // Access, asked once.
        let access = MemoryAudioCaptureAccess(.notDetermined, answer: true)
        // Allowed.
        #expect(await access.request())
        // Now granted.
        #expect(await access.access() == .granted)
    }

    /// The access bridge honours its kill switch; the process list reads without tapping.
    @Test func realBridgesReadOnly() async {
        // A private defaults suite.
        let suite = "AudioMixTests.\(UUID().uuidString)"
        // Its defaults.
        let defaults = UserDefaults(suiteName: suite)
        // The switch on.
        defaults?.set(true, forKey: AudioCaptureAccessBridge.killSwitch.defaultsKey)
        // A bridge reading it.
        let bridge = AudioCaptureAccessBridge(defaultsSuiteName: suite)
        // Off.
        #expect(await bridge.availability() == .killed)
        // Unknown.
        #expect(await bridge.access() == .unknown)
        // Clean up.
        defaults?.removePersistentDomain(forName: suite)
        // Listing processes only reads; this app is never in it.
        let own = ProcessInfo.processInfo.processIdentifier
        // Read.
        #expect(!CoreAudioProcessList().processes().contains { $0.pid == own })
    }
}
