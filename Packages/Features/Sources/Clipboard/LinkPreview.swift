// Foundation provides URLSession.
import Foundation

/// A copied link's page title and icon (CLIP-06).
struct LinkPreview: Sendable, Equatable {
    /// The page's title.
    var title: String?
    /// A small PNG of the site's icon.
    var icon: Data?
}

/// Fetches page titles and icons for copied links (CLIP-06). Off by default: turning it on
/// contacts each copied link's site (PRD §11). Only HTTPS, no cookies, small reads.
enum LinkPreviewFetcher {
    /// Most bytes of a page read for its title.
    static let maxPageBytes = 256 * 1024
    /// Most bytes of an icon.
    static let maxIconBytes = 128 * 1024

    /// A session without cookies, caches or credentials.
    static let session: URLSession = {
        // Ephemeral: nothing written to disk.
        let configuration = URLSessionConfiguration.ephemeral
        // No cookies.
        configuration.httpCookieAcceptPolicy = .never
        // Don't send cookies either.
        configuration.httpShouldSetCookies = false
        // Short timeouts: previews are a nicety.
        configuration.timeoutIntervalForRequest = 8
        // Total time per resource.
        configuration.timeoutIntervalForResource = 15
        // The session.
        return URLSession(configuration: configuration)
    }()

    /// Fetches a preview, or nil on any failure.
    /// - Parameter link: The copied link.
    static func fetch(_ link: String) async -> LinkPreview? {
        // HTTPS only.
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https"
        else { return nil }
        // The page's first bytes.
        guard let html = await download(url, limit: maxPageBytes).flatMap({ decode($0) }) else { return nil }
        // Parse.
        let parsed = parse(html, base: url)
        // The icon: the page's own, or /favicon.ico.
        let iconURL = parsed.iconURL ?? URL(string: "/favicon.ico", relativeTo: url)?.absoluteURL
        // Download and shrink it.
        var icon: Data?
        // Only HTTPS icons.
        if let iconURL, iconURL.scheme == "https", let bytes = await download(iconURL, limit: maxIconBytes) {
            // Thumbnail.
            icon = ImageThumbnails.thumbnail(from: bytes, maxPixelSize: 64)
        }
        // Nothing found.
        guard parsed.title != nil || icon != nil else { return nil }
        // The preview.
        return LinkPreview(title: parsed.title, icon: icon)
    }

    /// Reads up to `limit` bytes of a URL.
    /// - Parameters:
    ///   - url: The URL.
    ///   - limit: Most bytes kept.
    private static func download(_ url: URL, limit: Int) async -> Data? {
        // A GET that says who we are without naming the user.
        var request = URLRequest(url: url)
        // Plain user agent.
        request.setValue("BetterNotchOut link preview", forHTTPHeaderField: "User-Agent")
        // Stream the bytes so a huge page isn't downloaded whole.
        guard let (bytes, response) = try? await session.bytes(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        // Collected bytes.
        var data = Data()
        // Read until the limit.
        do {
            // Each byte.
            for try await byte in bytes {
                // Keep it.
                data.append(byte)
                // Stop at the limit.
                if data.count >= limit { break }
            }
        } catch {
            // A cut connection still leaves what arrived.
        }
        // What arrived.
        return data.isEmpty ? nil : data
    }

    /// Decodes HTML bytes as UTF-8, falling back to Latin-1.
    /// - Parameter data: The bytes.
    private static func decode(_ data: Data) -> String? {
        // Most pages are UTF-8; Latin-1 never fails.
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// The title and icon link in an HTML page. Pure, so it's easy to test.
    /// - Parameters:
    ///   - html: The page's source (or its beginning).
    ///   - base: The page's URL, for relative icon links.
    static func parse(_ html: String, base: URL) -> (title: String?, iconURL: URL?) {
        // Open Graph title first (usually cleaner), then <title>.
        let title =
            metaContent(in: html, property: "og:title") ?? firstMatch(in: html, pattern: "<title[^>]*>([^<]*)</title>")
        // The icon link.
        let iconHref = linkHref(in: html)
        // Resolve relative to the page.
        let iconURL = iconHref.flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
        // Tidy the title.
        let tidied = title.map { ClipClassifier.tidy(decodeEntities($0)) }.flatMap { $0.isEmpty ? nil : $0 }
        // Both.
        return (tidied, iconURL)
    }

    /// The `content` of a `<meta property=…>` tag.
    /// - Parameters:
    ///   - html: The page.
    ///   - property: The property name.
    private static func metaContent(in html: String, property: String) -> String? {
        // property before content; the value is double- or single-quoted, so an apostrophe inside
        // double quotes doesn't end it.
        firstMatch(
            in: html,
            pattern: "<meta[^>]+property=[\"']\(property)[\"'][^>]+content=(?:\"([^\"]*)\"|'([^']*)')")
            // content before property.
            ?? firstMatch(
                in: html,
                pattern: "<meta[^>]+content=(?:\"([^\"]*)\"|'([^']*)')[^>]+property=[\"']\(property)[\"']")
    }

    /// The `href` of the first icon `<link>`.
    /// - Parameter html: The page.
    private static func linkHref(in html: String) -> String? {
        // rel before href.
        firstMatch(in: html, pattern: "<link[^>]+rel=[\"'][^\"']*icon[^\"']*[\"'][^>]+href=[\"']([^\"']+)[\"']")
            // href before rel.
            ?? firstMatch(in: html, pattern: "<link[^>]+href=[\"']([^\"']+)[\"'][^>]+rel=[\"'][^\"']*icon[^\"']*[\"']")
    }

    /// The first group that took part in the first match of a case-insensitive pattern.
    /// - Parameters:
    ///   - text: Where to look.
    ///   - pattern: A regular expression with one or more alternative groups.
    private static func firstMatch(in text: String, pattern: String) -> String? {
        // Compile (patterns are constants, so failure would be a bug; return nil rather than crash).
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        // Search.
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        // The groups after the whole match.
        for index in 1..<match.numberOfRanges {
            // A group that matched.
            if let range = Range(match.range(at: index), in: text) {
                // Its text.
                return String(text[range])
            }
        }
        // No group matched.
        return nil
    }

    /// Decodes the handful of HTML entities common in titles.
    /// - Parameter text: The raw text.
    static func decodeEntities(_ text: String) -> String {
        // Named and numeric entities seen in titles.
        let entities = [
            "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&#x27;": "'",
            "&nbsp;": " ", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…",
        ]
        // Replace each.
        return entities.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }
}
