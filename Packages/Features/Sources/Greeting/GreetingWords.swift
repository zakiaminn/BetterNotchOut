// Foundation provides languages.
import Foundation

/// A greeting in one language.
struct GreetingWord: Equatable, Sendable {
    /// The language's code.
    let language: String
    /// How people say hello in it.
    let text: String
}

/// The greetings and their order (CORE-13).
enum GreetingWords {
    /// How people say hello, as it's written there. Not in the String Catalog: they're the same in every language.
    static let all: [GreetingWord] = [
        ("en", "hello"), ("es", "hola"), ("fr", "bonjour"), ("de", "hallo"), ("it", "ciao"), ("pt", "olá"),
        ("nl", "hoi"), ("sv", "hej"), ("pl", "cześć"), ("cs", "ahoj"), ("tr", "merhaba"), ("vi", "xin chào"),
        ("id", "halo"), ("ru", "привет"), ("uk", "привіт"), ("el", "γεια σου"), ("he", "שלום"), ("ar", "مرحبا"),
        ("fa", "سلام"), ("ur", "سلام"), ("hi", "नमस्ते"), ("bn", "নমস্কার"), ("ta", "வணக்கம்"), ("th", "สวัสดี"),
        ("ja", "こんにちは"), ("ko", "안녕하세요"), ("zh", "你好"), ("sw", "jambo"), ("ga", "dia dhuit"), ("is", "halló"),
    ].map { GreetingWord(language: $0.0, text: $0.1) }

    /// The greetings for one launch: the user's own language first, then others.
    /// - Parameters:
    ///   - languages: The user's languages, the preferred one first, like "de-AT".
    ///   - count: How many.
    ///   - generator: Where the chance comes from.
    static func sequence(
        for languages: [String], count: Int, using generator: inout some RandomNumberGenerator
    ) -> [GreetingWord] {
        // The first of the user's languages that we know.
        let own =
            languages.lazy.compactMap { language in
                // "de-AT" is "de".
                let code = Locale(identifier: language).language.languageCode?.identifier
                // Its greeting.
                return all.first { $0.language == code }
            }.first ?? all[0]
        // Others, each word once ("hallo" is said in more than one language).
        let others = all.filter { $0.text != own.text }.shuffled(using: &generator)
        // Theirs, then the others.
        return [own] + others.prefix(max(0, count - 1))
    }
}
