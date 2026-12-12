// Foundation provides String.
import Foundation

// Foundation Models is in the macOS 26 SDK; older SDKs build without the feature.
#if canImport(FoundationModels)
    // The on-device model.
    import FoundationModels
#endif

/// How to rewrite a copied text (CLIP-11).
enum RewriteStyle: String, CaseIterable, Sendable, Identifiable {
    /// Fix spelling, grammar and punctuation only.
    case proofread
    /// Warmer and more casual.
    case friendly
    /// Clear and businesslike.
    case professional
    /// Shorter.
    case concise

    /// Stable identity for menus.
    var id: String {
        // The raw value.
        rawValue
    }

    /// The menu title.
    var title: String {
        // Per style.
        switch self {
        // Proofread.
        case .proofread: return String(localized: "Proofread", bundle: .module)
        // Friendly.
        case .friendly: return String(localized: "Make Friendlier", bundle: .module)
        // Professional.
        case .professional: return String(localized: "Make Professional", bundle: .module)
        // Concise.
        case .concise: return String(localized: "Make Shorter", bundle: .module)
        }
    }

    /// The instruction given to the model.
    var instruction: String {
        // Per style; the model is told to return only the text.
        switch self {
        // Proofread.
        case .proofread:
            return "Correct spelling, grammar and punctuation. Keep the wording, tone and language otherwise unchanged."
        // Friendly.
        case .friendly:
            return "Rewrite the text to sound warm and friendly. Keep its meaning and language."
        // Professional.
        case .professional:
            return "Rewrite the text to sound clear and professional. Keep its meaning and language."
        // Concise.
        case .concise:
            return "Rewrite the text to be noticeably shorter. Keep its meaning and language."
        }
    }
}

/// On-device proofreading and rewriting of copied text (CLIP-11), through Apple's Foundation
/// Models framework. Needs macOS 26 with Apple Intelligence turned on; everything stays on the Mac.
enum AIRewriter {
    /// Why rewriting isn't possible.
    enum RewriteError: Error, Equatable {
        /// The model isn't available on this Mac (older macOS, Apple Intelligence off, still downloading).
        case unavailable
        /// The model returned nothing usable.
        case emptyResult
    }

    /// Longest text sent to the model, in characters (the on-device context is small).
    static let maxLength = 6000

    /// Whether the on-device model can be used right now.
    static var isAvailable: Bool {
        // Only with the framework in the SDK.
        #if canImport(FoundationModels)
            // Only on macOS 26 and later.
            if #available(macOS 26.0, *) {
                // The system model's own check (Apple Intelligence on, model downloaded).
                return SystemLanguageModel.default.isAvailable
            }
        #endif
        // Otherwise not.
        return false
    }

    /// Rewrites `text` in `style`.
    /// - Parameters:
    ///   - text: The copied text.
    ///   - style: How to rewrite it.
    static func rewrite(_ text: String, style: RewriteStyle) async throws -> String {
        // Bound the input.
        let input = String(text.prefix(maxLength))
        // Only with the framework in the SDK.
        #if canImport(FoundationModels)
            // Only on macOS 26 and later, with the model ready.
            if #available(macOS 26.0, *), SystemLanguageModel.default.isAvailable {
                // A fresh session per request, so nothing carries over between clips.
                let session = LanguageModelSession(
                    instructions: style.instruction
                        + " Reply with the rewritten text only, without quotes, notes or explanations.")
                // Ask.
                let response = try await session.respond(to: input)
                // Trim the answer.
                let output = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                // Nothing back.
                guard !output.isEmpty else { throw RewriteError.emptyResult }
                // Done.
                return output
            }
        #endif
        // No model.
        throw RewriteError.unavailable
    }
}
