// Foundation provides files.
import Foundation
// Swift Testing.
import Testing

// The code under test.
@testable import NotchKit

/// Changing another program's settings file, and putting it back.
@Suite struct ConfigFileTests {
    /// The line that stands for our part.
    private static let ours = "ours\n"

    /// A folder with a settings file and a folder for backups.
    private struct World {
        /// Everything is in here.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("config-\(UUID().uuidString)")
        /// The settings file.
        var file: URL { root.appendingPathComponent("home/settings") }
        /// The editor under test.
        var editor: ConfigFileEditor {
            // Its backups are apart from the file.
            ConfigFileEditor(file: file, folder: root.appendingPathComponent("backups"))
        }

        /// Makes the folder, and the file if there's content for it.
        /// - Parameter content: What the file holds.
        init(_ content: String? = nil) throws {
            // The user's folder.
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("home"), withIntermediateDirectories: true)
            // The file.
            if let content { try Data(content.utf8).write(to: file) }
        }

        /// What the file holds now, or nil if it's gone.
        var content: String? {
            // As text.
            (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    /// Adds our line at the end.
    private static func add(_ content: Data?) -> Data {
        // After whatever is there.
        (content ?? Data()) + Data(ours.utf8)
    }

    /// Takes our line out; the file goes if we made it and nothing else is in it.
    private static func undo(_ content: Data, _ original: Data?) -> Data? {
        // Without our line.
        let rest = String(decoding: content, as: UTF8.self).replacingOccurrences(of: ours, with: "")
        // Ours alone.
        return original == nil && rest.isEmpty ? nil : Data(rest.utf8)
    }

    /// In and out again leaves the very same bytes, odd ones included.
    @Test(arguments: ["", "a", "a\n", "\u{FEFF}x\r\n\r\n", "über\n\n\n"]) func putsTheBytesBack(_ content: String)
        throws
    {
        // Someone's settings.
        let world = try World(content)
        // In.
        try world.editor.install(Self.add, undo: Self.undo)
        // Our line is there, and noted.
        #expect(world.content == content + Self.ours && world.editor.isInstalled)
        // The backup is what was there.
        #expect(try Data(contentsOf: world.editor.backup) == Data(content.utf8))
        // Out.
        try world.editor.uninstall(undo: Self.undo)
        // As if nothing had happened.
        #expect(world.content == content && !world.editor.isInstalled)
    }

    /// A file we made goes again, unless someone else put something in it.
    @Test func removesItsOwnFile() throws {
        // No file.
        let world = try World()
        // In.
        try world.editor.install(Self.add, undo: Self.undo)
        // Made, for the user alone.
        #expect(world.content == Self.ours)
        // Its permissions.
        let mode = try FileManager.default.attributesOfItem(atPath: world.file.path)[.posixPermissions] as? Int
        // Nobody else reads it.
        #expect(mode == 0o600)
        // Out.
        try world.editor.uninstall(undo: Self.undo)
        // Gone.
        #expect(world.content == nil)
        // In again.
        try world.editor.install(Self.add, undo: Self.undo)
        // Another program adds something.
        try Data((Self.ours + "theirs\n").utf8).write(to: world.file)
        // Out.
        try world.editor.uninstall(undo: Self.undo)
        // Theirs stays.
        #expect(world.content == "theirs\n")
    }

    /// The backup is lost: a cleaner took it, or a restore brought back only half of our folder.
    @Test(arguments: [true, false]) func survivesALostBackup(_ losesEverything: Bool) throws {
        // Someone's settings.
        let world = try World("a\n")
        // In.
        try world.editor.install(Self.add, undo: Self.undo)
        // Lost, alone or with everything else.
        try FileManager.default.removeItem(
            at: losesEverything ? world.editor.backup.deletingLastPathComponent() : world.editor.backup)
        // The next start.
        try world.editor.install(Self.add, undo: Self.undo)
        // Everything is still there.
        #expect(world.content == "a\nours\n")
        // Lost again.
        try FileManager.default.removeItem(at: world.editor.backup)
        // Out.
        try world.editor.uninstall(undo: Self.undo)
        // Without ours, and not gone.
        #expect(world.content == "a\n")
    }

    /// What others change while our part is in stays, and installing twice changes nothing.
    @Test func keepsOtherChanges() throws {
        // Someone's settings.
        let world = try World("a\n")
        // In.
        try world.editor.install(Self.add, undo: Self.undo)
        // Again.
        try world.editor.install(Self.add, undo: Self.undo)
        // Still once.
        #expect(world.content == "a\nours\n")
        // Someone edits it.
        try Data("a\nours\nb\n".utf8).write(to: world.file)
        // A new version of ours.
        try world.editor.install({ ($0 ?? Data()) + Data("ours\n".utf8) }, undo: Self.undo)
        // Theirs and ours, once each.
        #expect(world.content == "a\nb\nours\n")
        // Out: exactly what they had.
        try world.editor.uninstall(undo: Self.undo)
        // Without ours.
        #expect(world.content == "a\nb\n")
    }

    /// A link stays a link, permissions stay, and nothing is left lying around.
    @Test func keepsLinksAndPermissions() throws {
        // A dotfiles folder.
        let world = try World()
        // The real file.
        let real = world.root.appendingPathComponent("dotfiles/settings")
        // Its folder.
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Its content.
        try Data("a\n".utf8).write(to: real)
        // Others may read it.
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path)
        // The link.
        try FileManager.default.createSymbolicLink(at: world.file, withDestinationURL: real)
        // In.
        try world.editor.install(Self.add, undo: Self.undo)
        // Through the link.
        #expect(try String(contentsOf: real, encoding: .utf8) == "a\nours\n")
        // Still a link.
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: world.file.path)) != nil)
        // Same permissions.
        #expect(try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o640)
        // No temporary files.
        #expect(try FileManager.default.contentsOfDirectory(atPath: real.deletingLastPathComponent().path).count == 1)
        // The link leads nowhere now.
        try FileManager.default.removeItem(at: real)
        // Left alone.
        #expect(throws: ConfigFileEditor.Problem.unreadable) {
            // In.
            try world.editor.install(Self.add, undo: Self.undo)
        }
    }

    /// A read-only file isn't touched, and neither is one that the caller can't make sense of.
    @Test func leavesTheRestAlone() throws {
        // Someone's settings.
        let world = try World("a\n")
        // Read-only.
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: world.file.path)
        // Said.
        #expect(throws: ConfigFileEditor.Problem.readOnly) { try world.editor.install(Self.add, undo: Self.undo) }
        // Writable again.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: world.file.path)
        // Not understood.
        #expect(throws: ConfigFileEditor.Problem.malformed) {
            // The edit gives up.
            try world.editor.install({ _ in throw ConfigFileEditor.Problem.malformed }, undo: Self.undo)
        }
        // Untouched.
        #expect(world.content == "a\n")
        // Taking out what was never there changes nothing.
        try world.editor.uninstall(undo: Self.undo)
        // Untouched.
        #expect(world.content == "a\n")
    }

    /// Someone who writes at the same moment wins; ours goes on top of theirs.
    @Test func startsAgainAfterAChange() throws {
        // Someone's settings.
        let world = try World("a\n")
        // How often it was tried.
        var tries = 0
        // In.
        try world.editor.install(
            { content in
                // Counted.
                tries += 1
                // Someone writes while we think.
                if tries == 1 { try Data("b\n".utf8).write(to: world.file) }
                // Ours.
                return Self.add(content)
            }, undo: Self.undo)
        // On top of theirs.
        #expect(world.content == "b\nours\n" && tries == 2)
        // Out.
        try world.editor.uninstall(undo: Self.undo)
        // Theirs.
        #expect(world.content == "b\n")
    }
}
