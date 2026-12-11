// Foundation provides URL and JSON coding.
import Foundation
// ImageIO provides downsampling.
import ImageIO
// NotchKit provides HTTPFetching.
import NotchKit

/// Company logos for the Stocks card, only when the user opts in (CAL-12). Each logo comes from
/// the company's own website (its touch icon or favicon), from a domain the user typed or a small
/// built-in list; the request sends nothing but the page address (PRD §11).
enum StockLogos {
    /// The pixel size logos are kept at: twice the largest size the card draws them.
    static let pixelSize = 64

    /// Domains for a few common tickers; the user can type others in Settings.
    static let knownDomains: [String: String] = [
        // Apple.
        "AAPL": "apple.com",
        // Microsoft.
        "MSFT": "microsoft.com",
        // Alphabet's two share classes.
        "GOOGL": "google.com", "GOOG": "google.com",
        // Amazon.
        "AMZN": "amazon.com",
        // Meta.
        "META": "meta.com",
        // Nvidia.
        "NVDA": "nvidia.com",
        // Tesla.
        "TSLA": "tesla.com",
        // Netflix.
        "NFLX": "netflix.com",
        // AMD.
        "AMD": "amd.com",
        // Intel.
        "INTC": "intel.com",
        // IBM.
        "IBM": "ibm.com",
        // Oracle.
        "ORCL": "oracle.com",
        // Salesforce.
        "CRM": "salesforce.com",
        // Adobe.
        "ADBE": "adobe.com",
        // Disney.
        "DIS": "disney.com",
        // Visa.
        "V": "visa.com",
        // Mastercard.
        "MA": "mastercard.com",
        // Walmart.
        "WMT": "walmart.com",
        // Nike.
        "NKE": "nike.com",
        // Spotify.
        "SPOT": "spotify.com",
        // Shopify.
        "SHOP": "shopify.com",
        // Uber.
        "UBER": "uber.com",
        // PayPal.
        "PYPL": "paypal.com",
    ]

    /// A bare host name from what the user typed: "https://www.Apple.com/us" → "www.apple.com";
    /// nil when it isn't a plausible domain.
    /// - Parameter text: What the user typed.
    static func normalizedDomain(_ text: String) -> String? {
        // Trimmed and lowercased.
        var host = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Drop a scheme.
        if let range = host.range(of: "://") { host = String(host[range.upperBound...]) }
        // Drop a path, query or port.
        if let end = host.firstIndex(where: { "/?#:".contains($0) }) { host = String(host[..<end]) }
        // Letters, digits, dots and hyphens only.
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
        // A dot between real labels, nothing else.
        guard host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."), host.allSatisfy({ allowed.contains($0) })
        else { return nil }
        // Clean.
        return host
    }

    /// The domain to fetch a ticker's logo from: the user's, else the built-in one.
    /// - Parameters:
    ///   - symbol: The ticker.
    ///   - custom: Domains the user typed, by ticker.
    static func domain(for symbol: String, custom: [String: String]) -> String? {
        // The user's choice wins.
        if let typed = custom[symbol], let domain = normalizedDomain(typed) { return domain }
        // Else the list.
        return knownDomains[symbol]
    }

    /// Where to look on a domain, best first: the touch icon (large PNG), then the favicon.
    /// - Parameter domain: A normalized domain.
    static func urls(for domain: String) -> [URL] {
        // Both well-known paths.
        ["apple-touch-icon.png", "favicon.ico"].compactMap { URL(string: "https://\(domain)/\($0)") }
    }

    /// Reads the user's domains from their setting.
    /// - Parameter json: The saved JSON, a ticker-to-domain map.
    static func decodeDomains(_ json: String) -> [String: String] {
        // Nothing saved yet.
        guard !json.isEmpty else { return [:] }
        // A damaged value reads as none.
        return (try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))) ?? [:]
    }

    /// The user's domains as JSON, for saving.
    /// - Parameter domains: Ticker to domain.
    static func encodeDomains(_ domains: [String: String]) -> String {
        // Encode with sorted keys so the saved value is stable.
        let encoder = JSONEncoder()
        // Stable order.
        encoder.outputFormatting = .sortedKeys
        // Encode; a failure (which plain strings can't cause) saves nothing.
        guard let data = try? encoder.encode(domains) else { return "" }
        // JSON is UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }

    /// The first image found on a domain, downsampled with ImageIO to the size the card needs,
    /// as PNG data; nil when the site has none.
    /// - Parameters:
    ///   - domain: A normalized domain.
    ///   - fetcher: Sends the requests.
    static func logo(on domain: String, fetcher: any HTTPFetching) async -> Data? {
        // Each place in turn.
        for url in urls(for: domain) {
            // A missing file or a refused request moves on.
            guard let data = try? await fetcher.successfulData(for: URLRequest(url: url)) else { continue }
            // Only real images count (some sites answer HTML pages for missing icons).
            if let small = downsample(data) { return small }
        }
        // Nothing usable.
        return nil
    }

    /// An image shrunk to the card's size, as PNG data; nil when the data isn't an image.
    /// - Parameter data: The downloaded file.
    static func downsample(_ data: Data) -> Data? {
        // Read without decoding the whole image.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // A thumbnail no larger than needed, made even when the file has none.
        let options: [CFString: Any] = [
            // Make one from the full image.
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // The longest side.
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
            // Keep the orientation right.
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        // The largest image in the file (favicons hold several sizes).
        let index = largestImageIndex(in: source)
        // Make it.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            // Not an image.
            return nil
        }
        // Where the PNG goes.
        let output = NSMutableData()
        // A PNG writer.
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            // PNG is always available; this guards against the impossible.
            return nil
        }
        // Add the image.
        CGImageDestinationAddImage(destination, image, nil)
        // Write it.
        guard CGImageDestinationFinalize(destination) else { return nil }
        // The bytes.
        return output as Data
    }

    /// The index of the widest image in a file.
    /// - Parameter source: The image source.
    static func largestImageIndex(in source: CGImageSource) -> Int {
        // How many images it holds.
        let count = CGImageSourceGetCount(source)
        // The best so far.
        var best = (index: 0, width: 0)
        // Each image.
        for index in 0..<count {
            // Its properties.
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            // Its width.
            let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
            // Wider wins.
            if width > best.width { best = (index, width) }
        }
        // The widest.
        return best.index
    }
}
