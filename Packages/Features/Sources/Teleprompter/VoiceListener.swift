import AVFoundation
import Foundation
import NotchKit
import Speech

/// Why listening couldn't start.
enum VoiceListenerError: Error, Equatable {
    /// The app doesn't declare the microphone or speech reasons.
    case notDeclared
    /// The microphone or speech recognition isn't allowed.
    case notAllowed
    /// This language can't be recognized on the Mac (nothing is ever sent to a server).
    case noOnDeviceRecognition
    /// The microphone couldn't start.
    case microphone(String)
}

/// Hears the speaker and reports the latest words.
@MainActor
protocol VoiceListening: AnyObject {
    /// Starts listening.
    /// - Parameter onWords: Called on the main actor with the latest few words heard.
    func start(onWords: @escaping @MainActor ([String]) -> Void) throws
    /// Stops listening.
    func stop()
}

/// The current recognition request, handed to the microphone's audio thread.
private final class RequestBox: @unchecked Sendable {
    /// The request, guarded by the lock.
    private var request: SFSpeechAudioBufferRecognitionRequest?
    /// Guards `request`.
    private let lock = NSLock()

    /// Replaces the request.
    /// - Parameter request: The new one, or nil.
    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        // Under the lock.
        lock.withLock { self.request = request }
    }

    /// Feeds audio to the current request.
    /// - Parameter buffer: The audio.
    func append(_ buffer: AVAudioPCMBuffer) {
        // Under the lock.
        lock.withLock { request?.append(buffer) }
    }
}

/// Speech recognition that runs only on the Mac: the microphone's sound never leaves it.
@MainActor
final class OnDeviceVoiceListener: VoiceListening {
    /// The microphone.
    private let audio = AVAudioEngine()
    /// The recognizer, made at start.
    private var recognizer: SFSpeechRecognizer?
    /// The running recognition.
    private var task: SFSpeechRecognitionTask?
    /// The request the microphone feeds.
    private let box = RequestBox()
    /// Where words go.
    private var onWords: (@MainActor ([String]) -> Void)?
    /// Whether it's listening.
    private var isListening = false
    /// Counts recognitions, so a late "ended" from an old one never starts a second chain.
    private var generation = 0

    /// Starts listening.
    /// - Parameter onWords: Called with the latest words.
    func start(onWords: @escaping @MainActor ([String]) -> Void) throws {
        // Not twice.
        guard !isListening else { return }
        // Never ask without the reasons in Info.plist (the system would stop the app).
        guard UsageReason.isDeclared(UsageReason.microphone), UsageReason.isDeclared(UsageReason.speechRecognition)
        else {
            throw VoiceListenerError.notDeclared
        }
        // Both allowed already (the feature asks first).
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            SFSpeechRecognizer.authorizationStatus() == .authorized
        else { throw VoiceListenerError.notAllowed }
        // The Mac's language, on the Mac only.
        guard let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(),
            recognizer.supportsOnDeviceRecognition
        else { throw VoiceListenerError.noOnDeviceRecognition }
        // Kept.
        self.recognizer = recognizer
        // Where words go.
        self.onWords = onWords
        // The microphone's format.
        let input = audio.inputNode
        // Its native format.
        let format = input.outputFormat(forBus: 0)
        // The request box, for the audio thread.
        let box = self.box
        // Every buffer goes to the current request.
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in box.append(buffer) }
        // Ready.
        audio.prepare()
        // On.
        do {
            // Started.
            try audio.start()
        } catch {
            // Undone.
            input.removeTap(onBus: 0)
            // Said.
            throw VoiceListenerError.microphone(error.localizedDescription)
        }
        // Listening.
        isListening = true
        // The first recognition.
        beginRecognition()
    }

    /// Stops listening and turns the microphone off.
    func stop() {
        // Only if listening.
        guard isListening else { return }
        // Not listening.
        isListening = false
        // Any pending restart is dropped.
        generation += 1
        // Recognition ends.
        task?.cancel()
        // Forgotten.
        task = nil
        // No more audio.
        box.set(nil)
        // Microphone off.
        audio.stop()
        // Tap removed.
        audio.inputNode.removeTap(onBus: 0)
        // No callbacks.
        onWords = nil
    }

    /// Starts a recognition (again after each one ends; on-device ones end after about a minute).
    private func beginRecognition() {
        // Only while listening.
        guard isListening, let recognizer else { return }
        // A new recognition.
        generation += 1
        // This one's number.
        let current = generation
        // The previous one ends (its late "ended" is ignored by number).
        task?.cancel()
        // A new request.
        let request = SFSpeechAudioBufferRecognitionRequest()
        // Never sent to a server.
        request.requiresOnDeviceRecognition = true
        // Words as they're heard.
        request.shouldReportPartialResults = true
        // Fed by the microphone.
        box.set(request)
        // Recognizing.
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // The last eight words heard.
            let words = result?.bestTranscription.segments.suffix(8).map(\.substring) ?? []
            // Whether this recognition is over.
            let ended = error != nil || result?.isFinal == true
            // Back on the main actor.
            Task { @MainActor in
                // Only the current recognition reports and restarts.
                guard let self, self.generation == current else { return }
                // Reported.
                if !words.isEmpty { self.onWords?(words) }
                // Still going.
                guard ended else { return }
                // A short pause, so a repeating error can't spin.
                try? await Task.sleep(for: .milliseconds(300))
                // Still the current one (not stopped or restarted meanwhile).
                guard self.generation == current else { return }
                // Again.
                self.beginRecognition()
            }
        }
    }
}
