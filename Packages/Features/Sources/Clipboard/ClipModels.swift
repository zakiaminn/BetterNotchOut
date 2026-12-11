// CryptoKit provides SHA-256 for de-duplicating copies.
import CryptoKit
// Foundation provides Data, Date and URL.
import Foundation

/// One pasteboard type's bytes, as read from one pasteboard item.
public struct ClipRepresentation: Sendable, Equatable, Hashable {
    /// Which pasteboard item it came from (Finder puts one item per copied file).
    public var item: Int
    /// The uniform type identifier, e.g. `public.utf8-plain-text`.
    public var type: String
    /// The raw bytes.
    public var data: Data

    /// Creates a representation.
    /// - Parameters:
    ///   - item: The pasteboard item index.
    ///   - type: The type identifier.
    ///   - data: The bytes.
    public init(item: Int, type: String, data: Data) {
        // Store the index.
        self.item = item
        // Store the type.
        self.type = type
        // Store the bytes.
        self.data = data
    }
}

/// Pasteboard types BetterNotchOut reads, stores and writes back.
public enum ClipTypes {
    /// Plain UTF-8 text.
    public static let plainText = "public.utf8-plain-text"
    /// Rich text.
    public static let rtf = "public.rtf"
    /// HTML.
    public static let html = "public.html"
    /// PNG image.
    public static let png = "public.png"
    /// TIFF image (what most Mac apps put on the pasteboard for images).
    public static let tiff = "public.tiff"
    /// JPEG image.
    public static let jpeg = "public.jpeg"
    /// HEIC image.
    public static let heic = "public.heic"
    /// A file URL.
    public static let fileURL = "public.file-url"
    /// A web URL.
    public static let url = "public.url"
    /// A URL's title, written by browsers alongside `public.url`.
    public static let urlName = "public.url-name"

    /// Every type worth keeping, in the order they're written back.
    public static let stored: [String] = [plainText, rtf, html, png, tiff, jpeg, heic, fileURL, url, urlName]
    /// Types that hold a picture.
    public static let images: Set<String> = [png, tiff, jpeg, heic]
    /// Largest single representation kept, in bytes; bigger ones are dropped (a 50 MB TIFF isn't history).
    public static let maxRepresentationBytes = 25 * 1024 * 1024
}

/// What kind of thing a clip is, for its icon, filters and actions.
public enum ClipKind: String, Sendable, Codable, CaseIterable {
    /// Plain or rich text.
    case text
    /// A web or mail link.
    case link
    /// A color written as text (#ff8800, rgb(…), hsl(…)).
    case color
    /// A picture.
    case image
    /// One or more files.
    case file
}

/// One copy, read off the pasteboard on the watcher's queue and handed to the store.
public struct ClipCapture: Sendable, Equatable {
    /// Every kept representation.
    public var representations: [ClipRepresentation]
    /// The app it came from, when known.
    public var sourceBundleID: String?
    /// When it was seen.
    public var date: Date

    /// Creates a capture.
    /// - Parameters:
    ///   - representations: The kept representations.
    ///   - sourceBundleID: The source app, when known.
    ///   - date: When it was seen.
    public init(representations: [ClipRepresentation], sourceBundleID: String?, date: Date) {
        // Store the bytes.
        self.representations = representations
        // Store the source.
        self.sourceBundleID = sourceBundleID
        // Store the time.
        self.date = date
    }

    /// The plain text, when there is any.
    public var plainText: String? {
        // The first plain-text representation, decoded.
        representations.first { $0.type == ClipTypes.plainText }.flatMap { String(data: $0.data, encoding: .utf8) }
    }

    /// The file URLs, one per pasteboard item that has one.
    public var fileURLs: [URL] {
        // Each file-url representation decodes to a URL string.
        representations.filter { $0.type == ClipTypes.fileURL }.compactMap { representation in
            // The bytes are a URL string such as file:///Users/…
            String(data: representation.data, encoding: .utf8).flatMap { URL(string: $0) }
        }
    }

    /// A stable fingerprint of the content, so copying the same thing twice bumps one row.
    ///
    /// Images and rich text from different apps vary byte-for-byte, so the fingerprint prefers the
    /// plain text, then the file URLs, then the first image's bytes.
    public var contentHash: String {
        // What goes into the hash.
        var hasher = SHA256()
        // Text is the identity of text-like copies.
        if let text = plainText {
            // Prefix so text "a" and a file named "a" differ.
            hasher.update(data: Data("text:".utf8))
            // The text itself.
            hasher.update(data: Data(text.utf8))
        } else if !fileURLs.isEmpty {
            // Prefix for files.
            hasher.update(data: Data("files:".utf8))
            // Each path, in order.
            for url in fileURLs { hasher.update(data: Data(url.absoluteString.utf8)) }
        } else {
            // Everything else: every representation's type and bytes.
            for representation in representations {
                // The type.
                hasher.update(data: Data(representation.type.utf8))
                // The bytes.
                hasher.update(data: representation.data)
            }
        }
        // Hex digest.
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// A history row without its bytes, for lists and search results.
public struct ClipSummary: Sendable, Identifiable, Equatable, Hashable {
    /// The database row ID.
    public var id: Int64
    /// What kind of clip it is.
    public var kind: ClipKind
    /// The text shown in the list (trimmed and shortened), or file names, or an image's size.
    public var preview: String
    /// The full plain text, when the clip has any (needed for actions and search highlights).
    public var text: String?
    /// The source app's bundle identifier.
    public var sourceBundleID: String?
    /// First copied.
    public var createdAt: Date
    /// Last copied or pasted; the list is ordered by this.
    public var copiedAt: Date
    /// How many times it has been copied.
    public var copyCount: Int
    /// Pinned clips are never trimmed or cleared.
    public var isPinned: Bool
    /// The page title fetched for a link (CLIP-06), when previews are on.
    public var linkTitle: String?

    /// Creates a summary.
    /// - Parameters:
    ///   - id: Row ID.
    ///   - kind: Kind.
    ///   - preview: List text.
    ///   - text: Full text.
    ///   - sourceBundleID: Source app.
    ///   - createdAt: First copied.
    ///   - copiedAt: Last copied.
    ///   - copyCount: Copy count.
    ///   - isPinned: Pinned flag.
    ///   - linkTitle: Fetched page title.
    public init(
        id: Int64, kind: ClipKind, preview: String, text: String?, sourceBundleID: String?, createdAt: Date,
        copiedAt: Date, copyCount: Int, isPinned: Bool, linkTitle: String?
    ) {
        // Row ID.
        self.id = id
        // Kind.
        self.kind = kind
        // List text.
        self.preview = preview
        // Full text.
        self.text = text
        // Source app.
        self.sourceBundleID = sourceBundleID
        // First copied.
        self.createdAt = createdAt
        // Last copied.
        self.copiedAt = copiedAt
        // Copy count.
        self.copyCount = copyCount
        // Pinned.
        self.isPinned = isPinned
        // Page title.
        self.linkTitle = linkTitle
    }
}
