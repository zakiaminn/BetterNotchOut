// Foundation provides XMLParser and URLRequest.
import Foundation
// NotchKit provides the web-request protocol.
import NotchKit

/// A small XML element tree, enough to read WebDAV multistatus answers.
final class XMLNode {
    /// The element's namespace URI ("DAV:").
    let namespace: String
    /// Its local name ("href").
    let name: String
    /// Its text, trimmed.
    var text = ""
    /// Its attributes by name.
    var attributes: [String: String] = [:]
    /// Its child elements, in order.
    var children: [XMLNode] = []

    /// Creates an element.
    /// - Parameters:
    ///   - namespace: The namespace URI.
    ///   - name: The local name.
    init(namespace: String, name: String) {
        // Store the namespace.
        self.namespace = namespace
        // Store the name.
        self.name = name
    }

    /// The first direct child with a name, in any namespace unless one is given.
    /// - Parameters:
    ///   - name: The local name.
    ///   - namespace: The namespace, or nil for any.
    func child(_ name: String, _ namespace: String? = nil) -> XMLNode? {
        // Linear search.
        children.first { $0.name == name && (namespace == nil || $0.namespace == namespace) }
    }

    /// Every descendant (depth first) with a name, in any namespace unless one is given.
    /// - Parameters:
    ///   - name: The local name.
    ///   - namespace: The namespace, or nil for any.
    func descendants(_ name: String, _ namespace: String? = nil) -> [XMLNode] {
        // Matches among the children and their subtrees.
        children.flatMap { child -> [XMLNode] in
            // The child itself when it matches.
            let own = child.name == name && (namespace == nil || child.namespace == namespace) ? [child] : []
            // Then its subtree.
            return own + child.descendants(name, namespace)
        }
    }

    /// Parses an XML document into a tree; nil when it isn't well-formed.
    /// - Parameter data: The document.
    static func parse(_ data: Data) -> XMLNode? {
        // The parser, with namespaces resolved.
        let parser = XMLParser(data: data)
        // Report namespace URIs and local names.
        parser.shouldProcessNamespaces = true
        // The delegate that builds the tree.
        let builder = XMLTreeBuilder()
        // Attach it.
        parser.delegate = builder
        // Parse; failures mean no tree.
        guard parser.parse() else { return nil }
        // The document element.
        return builder.root.children.first
    }
}

/// Builds an `XMLNode` tree from parser callbacks.
private final class XMLTreeBuilder: NSObject, XMLParserDelegate {
    /// A synthetic root holding the document element.
    let root = XMLNode(namespace: "", name: "#document")
    /// The open elements, innermost last.
    private var stack: [XMLNode] = []

    /// Starts with the root open.
    override init() {
        // NSObject's initializer.
        super.init()
        // The root is open.
        stack = [root]
    }

    /// Opens an element.
    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        // The new element.
        let node = XMLNode(namespace: namespaceURI ?? "", name: elementName)
        // Keep its attributes (a component's NAME, for example).
        node.attributes = attributeDict
        // Attach it to its parent.
        stack.last?.children.append(node)
        // It's now open.
        stack.append(node)
    }

    /// Adds text to the open element.
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // Text belongs to the innermost element.
        stack.last?.text += string
    }

    /// Adds CDATA (calendar data is often wrapped in it) to the open element.
    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        // Decode as UTF-8 text.
        stack.last?.text += String(decoding: block, as: UTF8.self)
    }

    /// Closes an element.
    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        // Trim its text now that it's complete.
        if let node = stack.last { node.text = node.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        // Close it.
        _ = stack.popLast()
    }
}

/// One calendar found on a CalDAV server.
struct CalDAVCalendar: Equatable, Sendable {
    /// The calendar collection's URL.
    let url: URL
    /// Its display name.
    let title: String
    /// Its color as "#RRGGBB", if the server gives one.
    let colorHex: String?
}

/// Reads calendars and events from a CalDAV server (RFC 4791) with a username and password
/// (an app-specific password for iCloud, Fastmail and the like) (CAL-03). Read-only.
struct CalDAVClient: Sendable {
    /// The WebDAV namespace.
    static let dav = "DAV:"
    /// The CalDAV namespace.
    static let caldav = "urn:ietf:params:xml:ns:caldav"

    /// The URL the user entered (any URL on the server works for discovery).
    let serverURL: URL
    /// The username.
    let username: String
    /// The password, from the Keychain.
    let password: String
    /// Sends the requests.
    let http: any HTTPFetching

    /// A WebDAV request with Basic authentication and an XML body.
    /// - Parameters:
    ///   - method: PROPFIND or REPORT.
    ///   - url: The resource.
    ///   - depth: The Depth header.
    ///   - body: The XML body.
    func request(_ method: String, _ url: URL, depth: Int, body: String) -> URLRequest {
        // The request.
        var request = URLRequest(url: url)
        // WebDAV method.
        request.httpMethod = method
        // How deep the server looks.
        request.setValue(String(depth), forHTTPHeaderField: "Depth")
        // XML in.
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        // Basic authentication, sent only over the connection the user configured.
        let credentials = Data("\(username):\(password)".utf8).base64EncodedString()
        // The header.
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        // The body.
        request.httpBody = Data(body.utf8)
        // Done.
        return request
    }

    /// Sends a WebDAV request and parses the multistatus answer.
    /// - Parameters:
    ///   - method: PROPFIND or REPORT.
    ///   - url: The resource.
    ///   - depth: The Depth header.
    ///   - body: The XML body.
    func multistatus(_ method: String, _ url: URL, depth: Int, body: String) async throws -> XMLNode {
        // Send it; WebDAV success is 207 Multi-Status (any 2xx passes).
        let data = try await http.successfulData(for: request(method, url, depth: depth, body: body))
        // Parse the XML.
        guard let root = XMLNode.parse(data), root.name == "multistatus" else {
            // Not WebDAV.
            throw HTTPError.unreadable("not a WebDAV answer")
        }
        // Done.
        return root
    }

    /// Resolves an href from an answer against the server.
    /// - Parameter href: An absolute or server-relative href.
    func resolve(_ href: String) -> URL? {
        // Relative to the server URL (absolute hrefs replace it).
        URL(string: href, relativeTo: serverURL)?.absoluteURL
    }

    /// Finds the user's calendars: principal, then calendar home, then its event calendars.
    func calendars() async throws -> [CalDAVCalendar] {
        // Ask for the current user's principal.
        let principalAnswer = try await multistatus(
            "PROPFIND", serverURL, depth: 0,
            body: #"<d:propfind xmlns:d="DAV:"><d:prop><d:current-user-principal/></d:prop></d:propfind>"#)
        // Its href.
        guard
            let principalHref = principalAnswer.descendants("current-user-principal", Self.dav).first?
                .child("href", Self.dav)?.text,
            let principal = resolve(principalHref)
        else { throw HTTPError.unreadable("no principal") }
        // Ask the principal for its calendar home.
        let homeAnswer = try await multistatus(
            "PROPFIND", principal, depth: 0,
            body:
                #"<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:prop><c:calendar-home-set/></d:prop></d:propfind>"#
        )
        // Its href.
        guard
            let homeHref = homeAnswer.descendants("calendar-home-set", Self.caldav).first?.child("href", Self.dav)?
                .text,
            let home = resolve(homeHref)
        else { throw HTTPError.unreadable("no calendar home") }
        // List the home's collections.
        let listing = try await multistatus(
            "PROPFIND", home, depth: 1,
            body:
                #"<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:a="http://apple.com/ns/ical/"><d:prop><d:resourcetype/><d:displayname/><a:calendar-color/><c:supported-calendar-component-set/></d:prop></d:propfind>"#
        )
        // Keep calendar collections that hold events.
        return listing.children.filter { $0.name == "response" }.compactMap { response in
            // The collection's href.
            guard let href = response.child("href", Self.dav)?.text, let url = resolve(href) else { return nil }
            // Only calendars.
            guard response.descendants("resourcetype", Self.dav).first?.child("calendar", Self.caldav) != nil else {
                // Not a calendar (the home itself, an inbox, an address book…).
                return nil
            }
            // Component types it holds ("VEVENT", "VTODO"); none listed means any.
            let components = response.descendants("comp", Self.caldav).compactMap { $0.attributes["name"] }
            // Skip reminder-only lists.
            guard components.isEmpty || components.contains("VEVENT") else { return nil }
            // Its name, or the last path component.
            let title = response.descendants("displayname", Self.dav).first?.text ?? ""
            // Its color.
            let color = response.descendants("calendar-color").first.flatMap { ICSParser.normalizedHex($0.text) }
            // Done.
            return CalDAVCalendar(url: url, title: title.isEmpty ? url.lastPathComponent : title, colorHex: color)
        }
    }

    /// Fetches the events of one calendar that touch an interval, as calendar files.
    /// - Parameters:
    ///   - calendar: The calendar.
    ///   - interval: The window.
    func events(in calendar: CalDAVCalendar, interval: DateInterval) async throws -> [ICSCalendar] {
        // CalDAV writes time ranges in UTC.
        let formatter = DateFormatter()
        // Fixed format.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // UTC.
        formatter.timeZone = TimeZone(identifier: "UTC")
        // iCalendar UTC date-time.
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        // The range's ends.
        let start = formatter.string(from: interval.start)
        // End.
        let end = formatter.string(from: interval.end)
        // A calendar-query for events overlapping the range.
        let body = """
            <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">\
            <d:prop><d:getetag/><c:calendar-data/></d:prop>\
            <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">\
            <c:time-range start="\(start)" end="\(end)"/>\
            </c:comp-filter></c:comp-filter></c:filter></c:calendar-query>
            """
        // Ask the calendar.
        let answer = try await multistatus("REPORT", calendar.url, depth: 1, body: body)
        // Parse each event resource's calendar data.
        return answer.descendants("calendar-data", Self.caldav).map { ICSParser.parse($0.text) }
    }
}
