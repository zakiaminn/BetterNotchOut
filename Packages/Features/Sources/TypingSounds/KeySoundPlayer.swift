// AVFoundation provides the audio engine, player nodes and files.
import AVFoundation
// Foundation provides URL.
import Foundation
// NotchKit provides DeadlineAlarm.
import NotchKit

/// Something that plays key sounds; the feature talks to this so tests can count clicks.
@MainActor
protocol KeyClicking: AnyObject {
    /// The volume, 0 to 1.
    var volume: Double { get set }
    /// The preset.
    var preset: KeySoundPreset { get set }
    /// The user's own sound, used by `.custom`.
    var customFile: URL? { get set }
    /// Plays one key's sound.
    /// - Parameter kind: The kind of key pressed.
    func play(_ kind: KeyKind)
    /// Stops and releases the audio engine.
    func tearDown()
}

/// Plays key sounds (TIME-12) through a small pool of player nodes, so fast typing overlaps
/// naturally. The engine starts on the first key and stops after a short quiet spell, so idle
/// typing sounds hold no audio device.
@MainActor
final class KeySoundPlayer: KeyClicking {
    /// How long without keys before the engine stops.
    static let idleTimeout: Duration = .seconds(15)
    /// Player nodes in the pool.
    static let poolSize = 6
    /// The longest custom file used, in seconds (a click, not a song).
    nonisolated static let customFileLimit = 2.0

    /// The volume, 0 to 1; applied live.
    var volume: Double = 0.4 {
        // Apply to the running mixer.
        didSet { engine?.mainMixerNode.outputVolume = Float(min(1, max(0, volume))) }
    }
    /// The preset; changing it drops the rendered sounds.
    var preset: KeySoundPreset = .tactile {
        // Rebuild on the next key.
        didSet { if preset != oldValue { tearDown() } }
    }
    /// The user's own sound, used by `.custom`.
    var customFile: URL? {
        // Rebuild on the next key.
        didSet { if customFile != oldValue { tearDown() } }
    }

    /// The engine, while it runs.
    private var engine: AVAudioEngine?
    /// The pool of nodes, while the engine runs.
    private var nodes: [AVAudioPlayerNode] = []
    /// The node that plays next.
    private var nextNode = 0
    /// Rendered sounds per kind of key (several variants each).
    private var sounds: [KeyKind: [AVAudioPCMBuffer]] = [:]
    /// Counts presses, to rotate variants.
    private var pressCount = 0
    /// When the last key played.
    private var lastPress = ContinuousClock.now
    /// Stops the engine after a quiet spell.
    private let idleAlarm = DeadlineAlarm()

    /// Creates a silent player.
    init() {}

    /// Whether the engine runs (for tests and logs).
    var isEngineRunning: Bool {
        // Exists and runs.
        engine?.isRunning ?? false
    }

    /// Plays one key's sound, starting the engine if needed.
    /// - Parameter kind: The kind of key pressed.
    func play(_ kind: KeyKind) {
        // Build the engine when it isn't running.
        if engine == nil { buildEngine() }
        // Nothing to play through (no output device or no sound).
        guard let engine, engine.isRunning, !nodes.isEmpty else { return }
        // The variants for this key, falling back to normal keys.
        guard let variants = sounds[kind] ?? sounds[.normal], !variants.isEmpty else { return }
        // Rotate variants with a little irregularity so repeats don't sound mechanical.
        let buffer = variants[(pressCount &* 7 &+ pressCount / 3) % variants.count]
        // Count the press.
        pressCount &+= 1
        // The next node in the pool.
        let node = nodes[nextNode]
        // Move along.
        nextNode = (nextNode + 1) % nodes.count
        // A slightly different loudness each time.
        node.volume = Float.random(in: 0.85...1)
        // Replace whatever that node still plays (it's poolSize keys old).
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        // Make sure it runs.
        if !node.isPlaying { node.play() }
        // Remember the time.
        lastPress = .now
        // Watch for the quiet spell.
        armIdleStop()
    }

    /// Stops the engine and drops the rendered sounds.
    func tearDown() {
        // No idle stop pending.
        idleAlarm.cancel()
        // Stop every node.
        for node in nodes { node.stop() }
        // Stop rendering and release the output device.
        engine?.stop()
        // Drop the nodes.
        nodes = []
        // Drop the engine.
        engine = nil
        // Drop the sounds (a new preset renders fresh ones).
        sounds = [:]
        // Start the pool over.
        nextNode = 0
    }

    /// Builds the engine and the sounds for the current preset.
    private func buildEngine() {
        // Rendered or loaded sounds, with their format.
        guard let (format, rendered) = makeSounds() else { return }
        // A fresh engine.
        let engine = AVAudioEngine()
        // The pool.
        let nodes = (0..<Self.poolSize).map { _ in AVAudioPlayerNode() }
        // Wire each node to the mixer.
        for node in nodes {
            // Attach.
            engine.attach(node)
            // Connect in the sounds' format.
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        // The volume.
        engine.mainMixerNode.outputVolume = Float(min(1, max(0, volume)))
        // Start; a failure (no output device) leaves typing silent.
        do {
            // Start rendering.
            try engine.start()
        } catch {
            // Nothing to play through.
            return
        }
        // Keep it all.
        self.engine = engine
        // The pool.
        self.nodes = nodes
        // The sounds.
        sounds = rendered
    }

    /// Renders the preset's sounds, or loads the custom file.
    private func makeSounds() -> (AVAudioFormat, [KeyKind: [AVAudioPCMBuffer]])? {
        // The user's file.
        if preset == .custom {
            // Load it, if there is one.
            guard let customFile, let buffer = Self.load(customFile) else { return nil }
            // The same sound for every key.
            return (buffer.format, Dictionary(uniqueKeysWithValues: KeyKind.allCases.map { ($0, [buffer]) }))
        }
        // Mono float at the synth's rate.
        guard let format = AVAudioFormat(standardFormatWithSampleRate: KeySoundSynth.sampleRate, channels: 1)
        else { return nil }
        // Every kind of key.
        var rendered: [KeyKind: [AVAudioPCMBuffer]] = [:]
        // Render each.
        for kind in KeyKind.allCases {
            // Its variants.
            rendered[kind] = (0..<KeySoundSynth.variants).compactMap {
                // One variant.
                KeySoundSynth.render(preset, kind: kind, variant: $0, format: format)
            }
        }
        // The sounds and their format.
        return (format, rendered)
    }

    /// Loads up to `customFileLimit` seconds of a sound file (any thread).
    /// - Parameter url: The file.
    nonisolated static func load(_ url: URL) -> AVAudioPCMBuffer? {
        // Open it; an unreadable file plays nothing.
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        // No more than the limit.
        let frames = AVAudioFrameCount(min(Double(file.length), customFileLimit * file.processingFormat.sampleRate))
        // Room for them.
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
        else { return nil }
        // Read them.
        guard (try? file.read(into: buffer, frameCount: frames)) != nil else { return nil }
        // The sound.
        return buffer
    }

    /// Stops the engine once no key has played for `idleTimeout`.
    private func armIdleStop() {
        // Already watching: the alarm re-checks the last press when it fires.
        guard !idleAlarm.isArmed else { return }
        // Fire one timeout after the last press.
        idleAlarm.arm(at: lastPress + Self.idleTimeout) { [weak self] in
            // Still around.
            guard let self else { return }
            // A key played since: watch again from that key.
            if ContinuousClock.now - lastPress < Self.idleTimeout {
                // Re-arm from the last key.
                armIdleStop()
            } else {
                // Quiet long enough: release the engine (the sounds render again on the next key).
                tearDown()
            }
        }
    }
}
