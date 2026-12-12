// AppKit provides NSSharingService.
import AppKit

/// AirDrop from the shelf, and recognizing files that arrived by AirDrop (FILE-02).
enum AirDrop {
    /// Whether AirDrop can send these files (AirDrop on, files readable).
    /// - Parameter urls: The files.
    @MainActor
    static func canSend(_ urls: [URL]) -> Bool {
        // macOS's AirDrop service.
        NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: urls) ?? false
    }

    /// Opens macOS's AirDrop sheet for the files; the user picks the device there.
    /// - Parameter urls: The files.
    @MainActor
    static func send(_ urls: [URL]) {
        // The service shows its own device picker.
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
    }

    /// The app that downloaded a file, from its quarantine attribute ("sharingd" for AirDrop).
    /// - Parameter url: The file.
    static func quarantineAgent(of url: URL) -> String? {
        // The attribute's name.
        let name = "com.apple.quarantine"
        // Its size.
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        // Missing.
        guard size > 0, size < 4096 else { return nil }
        // Room for it.
        var buffer = [UInt8](repeating: 0, count: size)
        // Read.
        let read = getxattr(url.path, name, &buffer, size, 0, 0)
        // Failed.
        guard read > 0 else { return nil }
        // Parse.
        return agent(fromQuarantine: String(decoding: buffer.prefix(read), as: UTF8.self))
    }

    /// The agent field of a quarantine value: "flags;time;agent;uuid".
    /// - Parameter value: The attribute's text.
    static func agent(fromQuarantine value: String) -> String? {
        // Fields.
        let fields = value.split(separator: ";", omittingEmptySubsequences: false)
        // The third one.
        guard fields.count >= 3, !fields[2].isEmpty else { return nil }
        // As text.
        return String(fields[2])
    }

    /// Whether a quarantine agent means AirDrop.
    /// - Parameter agent: The agent.
    static func isAirDropAgent(_ agent: String?) -> Bool {
        // sharingd receives AirDrop files.
        agent == "sharingd" || agent == "AirDrop"
    }
}
