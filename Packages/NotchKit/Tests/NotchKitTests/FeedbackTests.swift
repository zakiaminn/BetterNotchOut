// Foundation provides files and links.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Tests for the issue form and the crash reports (APP-09).
@MainActor
@Suite("Feedback")
struct FeedbackTests {
    /// The link opens GitHub's form with exactly the text the user saw.
    @Test func linkCarriesTheText() throws {
        // A problem with characters that mean something in links.
        let draft = FeedbackDraft()
        // Nothing yet.
        #expect(!draft.isReady)
        // The title.
        draft.title = " Volume + brightness & more? "
        // The text.
        draft.details = "50% = \"half\"\n#2"
        // Enough.
        #expect(draft.isReady)
        // What the user sees.
        let text = draft.text(diagnostics: "macOS 26")
        // Their words come first.
        #expect(text.hasPrefix("50% = \"half\"\n#2\n\n<details>"))
        // The report is in it.
        #expect(text.contains("macOS 26"))
        // The link.
        let link = try #require(draft.link(text: text))
        // Short enough.
        #expect(!link.needsPaste)
        // Only ever there.
        #expect(link.url.absoluteString.hasPrefix(FeedbackDraft.form + "?"))
        // Every plus is written out, since servers read a bare one as a space.
        #expect(link.url.query(percentEncoded: true)?.contains("+") == false)
        // Taken apart again.
        let parts = URLComponents(url: link.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // The title without its spaces.
        #expect(parts.first { $0.name == "title" }?.value == "Volume + brightness & more?")
        // Exactly the text.
        #expect(parts.first { $0.name == "body" }?.value == text)
    }

    /// Diagnostics go along only with problems, and only if the user leaves them on.
    @Test func diagnosticsAreOptional() {
        // A problem.
        let draft = FeedbackDraft()
        // Without them.
        draft.hasDiagnostics = false
        // Nothing to send.
        #expect(draft.text(diagnostics: "macOS 26").isEmpty)
        // An idea.
        draft.hasDiagnostics = true
        // Doesn't need them.
        draft.kind = .idea
        // Nothing either.
        #expect(draft.text(diagnostics: "macOS 26").isEmpty)
    }

    /// A text that's too long for a link goes over the clipboard, and nothing is cut off silently.
    @Test func longTextsArePasted() throws {
        // A long one.
        let draft = FeedbackDraft()
        // Its title.
        draft.title = "Long"
        // The link without it.
        let link = try #require(draft.link(text: String(repeating: "é", count: 5_000)))
        // By hand.
        #expect(link.needsPaste)
        // Only the title.
        #expect(link.url.absoluteString == FeedbackDraft.form + "?title=Long")
    }

    /// Only the newest reports stay, without the user's name, and none when the user doesn't want them.
    @Test func keepsAFewCrashReports() throws {
        // A folder nobody has.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // Throwaway settings.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // The store.
        let crashLogs = CrashLogs(folder: folder, settings: settings)
        // Nothing there.
        crashLogs.refresh()
        // None.
        #expect(crashLogs.logs.isEmpty)
        // A path as JSON writes it.
        let path = NSHomeDirectory().replacingOccurrences(of: "/", with: "\\/")
        // Seven, two of them in the same second.
        for number in [1, 2, 3, 4, 5, 6, 6] {
            // Each with the user's name in it.
            crashLogs.add(Data("{\"path\":\"\(path)\\/x\"}".utf8), date: Date(timeIntervalSince1970: Double(number)))
        }
        // The newest five, the second of the pair a second later.
        #expect(crashLogs.logs.map { Int($0.date.timeIntervalSince1970) } == [7, 6, 5, 4, 3])
        // Without the name.
        #expect(
            try String(contentsOf: try #require(crashLogs.logs.first).file, encoding: .utf8) == "{\"path\":\"~\\/x\"}")
        // Not wanted any more.
        settings[FeedbackSettings.keepsCrashLogs] = false
        // Another one.
        crashLogs.add(Data("{}".utf8), date: Date(timeIntervalSince1970: 100))
        // Wasn't kept.
        #expect(crashLogs.logs.count == 5)
        // All of them go.
        crashLogs.deleteAll()
        // None.
        #expect(crashLogs.logs.isEmpty)
    }
}
