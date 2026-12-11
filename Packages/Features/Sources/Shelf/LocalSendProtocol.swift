// Foundation provides JSON coding and URL.
import Foundation

/// A device's description in LocalSend protocol v2 (announcements, register, prepare-upload).
struct LocalSendDevice: Codable, Sendable, Equatable {
    /// The name people see.
    var alias: String
    /// The protocol version.
    var version: String
    /// The model, e.g. "Mac".
    var deviceModel: String?
    /// mobile, desktop, web, headless or server.
    var deviceType: String?
    /// A random identity for this run (HTTP mode).
    var fingerprint: String
    /// The HTTP port.
    var port: Int?
    /// "http" or "https".
    var `protocol`: String?
    /// Whether it serves downloads (we don't).
    var download: Bool?
    /// Present in multicast messages: true for announcements, false for replies.
    var announce: Bool?
}

/// One file offered in a prepare-upload request.
struct LocalSendFile: Codable, Sendable, Equatable {
    /// The sender's ID for it.
    var id: String
    /// Its name.
    var fileName: String
    /// Its size in bytes.
    var size: Int64
    /// Its MIME type.
    var fileType: String?
    /// Optional checksum.
    var sha256: String?
}

/// The body of POST /api/localsend/v2/prepare-upload.
struct LocalSendPrepareRequest: Codable, Sendable {
    /// Who's sending.
    var info: LocalSendDevice
    /// The files by ID.
    var files: [String: LocalSendFile]
}

/// The reply to prepare-upload: a session and one token per file.
struct LocalSendPrepareResponse: Codable, Sendable, Equatable {
    /// The session.
    var sessionId: String
    /// Tokens by file ID.
    var files: [String: String]
}

/// What the user is asked to accept.
struct LocalSendOffer: Sendable, Equatable {
    /// The sender's name.
    var alias: String
    /// The sender's model.
    var deviceModel: String?
    /// The files' names.
    var fileNames: [String]
    /// The total size.
    var totalBytes: Int64
}

/// LocalSend constants and helpers.
enum LocalSend {
    /// The default port, also the multicast port.
    static let port: UInt16 = 53317
    /// The multicast group.
    static let multicastHost = "224.0.0.167"
    /// The protocol version we speak.
    static let version = "2.1"
    /// The API prefix.
    static let apiPrefix = "/api/localsend/v2/"
    /// The most files one request may offer.
    static let maxFiles = 1000
    /// The largest JSON body read.
    static let maxJSONBytes = 1 << 20

    /// A safe file name: the last path component, without control characters, never "." or "..".
    /// - Parameter name: The name the sender gave.
    static func safeFileName(_ name: String) -> String {
        // Drop any folders (either slash) and control characters.
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        // Without control characters.
        let cleaned = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        // Trimmed.
        let trimmed = cleaned.trimmingCharacters(in: .whitespaces)
        // Never empty, ".", ".." or hidden-only.
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", trimmed.contains(where: { $0 != "." }) else {
            // A placeholder.
            return "Received file"
        }
        // Limit the length.
        return String(trimmed.prefix(200))
    }
}

/// The head of an HTTP/1.1 request.
struct HTTPRequestHead: Sendable, Equatable {
    /// GET, POST…
    var method: String
    /// The path without the query.
    var path: String
    /// Query parameters.
    var query: [String: String]
    /// Headers, names lower-cased.
    var headers: [String: String]

    /// The declared body length.
    var contentLength: Int? {
        // Parse the header.
        headers["content-length"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Whether the body is chunked (not supported; LocalSend clients send a length).
    var isChunked: Bool {
        // The header.
        headers["transfer-encoding"]?.lowercased().contains("chunked") == true
    }

    /// Parses a request head (everything before the blank line).
    /// - Parameter data: The bytes.
    static func parse(_ data: Data) -> HTTPRequestHead? {
        // As text (heads are ASCII).
        let text = String(decoding: data, as: UTF8.self)
        // Lines.
        let lines = text.components(separatedBy: "\r\n")
        // The request line.
        let parts = (lines.first ?? "").split(separator: " ")
        // METHOD TARGET VERSION.
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
        // The target as a URL to split path and query.
        guard let components = URLComponents(string: "http://localhost" + parts[1]) else { return nil }
        // The query.
        var query: [String: String] = [:]
        // Each item.
        for item in components.queryItems ?? [] {
            // First value wins.
            if query[item.name] == nil { query[item.name] = item.value ?? "" }
        }
        // The headers.
        var headers: [String: String] = [:]
        // Each header line.
        for line in lines.dropFirst() where !line.isEmpty {
            // Name: value.
            guard let colon = line.firstIndex(of: ":") else { return nil }
            // Lower-cased name.
            let name = line[..<colon].lowercased()
            // Trimmed value.
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Done.
        return HTTPRequestHead(
            method: String(parts[0]), path: components.path, query: query, headers: headers)
    }
}

/// An HTTP response.
struct HTTPResponse: Sendable, Equatable {
    /// The status code.
    var status: Int
    /// The body.
    var body = Data()

    /// A JSON response.
    /// - Parameters:
    ///   - value: The body.
    ///   - status: The code.
    static func json(_ value: some Encodable, status: Int = 200) -> HTTPResponse {
        // Encode (our own types always encode).
        HTTPResponse(status: status, body: (try? JSONEncoder().encode(value)) ?? Data())
    }

    /// The bytes on the wire; the connection closes afterwards.
    var serialized: Data {
        // The reason phrase.
        let reason = Self.reasons[status] ?? "Status"
        // The head.
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        // JSON bodies.
        if !body.isEmpty { head += "Content-Type: application/json\r\n" }
        // The length.
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        // Head and body.
        return Data(head.utf8) + body
    }

    /// Reason phrases for the codes used.
    static let reasons = [
        200: "OK", 204: "No Content", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 409: "Conflict",
        411: "Length Required", 413: "Payload Too Large", 429: "Too Many Requests", 500: "Internal Server Error",
    ]
}
