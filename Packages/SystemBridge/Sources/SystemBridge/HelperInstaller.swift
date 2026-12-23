// Foundation provides property lists and text.
import Foundation
// HelperInterface provides the helper's names.
import HelperInterface
// Security reads code signatures.
import Security

/// Reads who signed a program, as a requirement macOS can check another program against.
enum CodeIdentity {
    /// The running app's own requirement, or nil for unsigned code (tests).
    ///
    /// With a certificate it names the app and its signer, so it stays the same across updates.
    /// Without one it's the fingerprint of exactly this build.
    static func requirementOfThisApp() -> String? {
        // The running program.
        var code: SecCode?
        // Asked.
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        // Its file.
        var file: SecStaticCode?
        // Asked.
        guard SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file else { return nil }
        // Its requirement.
        return requirement(of: file)
    }

    /// A program file's requirement, or nil when it's missing, unsigned or damaged.
    /// - Parameter url: The program.
    static func requirement(of url: URL) -> String? {
        // The file.
        var file: SecStaticCode?
        // Opened, and whole.
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &file) == errSecSuccess, let file,
            SecStaticCodeCheckValidity(file, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess
        else { return nil }
        // Its requirement.
        return requirement(of: file)
    }

    /// A signed file's own requirement as text.
    /// - Parameter file: The file.
    private static func requirement(of file: SecStaticCode) -> String? {
        // The requirement.
        var requirement: SecRequirement?
        // Asked.
        guard SecCodeCopyDesignatedRequirement(file, [], &requirement) == errSecSuccess, let requirement else {
            return nil
        }
        // As text.
        var text: CFString?
        // Asked.
        return SecRequirementCopyString(requirement, [], &text) == errSecSuccess ? text as String? : nil
    }
}

/// Whether the helper is there.
public enum HelperInstallation: Equatable, Sendable {
    /// It isn't, and this copy of the app was built without it.
    case unavailable
    /// It isn't.
    case missing
    /// It is, but from another build of the app, so it won't listen to this one.
    case outdated
    /// It is.
    case installed
}

/// Puts the helper in place and takes it away again.
///
/// Both run one fixed script as root, through macOS's own password prompt: the app never sees the
/// password. The script contains no text from anywhere but this file and the app's signature.
struct HelperInstaller: Sendable {
    /// Where the app carries its copy of the helper.
    static let bundledPath = "Contents/Library/LaunchServices/\(HelperIdentity.label)"
    /// What AppleScript answers when the user closes the prompt.
    static let cancelledCode = "-128"

    /// The helper inside the app.
    let tool: URL
    /// What programs must meet to be listened to: this app.
    let clientRequirement: String?

    /// Creates an installer for the running app.
    init() {
        // Its copy of the helper.
        tool = Bundle.main.bundleURL.appendingPathComponent(Self.bundledPath)
        // Its signature.
        clientRequirement = CodeIdentity.requirementOfThisApp()
    }

    /// Creates an installer (tests).
    /// - Parameters:
    ///   - tool: The helper to install.
    ///   - clientRequirement: What programs must meet.
    init(tool: URL, clientRequirement: String?) {
        // Kept.
        self.tool = tool
        // Kept.
        self.clientRequirement = clientRequirement
    }

    /// Whether the helper is there and listens to this app.
    /// - Parameters:
    ///   - job: The launchd job's file.
    ///   - installed: The installed helper.
    func installation(
        job: URL = URL(fileURLWithPath: HelperIdentity.jobPath),
        installed: URL = URL(fileURLWithPath: HelperIdentity.toolPath)
    ) -> HelperInstallation {
        // Its job, which anyone may read.
        guard let data = try? Data(contentsOf: job), FileManager.default.fileExists(atPath: installed.path) else {
            // It can only be installed from a copy the app carries.
            return FileManager.default.fileExists(atPath: tool.path) ? .missing : .unavailable
        }
        // What it was told at installation.
        let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        // Its arguments.
        let arguments = list?["ProgramArguments"] as? [String] ?? []
        // The requirement follows its name.
        let requirement = arguments.firstIndex(of: HelperIdentity.requirementArgument)
            .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        // Made for this app, and the same helper this app carries.
        let matches =
            requirement != nil && requirement == clientRequirement
            && CodeIdentity.requirement(of: installed) == CodeIdentity.requirement(of: tool)
        // The answer.
        return matches ? .installed : .outdated
    }

    /// Asks macOS to run a script as root; macOS shows its password prompt.
    /// - Parameters:
    ///   - script: The script.
    ///   - reason: What the prompt says.
    static func runAsRoot(_ script: String, reason: String) async throws {
        // AppleScript's own way to ask; the script and the reason are passed as arguments, never
        // pasted into the AppleScript.
        let program = [
            "on run argv",
            "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
            "end run",
        ]
        // Each line, then both arguments.
        let arguments = program.flatMap { ["-e", $0] } + [script, reason]
        // Asked.
        guard let result = await SystemTool.run("/usr/bin/osascript", arguments) else { throw HelperFailure.refused }
        // Done.
        guard result.status != 0 else { return }
        // The user closed the prompt, or the script failed.
        throw result.output.contains(cancelledCode) ? CancellationError() : HelperFailure.refused
    }

    /// The launchd job: started on demand, at startup (to undo what a crash left) and after a crash.
    /// - Parameters:
    ///   - requirement: What programs must meet.
    ///   - app: The installing app's bundle identifier; builds from source and releases differ.
    static func job(
        clientRequirement requirement: String,
        app: String = Bundle.main.bundleIdentifier ?? "io.github.zakiaminn.betternotchout"
    ) throws -> Data {
        // The job's description.
        let job: [String: Any] = [
            // Its name.
            "Label": HelperIdentity.label,
            // The helper, and whom to listen to.
            "ProgramArguments": [HelperIdentity.toolPath, HelperIdentity.requirementArgument, requirement],
            // Started when the app connects.
            "MachServices": [HelperIdentity.label: true],
            // Once at startup; it ends by itself when there's nothing to do.
            "RunAtLoad": true,
            // Again if it crashes, so it can undo what it was doing.
            "KeepAlive": ["SuccessfulExit": false],
            // Shown under the app's name in System Settings.
            "AssociatedBundleIdentifiers": [app],
        ]
        // As a property list.
        return try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
    }

    /// The script that installs the helper, or nil when this copy of the app can't.
    func installScript() -> String? {
        // A signed app carrying a whole helper.
        guard let clientRequirement, let toolRequirement = CodeIdentity.requirement(of: tool),
            let job = try? Self.job(clientRequirement: clientRequirement)
        else { return nil }
        // Built from those.
        return Self.installScript(tool: tool.path, toolRequirement: toolRequirement, job: job)
    }

    /// Builds the script that installs the helper.
    ///
    /// The copy is checked only after it's somewhere the user can't change it, so it can't be
    /// swapped in between.
    /// - Parameters:
    ///   - tool: The helper's path.
    ///   - toolRequirement: The helper's signature.
    ///   - job: The launchd job.
    static func installScript(tool: String, toolRequirement: String, job: Data) -> String {
        // Text that isn't ours travels as base64, so nothing in it can act as script.
        let requirement = Data("=\(toolRequirement)".utf8).base64EncodedString()
        // One step a line.
        return """
            set -e
            umask 022
            TOOL=\(quoted(HelperIdentity.toolPath))
            JOB=\(quoted(HelperIdentity.jobPath))
            /bin/mkdir -p /Library/PrivilegedHelperTools
            /usr/bin/install -o root -g wheel -m 0755 \(quoted(tool)) "$TOOL.new"
            WANTED="$(/usr/bin/printf %s \(quoted(requirement)) | /usr/bin/base64 -D)"
            if ! /usr/bin/codesign --verify --strict -R="$WANTED" "$TOOL.new"; then /bin/rm -f "$TOOL.new"; exit 3; fi
            \(stopLines)
            /bin/mv -f "$TOOL.new" "$TOOL"
            /usr/bin/printf %s \(quoted(job.base64EncodedString())) | /usr/bin/base64 -D > "$JOB.new"
            /usr/sbin/chown root:wheel "$JOB.new"
            /bin/chmod 0644 "$JOB.new"
            /bin/mv -f "$JOB.new" "$JOB"
            /bin/launchctl bootstrap system "$JOB"
            """
    }

    /// The script that takes everything away. Stopping the helper makes it undo its changes first.
    static func removeScript() -> String {
        // One step a line.
        """
        set -e
        TOOL=\(quoted(HelperIdentity.toolPath))
        JOB=\(quoted(HelperIdentity.jobPath))
        \(stopLines)
        /bin/rm -f "$TOOL" "$TOOL.new" "$JOB" "$JOB.new"
        /bin/rm -rf \(quoted(HelperIdentity.stateDirectory))
        """
    }

    /// Stops a running helper and waits until it's gone, at most ten seconds.
    private static let stopLines = """
        /bin/launchctl bootout system/\(HelperIdentity.label) 2>/dev/null || true
        for _ in $(/usr/bin/seq 50); do /bin/launchctl print system/\(HelperIdentity.label) >/dev/null 2>&1 || break; /bin/sleep 0.2; done
        """

    /// Text as one shell word, whatever is in it.
    /// - Parameter text: The text.
    static func quoted(_ text: String) -> String {
        // Single quotes keep everything as it is; a single quote itself is closed, escaped, reopened.
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
