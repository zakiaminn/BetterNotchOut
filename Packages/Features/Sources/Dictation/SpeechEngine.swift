// AVFoundation provides audio buffers.
import AVFoundation
// Foundation provides locales.
import Foundation
// Speech recognizes.
import Speech

/// A piece of sound, handed from the microphone's thread to a recognizer.
///
/// `@unchecked Sendable`: the buffer is a private copy that nobody changes after it's made.
struct AudioPiece: @unchecked Sendable {
    /// The sound.
    let buffer: AVAudioPCMBuffer

    /// How loud it is, from 0 to 1.
    var level: Double {
        // Only floating-point samples, as microphones deliver.
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        // The sum of squares.
        var sum: Float = 0
        // Every fourth is plenty for a meter.
        for index in stride(from: 0, to: Int(buffer.frameLength), by: 4) { sum += samples[index] * samples[index] }
        // The average, as decibels.
        let decibels = 10 * log10(Double(sum) * 4 / Double(buffer.frameLength) + 1e-9)
        // Speech is between -50 and -10.
        return min(1, max(0, (decibels + 50) / 40))
    }

    /// Copies a buffer that belongs to somebody else.
    /// - Parameter source: The buffer.
    init?(copying source: AVAudioPCMBuffer) {
        // As long as the sound in it.
        guard source.frameLength > 0,
            let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength)
        else { return nil }
        // Its length.
        copy.frameLength = source.frameLength
        // Each channel's bytes.
        let from = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        // Into the copy's.
        let into = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        // One by one.
        for (old, new) in zip(from, into) {
            // Both there.
            guard let old = old.mData, let target = new.mData else { continue }
            // Copied.
            target.copyMemory(from: old, byteCount: Int(new.mDataByteSize))
        }
        // Ours.
        buffer = copy
    }

    /// Wraps a buffer made for this.
    /// - Parameter buffer: The buffer.
    init(owning buffer: AVAudioPCMBuffer) {
        // Kept.
        self.buffer = buffer
    }
}

/// Why dictation didn't work.
enum DictationProblem: Error, Equatable {
    /// A permission is missing.
    case notAllowed
    /// The language can't be recognized on this Mac, or its model isn't downloaded yet.
    case languageMissing
    /// The microphone didn't start.
    case microphone
    /// The recognizer gave up.
    case recognition
}

/// Turns sound into text on this Mac.
protocol SpeechTranscribing: Sendable {
    /// Listens until the sound ends.
    /// - Parameters:
    ///   - audio: The sound.
    ///   - onText: Receives everything understood so far, as it changes, on any thread.
    /// - Returns: The final text.
    func transcribe(
        _ audio: AsyncStream<AudioPiece>, onText: @escaping @Sendable (String) -> Void
    ) async throws -> String
}

/// Whether a language can be dictated.
enum LanguageState: Equatable, Sendable {
    /// Ready, without the internet.
    case ready
    /// macOS can download it.
    case downloadable
    /// Not on this Mac.
    case unsupported
}

/// Picks a recognizer that never sends sound anywhere (INP-10).
enum SpeechEngine {
    /// The recognizer for a language: macOS 26's analyzer, or the older one when it can work
    /// without a server.
    /// - Parameter locale: The language.
    static func best(for locale: Locale) async -> (any SpeechTranscribing)? {
        // The new one, if its model is here.
        if #available(macOS 26, *), let locale = await AnalyzerTranscriber.installedLocale(for: locale) {
            // Ready.
            return AnalyzerTranscriber(locale: locale)
        }
        // The old one, only if it works on this Mac alone.
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            return nil
        }
        // Ready.
        return RecognizerTranscriber(locale: locale)
    }

    /// Whether a language can be dictated now, or after a download.
    /// - Parameter locale: The language.
    static func state(of locale: Locale) async -> LanguageState {
        // Something works.
        if await best(for: locale) != nil { return .ready }
        // macOS 26 can fetch models.
        if #available(macOS 26, *), await DictationTranscriber.supportedLocale(equivalentTo: locale) != nil {
            return .downloadable
        }
        // Neither.
        return .unsupported
    }

    /// The languages that can be dictated, or could be after a download, by name.
    static func locales() async -> [Locale] {
        // The new one's.
        if #available(macOS 26, *) { return await DictationTranscriber.supportedLocales }
        // The old one's, without those that need a server.
        return SFSpeechRecognizer.supportedLocales().filter {
            // Asked of each.
            SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true
        }
    }

    /// Asks macOS to download a language from Apple.
    /// - Parameter locale: The language.
    /// - Returns: Whether it's ready now.
    static func download(_ locale: Locale) async -> Bool {
        // Only macOS 26 does that for apps.
        guard #available(macOS 26, *), let locale = await DictationTranscriber.supportedLocale(equivalentTo: locale)
        else { return false }
        // What it's needed for.
        let module = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        // Downloaded, if it isn't here; it may fail without the internet.
        do { try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall() } catch {
            return false
        }
        // Checked.
        return await state(of: locale) == .ready
    }
}

/// macOS 26's speech analyzer, which works on the Mac only.
@available(macOS 26, *)
struct AnalyzerTranscriber: SpeechTranscribing {
    /// The language.
    let locale: Locale

    /// The installed model for a language.
    /// - Parameter locale: The language.
    /// - Returns: The model's own locale, or nil when it isn't installed.
    static func installedLocale(for locale: Locale) async -> Locale? {
        // Its name for it.
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
        // Here already.
        let installed = await DictationTranscriber.installedLocales
        // Compared by name, since the settings inside may differ.
        return installed.contains { $0.identifier(.bcp47) == supported.identifier(.bcp47) } ? supported : nil
    }

    /// Listens until the sound ends.
    /// - Parameters:
    ///   - audio: The sound.
    ///   - onText: Receives everything understood so far.
    func transcribe(
        _ audio: AsyncStream<AudioPiece>, onText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        // Punctuated text, with guesses along the way.
        let module = DictationTranscriber(
            locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
        // Runs it.
        let analyzer = SpeechAnalyzer(modules: [module])
        // The sound it wants.
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw DictationProblem.languageMissing
        }
        // Reads the results while the sound goes in.
        let results = Task {
            // So far.
            var transcript = Transcript()
            // Until the analyzer finishes.
            for try await result in module.results {
                // Added.
                transcript.add(String(result.text.characters), isFinal: result.isFinal)
                // Shown.
                onText(transcript.text)
            }
            // All of it.
            return transcript.text
        }
        // However this ends.
        return try await withTaskCancellationHandler {
            // May fail, e.g. when the model disappears.
            do {
                // The sound, as the analyzer wants it.
                let converter = AudioConverter(to: format)
                // Goes in as it comes.
                let last = try await analyzer.analyzeSequence(
                    audio.compactMap { converter.convert($0).map { AnalyzerInput(buffer: $0.buffer) } })
                // Given up on.
                try Task.checkCancellation()
                // Without any sound there's nothing to settle, and the results would never end.
                guard let last else {
                    // Not waiting for them.
                    results.cancel()
                    // Free for the next time.
                    await analyzer.cancelAndFinishNow()
                    // Nothing was said.
                    return ""
                }
                // Everything up to the end is settled.
                try await analyzer.finalizeAndFinish(through: last)
                // The text.
                return try await results.value
            } catch {
                // Not waiting for results that won't come.
                results.cancel()
                // Free for the next time.
                await analyzer.cancelAndFinishNow()
                // Given up on, or broken.
                throw error is CancellationError ? error : DictationProblem.recognition
            }
        } onCancel: {
            // Stops reading.
            results.cancel()
        }
    }
}

/// The older recognizer, told to work on this Mac only.
struct RecognizerTranscriber: SpeechTranscribing {
    /// The language.
    let locale: Locale

    /// Listens until the sound ends.
    /// - Parameters:
    ///   - audio: The sound.
    ///   - onText: Receives everything understood so far.
    func transcribe(
        _ audio: AsyncStream<AudioPiece>, onText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        // Never one that needs a server.
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw DictationProblem.languageMissing
        }
        // What to recognize.
        let request = SFSpeechAudioBufferRecognitionRequest()
        // Nothing leaves this Mac.
        request.requiresOnDeviceRecognition = true
        // Words as they're heard.
        request.shouldReportPartialResults = true
        // With commas and full stops.
        request.addsPunctuation = true
        // Its answers: text, and whether a sentence ended; or why it stopped.
        let (answers, answered) = AsyncThrowingStream<(text: String, endsPart: Bool), any Error>.makeStream()
        // Recognizing.
        let task = recognizer.recognitionTask(with: request) { result, error in
            // Understood.
            if let result {
                // A part that ended has details about how it was spoken; the next answer starts over.
                let endsPart = result.isFinal || result.speechRecognitionMetadata != nil
                // Passed on.
                answered.yield((result.bestTranscription.formattedString, endsPart))
                // All done.
                if result.isFinal { answered.finish() }
            }
            // Stopped; silence ends this way too.
            if let error { answered.finish(throwing: error) }
        }
        // Sound may be added from any thread, which is what the class is made for.
        nonisolated(unsafe) let input = request
        // The sound goes in on its own.
        let feeding = Task {
            // As it comes.
            for await piece in audio { input.append(piece.buffer) }
            // That was all.
            input.endAudio()
        }
        // However this ends.
        defer {
            // No more sound.
            feeding.cancel()
            // Not recognizing.
            task.cancel()
        }
        // So far.
        var transcript = Transcript()
        // Until it's final.
        do {
            // Each answer.
            for try await answer in answers {
                // Added.
                transcript.add(answer.text, isFinal: answer.endsPart)
                // Shown.
                onText(transcript.text)
            }
        } catch {
            // What was understood still counts; silence isn't a failure.
            guard !transcript.text.isEmpty || Self.isSilence(error) else { throw DictationProblem.recognition }
        }
        // Given up on.
        try Task.checkCancellation()
        // The text.
        return transcript.text
    }

    /// Whether an error only means that nothing was said.
    /// - Parameter error: The error.
    private static func isSilence(_ error: any Error) -> Bool {
        // As Apple's framework numbers it.
        let error = error as NSError
        // "No speech detected".
        return error.domain == "kAFAssistantErrorDomain" && error.code == 1110
    }
}

/// Converts sound between formats, piece by piece.
///
/// `@unchecked Sendable`: only one loop uses it, one piece after another.
final class AudioConverter: @unchecked Sendable {
    /// The format wanted.
    private let target: AVAudioFormat
    /// The converter, made for the first piece's format.
    private var converter: AVAudioConverter?

    /// Creates a converter.
    /// - Parameter target: The format wanted.
    init(to target: AVAudioFormat) {
        // Kept.
        self.target = target
    }

    /// Converts a piece.
    /// - Parameter piece: The piece.
    /// - Returns: The piece in the wanted format, or nil when nothing came out of it.
    func convert(_ piece: AudioPiece) -> AudioPiece? {
        // Right already.
        guard piece.buffer.format != target else { return piece }
        // The first, or the microphone changed.
        if converter?.inputFormat != piece.buffer.format {
            // From this format.
            converter = AVAudioConverter(from: piece.buffer.format, to: target)
            // No padding at the start, so the timing stays right.
            converter?.primeMethod = .none
        }
        // How much longer or shorter it gets.
        let ratio = target.sampleRate / piece.buffer.format.sampleRate
        // Room for it, and a little more for rounding.
        let capacity = AVAudioFrameCount((Double(piece.buffer.frameLength) * ratio).rounded(.up)) + 16
        // Where it goes.
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            return nil
        }
        // Given once; the closure runs before `convert` returns, on this thread.
        nonisolated(unsafe) var isGiven = false
        // What went wrong, if anything.
        var problem: NSError?
        // Converted.
        converter.convert(to: output, error: &problem) { _, status in
            // Only this piece; the rest comes with the next one.
            status.pointee = isGiven ? .noDataNow : .haveData
            // Given.
            defer { isGiven = true }
            // The sound.
            return isGiven ? nil : piece.buffer
        }
        // Something came out.
        return problem == nil && output.frameLength > 0 ? AudioPiece(owning: output) : nil
    }
}
