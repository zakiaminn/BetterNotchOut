// Foundation provides URL, UUID and JSON coding.
import Foundation
// NotchKit provides SettingKey.
import NotchKit

/// The Quick Actions card's settings (HOME-07).
enum QuickActionsSettings {
    /// The actions, in order, as JSON (`[QuickAction]`).
    static let actions = SettingKey<String>("quickactions.actions", default: "")
}

/// The Saved Links card's settings (HOME-07).
enum SavedLinksSettings {
    /// The links, in order, as JSON (`[SavedLink]`).
    static let links = SettingKey<String>("savedlinks.links", default: "")
}

/// What a quick action opens.
enum QuickActionKind: String, Codable, CaseIterable, Sendable {
    /// A web page, such as `example.com`.
    case link
    /// An app's own URL, such as `obsidian://open?vault=Notes`.
    case appURL
    /// An app, by bundle ID, such as `com.apple.Notes`.
    case app
    /// One of the user's shortcuts, by name, through the Shortcuts app.
    case shortcut

    /// The kind's name in Settings.
    var label: String {
        // One name per kind.
        switch self {
        // Web page.
        case .link: String(localized: "Link", bundle: .module)
        // App URL.
        case .appURL: String(localized: "App URL", bundle: .module)
        // App.
        case .app: String(localized: "App", bundle: .module)
        // Shortcut.
        case .shortcut: String(localized: "Shortcut", bundle: .module)
        }
    }

    /// What the target field asks for.
    var targetPlaceholder: String {
        // One hint per kind.
        switch self {
        // A web address.
        case .link: String(localized: "example.com", bundle: .module)
        // An app's URL.
        case .appURL: String(localized: "app://path", bundle: .module)
        // A bundle ID.
        case .app: String(localized: "com.example.App", bundle: .module)
        // A shortcut's name.
        case .shortcut: String(localized: "Shortcut name", bundle: .module)
        }
    }

    /// The symbol a new action of this kind starts with.
    var defaultSymbol: String {
        // One symbol per kind.
        switch self {
        // A globe for the web.
        case .link: "globe"
        // A chain link for app URLs.
        case .appURL: "link"
        // An app tile.
        case .app: "app"
        // Layers, like the Shortcuts tab.
        case .shortcut: "square.2.layers.3d"
        }
    }
}

/// One button on the Quick Actions card.
struct QuickAction: Codable, Equatable, Identifiable, Sendable {
    /// Stable key, so edits keep the button's place.
    var id: UUID
    /// The button's label.
    var title: String
    /// The button's SF Symbol.
    var systemImage: String
    /// What it opens.
    var kind: QuickActionKind
    /// The address, app URL, bundle ID or shortcut name, as typed.
    var target: String

    /// Creates an action.
    /// - Parameters:
    ///   - id: Stable key; a new one by default.
    ///   - title: The label.
    ///   - systemImage: The SF Symbol; the kind's default when empty.
    ///   - kind: What it opens.
    ///   - target: The address, app URL, bundle ID or shortcut name.
    init(id: UUID = UUID(), title: String, systemImage: String = "", kind: QuickActionKind, target: String) {
        // Store the key.
        self.id = id
        // Store the label.
        self.title = title
        // The symbol, or the kind's own.
        self.systemImage = systemImage.isEmpty ? kind.defaultSymbol : systemImage
        // Store the kind.
        self.kind = kind
        // Store the target.
        self.target = target
    }

    /// What clicking it opens, or nil when the target can't be opened.
    var launch: QuickLaunch? {
        // Worked out from the kind and the target.
        QuickLinks.launch(kind: kind, target: target)
    }

    /// The label to show: the user's own, or the target when they left it empty.
    var displayTitle: String {
        // The trimmed label.
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        // Blank labels fall back to the target.
        return trimmed.isEmpty ? target : trimmed
    }

    /// The symbols offered for actions in Settings.
    static let symbolChoices = [
        // The web and links.
        "globe", "link", "safari", "bookmark", "star",
        // Apps and tools.
        "app", "terminal", "folder", "doc", "gearshape", "magnifyingglass",
        // Communication.
        "envelope", "message", "bubble.left", "calendar",
        // Media and shopping.
        "music.note", "cart",
        // Automation.
        "square.2.layers.3d", "bolt", "house",
    ]
}

/// One link on the Saved Links card: a title and an address, opened in the browser. Nothing is
/// fetched for it (no favicons, no previews).
struct SavedLink: Codable, Equatable, Identifiable, Sendable {
    /// Stable key, so edits keep the link's place.
    var id: UUID
    /// The link's name.
    var title: String
    /// The address, as typed.
    var address: String

    /// Creates a link.
    /// - Parameters:
    ///   - id: Stable key; a new one by default.
    ///   - title: The name.
    ///   - address: The address.
    init(id: UUID = UUID(), title: String, address: String) {
        // Store the key.
        self.id = id
        // Store the name.
        self.title = title
        // Store the address.
        self.address = address
    }

    /// The web address to open, or nil when it isn't a web address.
    var url: URL? {
        // Web pages only.
        QuickLinks.webURL(address)
    }

    /// The name to show: the user's own, or the site's host when they left it empty.
    var displayTitle: String {
        // The trimmed name.
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        // A name was given.
        guard trimmed.isEmpty else { return trimmed }
        // The host, or the address as typed.
        return url.map(QuickLinks.displayHost) ?? address
    }
}

/// What a quick action or saved link opens.
enum QuickLaunch: Equatable, Sendable {
    /// A URL, handed to whichever app handles its scheme.
    case url(URL)
    /// An app, by bundle ID.
    case application(bundleID: String)
}

/// Turns what the user typed into something that can be opened.
enum QuickLinks {
    /// What clicking an action opens, or nil when the target can't be opened.
    /// - Parameters:
    ///   - kind: What the action opens.
    ///   - target: The address, app URL, bundle ID or shortcut name.
    static func launch(kind: QuickActionKind, target: String) -> QuickLaunch? {
        // Pick by kind.
        switch kind {
        // A web page.
        case .link: webURL(target).map(QuickLaunch.url)
        // An app's URL.
        case .appURL: appURL(target).map(QuickLaunch.url)
        // An app.
        case .app: bundleID(target).map { QuickLaunch.application(bundleID: $0) }
        // A shortcut, through the Shortcuts app's URL scheme.
        case .shortcut: shortcutURL(name: target).map(QuickLaunch.url)
        }
    }

    /// A web address, with `https://` added when no scheme was typed; nil for anything that isn't
    /// an http or https address with a host.
    /// - Parameter text: What the user typed.
    static func webURL(_ text: String) -> URL? {
        // Spaces around it don't count.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing typed.
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        // A scheme without slashes ("mailto:…") isn't a web page; "host:8080" is a host and port.
        let hasOtherScheme =
            trimmed.firstMatch(of: /^[A-Za-z][A-Za-z0-9+.\-]*:/) != nil
            && trimmed.wholeMatch(of: /[^\/:]+:\d+([\/?#].*)?/) == nil
        // Not a web page.
        guard trimmed.contains("://") || !hasOtherScheme else { return nil }
        // "example.com" means "https://example.com".
        let full = trimmed.contains("://") ? trimmed : "https://" + trimmed
        // Parse it.
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased() else { return nil }
        // Only web pages, only with a host, and never with a user name hidden before the host.
        guard ["http", "https"].contains(scheme), let host = url.host(), !host.isEmpty, url.user() == nil else {
            // Not a web page.
            return nil
        }
        // Good.
        return url
    }

    /// An app URL such as `obsidian://open?vault=Notes`; nil without a scheme, or for file URLs
    /// (opening files isn't what this is for).
    /// - Parameter text: What the user typed.
    static func appURL(_ text: String) -> URL? {
        // Spaces around it don't count.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Parse it.
        guard !trimmed.isEmpty, let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            // Not a URL.
            return nil
        }
        // A real scheme (it starts with a letter), and never a file.
        guard scheme != "file", scheme.first?.isLetter == true else { return nil }
        // Good.
        return url
    }

    /// A bundle ID such as `com.apple.Notes`; nil when it has characters a bundle ID can't have.
    /// - Parameter text: What the user typed.
    static func bundleID(_ text: String) -> String? {
        // Spaces around it don't count.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Letters, digits, dots and hyphens only, with at least one dot.
        guard trimmed.contains("."), trimmed.wholeMatch(of: /[A-Za-z0-9.\-]+/) != nil else { return nil }
        // Good.
        return trimmed
    }

    /// The Shortcuts app's URL that runs a shortcut by name: `shortcuts://run-shortcut?name=…`.
    /// - Parameter name: The shortcut's name.
    static func shortcutURL(name: String) -> URL? {
        // Spaces around it don't count.
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing typed.
        guard !trimmed.isEmpty else { return nil }
        // Only RFC 3986's unreserved characters stay as they are; "&", "=", "+" and spaces are escaped.
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        // Escape the name.
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        // The URL.
        return URL(string: "shortcuts://run-shortcut?name=" + encoded)
    }

    /// A URL's host without a leading "www.", for labels.
    /// - Parameter url: The URL.
    static func displayHost(_ url: URL) -> String {
        // The host, or the whole address when there's none.
        let host = url.host() ?? url.absoluteString
        // Drop "www.".
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Reads and writes lists saved as JSON in a setting.
enum JSONList {
    /// The list in a saved JSON string; empty or unreadable text means an empty list.
    /// - Parameters:
    ///   - type: The element type.
    ///   - json: The saved text.
    static func decode<Element: Decodable>(_ type: Element.Type, from json: String) -> [Element] {
        // Nothing saved yet.
        guard !json.isEmpty else { return [] }
        // Decode, treating damaged text as an empty list rather than an error.
        return (try? JSONDecoder().decode([Element].self, from: Data(json.utf8))) ?? []
    }

    /// The JSON string to save for a list; an empty list saves as nothing.
    /// - Parameter list: The list, in order.
    static func encode<Element: Encodable>(_ list: [Element]) -> String {
        // Nothing to save.
        guard !list.isEmpty else { return "" }
        // Stable key order keeps the saved text tidy.
        let encoder = JSONEncoder()
        // Sorted keys.
        encoder.outputFormatting = [.sortedKeys]
        // Encoding plain strings and UUIDs can't fail; fall back to nothing just in case.
        guard let data = try? encoder.encode(list) else { return "" }
        // UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }
}

/// Reordering for the lists edited in Settings.
extension Array where Element: Identifiable {
    /// A copy with one element moved up (negative offset) or down (positive), kept inside the list.
    /// - Parameters:
    ///   - id: The element to move.
    ///   - offset: How many places to move it.
    func shifting(_ id: Element.ID, by offset: Int) -> [Element] {
        // Where it is now.
        guard let index = firstIndex(where: { $0.id == id }) else { return self }
        // Where it goes, never past either end.
        let target = Swift.min(Swift.max(index + offset, 0), count - 1)
        // Already there.
        guard target != index else { return self }
        // A copy to change.
        var copy = self
        // Take it out.
        let element = copy.remove(at: index)
        // Put it back at its new place.
        copy.insert(element, at: target)
        // Done.
        return copy
    }
}
