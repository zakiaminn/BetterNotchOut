// AppKit provides NSPasteboard.
import AppKit
// OSLog provides Logger.
import OSLog
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import Clipboard

/// The engine end to end against a private pasteboard and an in-memory store (CLIP-01, CLIP-05,
/// CLIP-08). Never touches the general pasteboard.
@Suite("Clipboard engine", .serialized)
@MainActor
struct ClipboardEngineTests {
    /// Collects capture notices on the main actor.
    @MainActor
    final class Notices {
        /// Notices in order.
        var all: [CaptureNotice] = []
    }

    /// A fresh private pasteboard with something already on it.
    func makePasteboard() -> NSPasteboard {
        // A unique name.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("bno-engine-\(UUID().uuidString)"))
        // Old content, which must not be recorded.
        pasteboard.clearContents()
        // Text.
        pasteboard.setString("before", forType: .string)
        // Hand it back.
        return pasteboard
    }

    /// An engine on a private pasteboard with an in-memory store.
    /// - Parameters:
    ///   - pasteboard: The pasteboard.
    ///   - notices: Where notices go.
    func makeEngine(_ pasteboard: NSPasteboard, notices: Notices) -> ClipboardEngine {
        // No file, no system sampling.
        ClipboardEngine(
            pasteboardName: pasteboard.name, storeURL: nil, readsSystemConditions: false, logger: Logger()
        ) { notice in
            // Collect.
            notices.all.append(notice)
        }
    }

    /// Copies are recorded; launch content isn't; tracking parameters are stripped automatically.
    @Test func recordsAndCleansLinks() async throws {
        // Pasteboard.
        let pasteboard = makePasteboard()
        // Released afterwards.
        defer { pasteboard.releaseGlobally() }
        // Notices.
        let notices = Notices()
        // Engine.
        let engine = makeEngine(pasteboard, notices: notices)
        // Clean links on copy.
        var configuration = ClipboardConfiguration()
        // Automatic.
        configuration.linkCleaning = .automatic
        // Apply.
        await engine.configure(configuration)
        // Start.
        await engine.start()
        // Baseline.
        await engine.checkNow()
        // Nothing recorded yet.
        #expect(notices.all.isEmpty)
        // Copy a tracked link.
        pasteboard.clearContents()
        // The link.
        pasteboard.setString("https://example.com/a?utm_source=news&id=3", forType: .string)
        // Look.
        await engine.checkNow()
        // One notice.
        #expect(notices.all.count == 1)
        // A link.
        #expect(notices.all.first?.kind == .link)
        // The pasteboard now holds the clean link.
        #expect(pasteboard.string(forType: .string) == "https://example.com/a?id=3")
        // History holds the clean link.
        let clips = try await engine.openStore().recent(limit: 10)
        // One clip.
        #expect(clips.map(\.text) == ["https://example.com/a?id=3"])
        // Rewriting the pasteboard isn't recorded as another copy.
        await engine.checkNow()
        // Still one.
        #expect(notices.all.count == 1)
        // Stop.
        await engine.stop()
    }

    /// Picking without pasting copies the clip back; text the app copies goes into history.
    @Test func copiesBack() async throws {
        // Pasteboard.
        let pasteboard = makePasteboard()
        // Released afterwards.
        defer { pasteboard.releaseGlobally() }
        // Notices.
        let notices = Notices()
        // Engine.
        let engine = makeEngine(pasteboard, notices: notices)
        // Start.
        await engine.start()
        // Baseline.
        await engine.checkNow()
        // A copy.
        pasteboard.clearContents()
        // Text.
        pasteboard.setString("first", forType: .string)
        // Look.
        await engine.checkNow()
        // Another copy.
        pasteboard.clearContents()
        // Text.
        pasteboard.setString("second", forType: .string)
        // Look.
        await engine.checkNow()
        // The first clip's ID.
        let first = try #require(notices.all.first?.id)
        // Copy it back without pressing ⌘V.
        let outcome = await engine.paste(id: first, options: ClipboardEngine.PasteOptions(pressPaste: false))
        // Copied.
        #expect(outcome == .copied)
        // On the pasteboard.
        #expect(pasteboard.string(forType: .string) == "first")
        // Moved to the top of history.
        #expect(try await engine.openStore().recent(limit: 1).first?.id == first)
        // A missing clip.
        #expect(await engine.paste(id: 9999, options: ClipboardEngine.PasteOptions(pressPaste: false)) == .missing)
        // Text the app made.
        await engine.copyText("made here")
        // On the pasteboard.
        #expect(pasteboard.string(forType: .string) == "made here")
        // In history, on top.
        #expect(try await engine.openStore().recent(limit: 1).first?.text == "made here")
        // Not reported as a user copy.
        await engine.checkNow()
        // Still two notices.
        #expect(notices.all.count == 2)
        // Stop.
        await engine.stop()
    }

    /// Auto-clear empties the clipboard after the idle time, but keeps history (CLIP-08).
    @Test func autoClears() async throws {
        // Pasteboard.
        let pasteboard = makePasteboard()
        // Released afterwards.
        defer { pasteboard.releaseGlobally() }
        // Notices.
        let notices = Notices()
        // Engine.
        let engine = makeEngine(pasteboard, notices: notices)
        // A short idle time.
        var configuration = ClipboardConfiguration()
        // A fifth of a second.
        configuration.autoClearAfter = 0.2
        // Apply.
        await engine.configure(configuration)
        // Start.
        await engine.start()
        // Baseline.
        await engine.checkNow()
        // A copy.
        pasteboard.clearContents()
        // Text.
        pasteboard.setString("secret-ish", forType: .string)
        // Look.
        await engine.checkNow()
        // Wait past the idle time.
        try await Task.sleep(for: .milliseconds(700))
        // Empty.
        #expect(pasteboard.string(forType: .string) == nil)
        // History kept.
        #expect(try await engine.openStore().count() == 1)
        // Stop.
        await engine.stop()
    }

    /// The pasteboard privacy note per macOS's access behavior.
    @Test func accessNotes() {
        // Default and always-allow: nothing to say.
        #expect(ClipboardFeature.accessNote(forBehavior: 0) == nil)
        // Always allow.
        #expect(ClipboardFeature.accessNote(forBehavior: 2) == nil)
        // Ask.
        #expect(ClipboardFeature.accessNote(forBehavior: 1) != nil)
        // Deny.
        #expect(ClipboardFeature.accessNote(forBehavior: 3) != nil)
    }
}

/// Link previews parse titles and icons without fetching (CLIP-06).
@Suite("Link previews")
struct LinkPreviewTests {
    /// Open Graph titles win, entities are decoded, apostrophes survive, icons resolve.
    @Test func parses() throws {
        // A page.
        let html = """
            <html><head><title>Fallback</title>
            <meta property="og:title" content="Don't panic &amp; carry a towel">
            <link href="/static/icon.png" rel="shortcut icon">
            </head></html>
            """
        // Its address.
        let base = try #require(URL(string: "https://example.com/guide/page"))
        // Parse.
        let parsed = LinkPreviewFetcher.parse(html, base: base)
        // The Open Graph title, decoded.
        #expect(parsed.title == "Don't panic & carry a towel")
        // The icon, resolved.
        #expect(parsed.iconURL?.absoluteString == "https://example.com/static/icon.png")
        // Without Open Graph, the <title>.
        #expect(LinkPreviewFetcher.parse("<title>Plain &lt;3</title>", base: base).title == "Plain <3")
        // Nothing at all.
        #expect(LinkPreviewFetcher.parse("<p>hi</p>", base: base).title == nil)
    }
}

/// Saved lists travel between Macs through one JSON file (CLIP-09).
@Suite("Saved sync", .serialized)
struct SavedSyncTests {
    /// A snippet saved on one Mac reaches the other, and a deletion follows it.
    @Test func roundTrip() async throws {
        // A temporary folder standing in for iCloud Drive.
        let folder = FileManager.default.temporaryDirectory.appending(path: "bno-sync-\(UUID().uuidString)")
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // Make it.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Two Macs.
        let storeA = try ClipboardStore.inMemory()
        // The other.
        let storeB = try ClipboardStore.inMemory()
        // Their syncs.
        let syncA = SavedSync(folder: folder, store: storeA, logger: Logger()) {}
        // The other.
        let syncB = SavedSync(folder: folder, store: storeB, logger: Logger()) {}
        // A snippet on A.
        let list = try #require(try await storeA.lists().first)
        // Add.
        let item = try await storeA.addSnippet(
            text: "Kind regards", title: "Sign-off", abbreviation: ";kr", listID: list.id)
        // A writes.
        await syncA.syncNow()
        // B reads.
        await syncB.syncNow()
        // B has it.
        #expect(try await storeB.savedItems().map(\.text) == ["Kind regards"])
        // B's abbreviation works.
        #expect(try await storeB.expansions() == [Expansion(abbreviation: ";kr", text: "Kind regards")])
        // A deletes it.
        try await storeA.deleteSavedItem(id: item.id)
        // A writes.
        await syncA.syncNow()
        // B reads.
        await syncB.syncNow()
        // Gone on B too.
        #expect(try await storeB.savedItems().isEmpty)
    }
}
