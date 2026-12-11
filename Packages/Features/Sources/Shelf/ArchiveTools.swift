// Foundation provides Process and FileManager.
import Foundation

/// Zip and unzip with macOS's own `ditto` (FILE-07): the archives open anywhere, which Apple
/// Archive's own format doesn't. Nothing to install.
enum ArchiveTools {
    /// Errors.
    enum ArchiveError: Error, Equatable {
        /// `ditto` or `zipinfo` failed.
        case toolFailed(Int32)
        /// The archive has entries that would land outside the folder ("../", absolute paths).
        case unsafeEntries([String])
    }

    /// The system's ditto.
    static let ditto = URL(fileURLWithPath: "/usr/bin/ditto")
    /// The system's zipinfo, to list entries before extracting.
    static let zipinfo = URL(fileURLWithPath: "/usr/bin/zipinfo")

    /// Zips files and folders into one archive.
    /// - Parameters:
    ///   - urls: What to zip.
    ///   - folder: Where to put the archive.
    /// - Returns: The archive.
    static func zip(_ urls: [URL], in folder: URL) async throws -> URL {
        // One item: its name; several: "Archive".
        let base = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "Archive"
        // A free name.
        let output = OutputLocation.unique(base + ".zip", in: folder)
        // One item: zip it directly, keeping its folder name.
        if urls.count == 1 {
            // ditto -c -k --sequesterRsrc --keepParent item archive.zip
            try await run(ditto, ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, output.path])
            // Done.
            return output
        }
        // Several: gather them in a temporary folder first (clones, so cheap on APFS).
        let staging = FileManager.default.temporaryDirectory.appending(path: "bno-zip-\(UUID().uuidString)")
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: staging) }
        // Make it.
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        // Each item.
        for url in urls {
            // Copy in under a free name.
            try FileManager.default.copyItem(at: url, to: OutputLocation.unique(url.lastPathComponent, in: staging))
        }
        // Zip the folder's contents.
        try await run(ditto, ["-c", "-k", "--sequesterRsrc", staging.path, output.path])
        // Done.
        return output
    }

    /// Unzips an archive into a new folder named after it, refusing archives whose entries would
    /// land outside that folder.
    /// - Parameters:
    ///   - url: The archive.
    ///   - folder: Where to put the new folder.
    /// - Returns: The new folder.
    static func unzip(_ url: URL, in folder: URL) async throws -> URL {
        // The entries.
        let names = try await run(zipinfo, ["-1", url.path]).split(separator: "\n").map(String.init)
        // Refuse unsafe ones.
        let unsafe = unsafeEntries(names)
        // Any at all.
        guard unsafe.isEmpty else { throw ArchiveError.unsafeEntries(unsafe) }
        // A free folder name.
        let output = OutputLocation.unique(url.deletingPathExtension().lastPathComponent, in: folder)
        // Make it.
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        // ditto -x -k archive.zip folder
        try await run(ditto, ["-x", "-k", url.path, output.path])
        // Done.
        return output
    }

    /// Entries that are absolute or climb out with "..".
    /// - Parameter names: The archive's entry names.
    static func unsafeEntries(_ names: [String]) -> [String] {
        // Each name.
        names.filter { name in
            // Absolute.
            if name.hasPrefix("/") || name.hasPrefix("~") { return true }
            // Any ".." component (with either slash).
            return name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
        }
    }

    /// Runs a tool without a shell and returns its output. Runs on a background queue and reads
    /// the output while the tool runs, so a long listing can't fill the pipe and stall it.
    /// - Parameters:
    ///   - tool: The executable.
    ///   - arguments: Its arguments (never passed through a shell).
    @discardableResult
    static func run(_ tool: URL, _ arguments: [String]) async throws -> String {
        // Wait for the background work.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, any Error>) in
            // Off the cooperative pool: these calls block.
            DispatchQueue.global(qos: .utility).async {
                // The process.
                let process = Process()
                // The tool.
                process.executableURL = tool
                // Its arguments.
                process.arguments = arguments
                // Capture output.
                let pipe = Pipe()
                // Standard output.
                process.standardOutput = pipe
                // Discard errors (they may contain file names; nothing is logged).
                process.standardError = FileHandle.nullDevice
                // Start.
                do {
                    // Launch.
                    try process.run()
                } catch {
                    // Couldn't launch.
                    continuation.resume(throwing: error)
                    // Done.
                    return
                }
                // Read until the tool closes its output.
                let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                // Then wait for it to exit.
                process.waitUntilExit()
                // Failure with its code.
                guard process.terminationStatus == 0 else {
                    // Report.
                    continuation.resume(throwing: ArchiveError.toolFailed(process.terminationStatus))
                    // Done.
                    return
                }
                // The text.
                continuation.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }
}
