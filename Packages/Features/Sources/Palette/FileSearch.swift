// CoreServices provides the Spotlight query.
import CoreServices
// Foundation provides dates and paths.
import Foundation

/// One file Spotlight found.
struct FoundFile: Equatable, Sendable {
    /// Its path.
    var path: String
    /// Its name.
    var name: String
    /// When it was last opened, if ever.
    var lastUsed: Date?

    /// The folder it's in, with "~" for the home folder.
    var folder: String {
        // Shorter to read.
        ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    }
}

/// Finds files by name. The app asks Spotlight; tests answer from memory.
protocol FileSearching: Sendable {
    /// The files whose names contain a text.
    /// - Parameters:
    ///   - text: The text.
    ///   - limit: The most to give back.
    func files(named text: String, limit: Int) async -> [FoundFile]
}

/// Asks Spotlight's index for files in the home folder. Nothing is indexed or kept by the app.
struct SpotlightSearch: FileSearching {
    /// Files gathered before ranking; enough to find the recently used ones.
    static let gathered = 300

    /// Searches off the main thread.
    /// - Parameters:
    ///   - text: The text.
    ///   - limit: The most to give back.
    func files(named text: String, limit: Int) async -> [FoundFile] {
        // The index answers in one go, so it needs a thread of its own.
        await Task.detached(priority: .userInitiated) { Self.search(for: text, limit: limit) }.value
    }

    /// The index's query for names containing a text.
    /// - Parameter text: The text, as typed.
    static func query(for text: String) -> String {
        // Quotes, stars and backslashes mean something in a query.
        let escaped = text.reduce(into: "") { result, character in
            // Taken literally.
            if "\"'*\\".contains(character) { result.append("\\") }
            // The character.
            result.append(character)
        }
        // Any case and accents; folders and documents, but not apps (they're listed already) or mail.
        return
            "kMDItemFSName == \"*\(escaped)*\"cd && kMDItemContentType != \"com.apple.application-bundle\" && kMDItemContentType != \"com.apple.mail.emlx\""
    }

    /// Runs the query to its end.
    /// - Parameters:
    ///   - text: The text.
    ///   - limit: The most to give back.
    private static func search(for text: String, limit: Int) -> [FoundFile] {
        // Made from the text.
        guard let query = MDQueryCreate(kCFAllocatorDefault, query(for: text) as CFString, nil, nil) else { return [] }
        // The user's own files only.
        MDQuerySetSearchScope(query, [kMDQueryScopeHome] as CFArray, 0)
        // Never thousands.
        MDQuerySetMaxCount(query, gathered)
        // Waits for the index.
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        // What's found.
        let found = (0..<MDQueryGetResultCount(query)).compactMap { index -> FoundFile? in
            // An item of the index.
            guard let pointer = MDQueryGetResultAtIndex(query, index) else { return nil }
            // The query keeps it alive.
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            // Where it is.
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, isWorthShowing(path) else { return nil }
            // Described.
            return FoundFile(
                path: path, name: (path as NSString).lastPathComponent,
                lastUsed: MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date)
        }
        // The best few.
        return Array(rank(found, for: text).prefix(limit))
    }

    /// Whether a file is one a person would look for, not an app's inner workings.
    /// - Parameter path: The file's path.
    static func isWorthShowing(_ path: String) -> Bool {
        // Inside the Library, hidden folders, packages or a project's dependencies.
        !path.hasPrefix(NSHomeDirectory() + "/Library/") && !path.contains("/.") && !path.contains("/node_modules/")
            && !path.contains(".app/") && !path.contains("/DerivedData/")
    }

    /// Best first: names that start with the text, then recently opened ones.
    /// - Parameters:
    ///   - files: The files.
    ///   - text: The text.
    static func rank(_ files: [FoundFile], for text: String) -> [FoundFile] {
        // Compared without case or accents.
        let query = FuzzyMatch.folded(text)
        // Each with its score in tenths, so near ties are ties.
        return files.map { file in
            // Compared the same way.
            (file, Int((FuzzyMatch.score(query, in: FuzzyMatch.folded(file.name)) ?? 0) * 10))
        }
        // Best first.
        .sorted { first, second in
            // Clearly better names.
            if first.1 != second.1 { return first.1 > second.1 }
            // Then by when they were opened.
            return (first.0.lastUsed ?? .distantPast) > (second.0.lastUsed ?? .distantPast)
        }
        // Without the scores.
        .map(\.0)
    }
}
