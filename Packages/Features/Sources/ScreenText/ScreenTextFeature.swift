import AppKit
import NotchKit
import Observation
import SwiftUI
import SystemBridge

/// Screen Text's settings.
enum ScreenTextSettings {
    /// Slower, better text recognition.
    static let accurate = SettingKey<Bool>("screenText.accurate", default: true)
    /// Copy a scanned code's contents right away.
    static let copyCodes = SettingKey<Bool>("screenText.copyCodes", default: true)
    /// Which Claude answers questions.
    static let model = SettingKey<String>("screenText.model", default: ClaudeModel.opus.rawValue)
}

/// What a reading was for.
enum ReadingKind: Equatable, Sendable {
    /// Copy the text in an area.
    case text
    /// Find codes on the screen.
    case code
    /// Look at an area and maybe ask Claude about it.
    case ask
}

/// What was read from the screen.
struct ScreenReading {
    /// The picture (kept only in memory, and sent only when the person asks Claude).
    var image: CGImage
    /// The text in it.
    var text: String
    /// Links, dates, phone numbers and addresses in the text.
    var details: [TextDetail]
    /// Codes in it.
    var codes: [ScreenCode]
    /// What it was for.
    var kind: ReadingKind
}

/// What the tab shows.
@MainActor
@Observable
final class ScreenTextModel {
    /// The last reading.
    var reading: ScreenReading?
    /// Whether a reading is under way.
    var isBusy = false
    /// Whether Screen Recording is allowed.
    var allowed = true
    /// The last problem.
    var problem: String?
    /// The question being typed.
    var question = ""
    /// Claude's answer.
    var answer: String?
    /// Whether Claude is answering.
    var isAsking = false
    /// Whether an API key is saved.
    var hasKey = false
}

/// What Screen Text needs from the outside world, so tests can stand in for the screen and the network.
struct ScreenTextEnvironment {
    /// Takes pictures of the screen.
    var capturer: any ScreenCapturing
    /// Lets the person pick an area.
    var pick: @MainActor (CapturePickerMode) async -> CaptureSelection?
    /// The display under the pointer, in global top-left points.
    var screenUnderPointer: @MainActor () -> CGRect?
    /// Reads text (the flag asks for accurate recognition).
    var readText: @Sendable (CGImage, Bool) async throws -> String
    /// Finds codes.
    var readCodes: @Sendable (CGImage) async throws -> [ScreenCode]
    /// Asks Claude.
    var asker: ClaudeAsker
    /// The Keychain.
    var secrets: any SecretStore
    /// Puts text on the clipboard.
    var copy: @MainActor (String) -> Void
    /// Opens a link.
    var open: @MainActor (URL) -> Void

    /// The real world.
    @MainActor static var live: ScreenTextEnvironment {
        // Each piece.
        ScreenTextEnvironment(
            capturer: ScreenCaptureKitCapturer(),
            pick: { mode in
                // Space picks a window.
                await CapturePicker.pick(mode, windows: await ScreenCaptureKitCapturer().windows())
            },
            screenUnderPointer: {
                // The pointer, in AppKit points.
                let pointer = NSEvent.mouseLocation
                // Its display.
                guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }),
                    // The main display's height, for the flip.
                    let mainHeight = NSScreen.screens.first?.frame.height
                else { return nil }
                // Top-left points.
                return CaptureGeometry.flipped(screen.frame, mainHeight: mainHeight)
            },
            readText: { image, accurate in try await ScreenTextReader.text(in: image, accurate: accurate) },
            readCodes: { image in try await ScreenTextReader.codes(in: image) },
            asker: ClaudeAsker(http: PatientFetcher()), secrets: KeychainStore(),
            copy: { text in
                // The general clipboard.
                NSPasteboard.general.clearContents()
                // As text.
                NSPasteboard.general.setString(text, forType: .string)
            },
            open: { url in NSWorkspace.shared.open(url) })
    }
}

/// Copies text or codes from anywhere on screen, and answers questions about an area with Claude.
@MainActor
final class ScreenTextFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "screenText"
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Screen Text", bundle: .module)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Copy text or codes from anywhere on screen, and ask Claude about what you see.", bundle: .module
        )
    }
    /// Copies the text in an area.
    static let textShortcut = FeatureShortcut(id, "copyText")
    /// Finds codes on the screen under the pointer.
    static let codeShortcut = FeatureShortcut(id, "scanCode")
    /// Looks at an area, ready to ask about it.
    static let askShortcut = FeatureShortcut(id, "askScreen")
    /// Where the Anthropic API key is kept in the Keychain.
    static let keyAccount = "screenText.anthropic"
    /// The tab's identifier.
    static let tabID = "screenText"

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    let environment: ScreenTextEnvironment
    /// What the tab shows.
    let model = ScreenTextModel()
    /// The question being answered, so it can be stopped.
    private var askTask: Task<Void, Never>?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // The live environment.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: ScreenTextEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Adds the tab and the shortcuts.
    func start() async throws {
        // Asked for on first use.
        context.permissions.register(.screenRecording)
        // Whether it's allowed now (never prompts).
        model.allowed = environment.capturer.isAllowed()
        // Whether Ask can work.
        refreshKey()
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Text", bundle: .module), systemImage: "text.viewfinder",
                preferredHeight: 230
            ) {
                [model, weak self] in
                // The tab's view.
                ScreenTextView(
                    model: model, onRead: { self?.read($0) }, onAsk: { self?.ask() },
                    onCopy: { self?.environment.copy($0) }, onOpen: { self?.environment.open($0) },
                    onAllow: { self?.requestAccess() }, onAppear: { self?.refreshKey() })
            })
        // The text shortcut.
        context.onShortcut(Self.textShortcut) { [weak self] in self?.read(.text) }
        // The code shortcut.
        context.onShortcut(Self.codeShortcut) { [weak self] in self?.read(.code) }
        // The ask shortcut.
        context.onShortcut(Self.askShortcut) { [weak self] in self?.read(.ask) }
        // Note it.
        context.logger.info("screen text started")
    }

    /// Stops a question and releases everything.
    func stop() async {
        // No answer arrives after this.
        askTask?.cancel()
        // Forgotten.
        askTask = nil
        // The picture isn't kept.
        model.reading = nil
        // Tab and shortcuts.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("screen text stopped")
    }

    /// Reads the screen.
    /// - Parameter kind: What for.
    func read(_ kind: ReadingKind) {
        // One at a time.
        guard !model.isBusy else { return }
        // Asynchronously.
        Task { await runReading(kind) }
    }

    /// Picks an area (or the screen under the pointer, for codes), takes its picture and reads it.
    /// - Parameter kind: What for.
    func runReading(_ kind: ReadingKind) async {
        // One at a time.
        guard !model.isBusy else { return }
        // Busy until read.
        model.isBusy = true
        // Whatever happens.
        defer { model.isBusy = false }
        // Clear the last problem.
        model.problem = nil
        // Out of the picture.
        context.closeIsland()
        // Screen Recording is needed.
        guard environment.capturer.isAllowed() else {
            // Remember it.
            model.allowed = false
            // Ask.
            await context.permissions.request(.screenRecording)
            // Say why.
            fail(
                String(
                    localized: "Allow Screen Recording for BetterNotchOut in System Settings, then try again.",
                    bundle: .module))
            // Done.
            return
        }
        // Allowed.
        model.allowed = true
        // Where to look.
        let area: CGRect
        // Codes: the whole display under the pointer; otherwise a picked area.
        if kind == .code {
            // The display.
            guard let screen = environment.screenUnderPointer() else { return }
            // All of it.
            area = screen
        } else {
            // Picked.
            guard let selection = await environment.pick(.area) else { return }
            // Its frame.
            area = selection.frame
        }
        // The picture.
        let image: CGImage
        // Taken.
        do {
            // Without BetterNotchOut's own windows.
            image = try await environment.capturer.capture(area: area)
        } catch {
            // Why.
            fail(Self.describe(error))
            // Done.
            return
        }
        // Read for its purpose.
        do {
            // Each kind.
            switch kind {
            // Text.
            case .text: try await readText(image)
            // Codes.
            case .code: try await readCodes(image)
            // Ask.
            case .ask: await prepareAsk(image)
            }
        } catch {
            // Why.
            fail(Self.describe(error))
        }
    }

    /// Copies the text in a picture.
    /// - Parameter image: The picture.
    private func readText(_ image: CGImage) async throws {
        // Recognized.
        let text = try await environment.readText(image, context.settings.value(ScreenTextSettings.accurate))
        // Nothing there.
        guard !text.isEmpty else {
            // Said.
            context.showPopup(
                IslandPopup(
                    systemImage: "text.viewfinder", title: String(localized: "No text found", bundle: .module),
                    duration: 2))
            // Done.
            return
        }
        // Copied.
        environment.copy(text)
        // Kept for the tab.
        model.reading = ScreenReading(
            image: image, text: text, details: ScreenTextReader.details(in: text), codes: [], kind: .text)
        // A new reading has no answer.
        clearAnswer()
        // Said.
        context.showPopup(
            IslandPopup(
                systemImage: "doc.on.clipboard", title: String(localized: "Text copied", bundle: .module), duration: 2))
    }

    /// Finds codes in a picture, copies the first, and offers links in the tab (never opened unasked).
    /// - Parameter image: The picture.
    private func readCodes(_ image: CGImage) async throws {
        // Found.
        let codes = try await environment.readCodes(image)
        // None.
        guard let first = codes.first else {
            // Said.
            context.showPopup(
                IslandPopup(
                    systemImage: "qrcode.viewfinder",
                    title: String(localized: "No code found on this screen", bundle: .module), duration: 2))
            // Done.
            return
        }
        // Kept for the tab.
        model.reading = ScreenReading(image: image, text: "", details: [], codes: codes, kind: .code)
        // A new reading has no answer.
        clearAnswer()
        // Copied, if wanted.
        let copied = context.settings.value(ScreenTextSettings.copyCodes)
        // Copy.
        if copied { environment.copy(first.payload) }
        // A link or several codes: open the tab so the person can choose.
        if first.url != nil || codes.count > 1 {
            // The tab with Open buttons.
            context.openTab(Self.tabID)
        } else {
            // Just say it.
            context.showPopup(
                IslandPopup(
                    systemImage: "qrcode",
                    title: copied ? String(localized: "Code copied", bundle: .module) : first.payload,
                    duration: 2))
        }
    }

    /// Reads an area and opens the tab, ready for a question.
    /// - Parameter image: The picture.
    private func prepareAsk(_ image: CGImage) async {
        // Its text, if any (a failure here doesn't stop the question).
        let text = (try? await environment.readText(image, context.settings.value(ScreenTextSettings.accurate))) ?? ""
        // Its codes, likewise.
        let codes = (try? await environment.readCodes(image)) ?? []
        // Kept for the tab.
        model.reading = ScreenReading(
            image: image, text: text, details: ScreenTextReader.details(in: text), codes: codes, kind: .ask)
        // A new reading has no answer.
        clearAnswer()
        // Whether Ask can work.
        refreshKey()
        // Shown.
        context.openTab(Self.tabID)
    }

    /// Forgets the last question and answer.
    private func clearAnswer() {
        // Stop one in flight.
        askTask?.cancel()
        // No answer.
        model.answer = nil
        // Not asking.
        model.isAsking = false
        // A fresh question.
        model.question = ""
    }

    /// Sends the picture and the question to Claude. This is the only time the picture leaves the Mac.
    func ask() {
        // Something to ask about, once at a time.
        guard let reading = model.reading, !model.isAsking else { return }
        // The question.
        let question = model.question.trimmingCharacters(in: .whitespacesAndNewlines)
        // Something asked.
        guard !question.isEmpty else { return }
        // The key.
        guard let key = environment.secrets.secret(for: Self.keyAccount), !key.isEmpty else {
            // None.
            model.hasKey = false
            // Said.
            model.problem = String(
                localized: "Add your Anthropic API key in Settings → Screen Text to ask Claude.", bundle: .module)
            // Done.
            return
        }
        // Which Claude.
        let choice = ClaudeModel(rawValue: context.settings.value(ScreenTextSettings.model)) ?? .opus
        // Asking.
        model.isAsking = true
        // No old answer.
        model.answer = nil
        // No old problem.
        model.problem = nil
        // The request (never logged: it holds the key, the picture and the question).
        askTask = Task { [model, environment] in
            // The answer or why not.
            do {
                // Asked.
                let answer = try await environment.asker.ask(
                    image: reading.image, question: question, model: choice, key: key)
                // Still wanted.
                guard !Task.isCancelled else { return }
                // Shown.
                model.answer = answer
            } catch {
                // Still wanted.
                guard !Task.isCancelled else { return }
                // Why.
                model.problem = Self.describe(error)
            }
            // Done.
            model.isAsking = false
        }
        // Note it, without any content.
        context.logger.info("asked claude about an area")
    }

    /// Reads whether an API key is saved.
    func refreshKey() {
        // From the Keychain.
        model.hasKey = !(environment.secrets.secret(for: Self.keyAccount) ?? "").isEmpty
    }

    /// Asks for Screen Recording.
    func requestAccess() {
        // Asynchronously.
        Task {
            // The prompt or System Settings.
            await context.permissions.request(.screenRecording)
            // Read the answer.
            model.allowed = environment.capturer.isAllowed()
        }
    }

    /// Shows a problem in the tab and as a popup.
    /// - Parameter message: What went wrong.
    private func fail(_ message: String) {
        // In the tab.
        model.problem = message
        // From the notch.
        context.showPopup(IslandPopup(systemImage: "exclamationmark.triangle", title: message, duration: 4))
    }

    /// Words for an error.
    /// - Parameter error: The error.
    static func describe(_ error: any Error) -> String {
        // Capture errors.
        if let error = error as? ScreenshotError {
            // Each case.
            switch error {
            // Permission.
            case .notAllowed:
                return String(
                    localized: "Allow Screen Recording for BetterNotchOut in System Settings, then try again.",
                    bundle: .module)
            // Off screen.
            case .nothingToCapture: return String(localized: "There was nothing to capture there.", bundle: .module)
            // Anything else.
            case .failed(let reason):
                return String(localized: "The picture couldn't be taken: \(reason)", bundle: .module)
            }
        }
        // Vision errors.
        if case ScreenTextReader.Failure.vision(let reason) = error {
            // Said.
            return String(localized: "The text couldn't be read: \(reason)", bundle: .module)
        }
        // Claude errors.
        if let error = error as? ClaudeAskError {
            // Each case.
            switch error {
            // No key.
            case .noKey:
                return String(
                    localized: "Add your Anthropic API key in Settings → Screen Text to ask Claude.", bundle: .module)
            // Bad key.
            case .keyRejected:
                return String(
                    localized: "Anthropic didn't accept the API key. Check it in Settings → Screen Text.",
                    bundle: .module)
            // Busy.
            case .busy: return String(localized: "Claude is busy right now. Try again in a moment.", bundle: .module)
            // Declined.
            case .declined: return String(localized: "Claude declined to answer that.", bundle: .module)
            // Cut off.
            case .cutOff:
                return String(localized: "The answer ran out of room. Try a narrower question.", bundle: .module)
            // Picture.
            case .badImage: return String(localized: "The picture couldn't be prepared.", bundle: .module)
            // Other service errors.
            case .service(let status, let message):
                return message.isEmpty
                    ? String(localized: "Anthropic answered with error \(status).", bundle: .module)
                    : String(localized: "Anthropic answered with error \(status): \(message)", bundle: .module)
            // Unreadable.
            case .unreadable: return String(localized: "Claude's answer couldn't be read.", bundle: .module)
            }
        }
        // Anything else.
        return error.localizedDescription
    }
}
