// Foundation provides Bundle and URL.
import Foundation
// Security reads the app's own signature.
import Security

/// Facts about this copy of the app that decide whether macOS keeps its permissions.
public struct AppCopy: Equatable, Sendable {
    /// Where the app runs from.
    public enum Place: String, Sendable {
        /// The Applications folder, the one place macOS expects an app.
        case applications = "the Applications folder"
        /// Somewhere else, such as Downloads or a build folder.
        case elsewhere = "another folder"
        /// A hidden read-only copy macOS makes of an app that's opened right after its download.
        case translocated = "a temporary copy made by macOS"
    }

    /// Who signed the app, as far as macOS cares.
    public enum Signature: String, Sendable {
        /// With a certificate: permissions survive an update signed with the same one.
        case certificate = "a certificate"
        /// Without one: macOS takes every build for a new app.
        case adHoc = "ad hoc"
        /// Not at all, or it can't be read.
        case none = "none"
    }

    /// Where it runs from.
    public let place: Place
    /// How it's signed.
    public let signature: Signature

    /// Describes a copy.
    /// - Parameters:
    ///   - place: Where it runs from.
    ///   - signature: How it's signed.
    public init(place: Place, signature: Signature) {
        // Kept.
        self.place = place
        // Kept.
        self.signature = signature
    }

    /// The copy that's running.
    public static let current = AppCopy(place: place(of: Bundle.main.bundleURL), signature: signatureOfThisApp())

    /// Where an app is.
    /// - Parameters:
    ///   - bundle: The app.
    ///   - home: The user's home folder, which may have an Applications folder of its own.
    static func place(of bundle: URL, home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> Place {
        // Its path without links.
        let path = bundle.resolvingSymlinksInPath().path
        // macOS's own name for the folder of such copies.
        if path.contains("/AppTranslocation/") { return .translocated }
        // For everybody, or for this user.
        let folders = ["/Applications/", home.appendingPathComponent("Applications").path + "/"]
        // In one of them, or in a folder inside.
        return folders.contains { path.hasPrefix($0) } ? .applications : .elsewhere
    }

    /// Reads the running app's signature.
    private static func signatureOfThisApp() -> Signature {
        // The running program.
        var running: SecCode?
        // Its file.
        var file: SecStaticCode?
        // What the signature says.
        var details: CFDictionary?
        // One after the other.
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
            SecCodeCopyStaticCode(running, [], &file) == errSecSuccess, let file,
            SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess, let details = details as? [CFString: Any]
        else { return .none }
        // A certificate comes with the signature.
        if let chain = details[kSecCodeInfoCertificates] as? [Any], !chain.isEmpty { return .certificate }
        // A signature without one, or none.
        return details[kSecCodeInfoIdentifier] == nil ? .none : .adHoc
    }
}
