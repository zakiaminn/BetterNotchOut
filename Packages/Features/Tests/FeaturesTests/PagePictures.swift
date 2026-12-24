// AppKit provides windows that are never shown.
import AppKit
// NotchUI provides the motion the island's services carry.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The umbrella, which knows every feature.
@testable import Features
// The greeting's card.
@testable import Greeting
// The pages.
@testable import NotchKit
// The tips' card.
@testable import Tips

/// Draws the tour and the settings pages into picture files, without showing a window: to look at them while
/// somebody uses the Mac, and in languages that are read from the right.
///
/// `BNO_PICTURES=<folder> swift test --package-path Packages/Features --filter PagePictures`. Without the
/// variable nothing happens.
@MainActor
@Suite("Page pictures", .enabled(if: ProcessInfo.processInfo.environment["BNO_PICTURES"] != nil))
struct PagePictures {
    /// Where the pictures go.
    private let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BNO_PICTURES"] ?? "/dev/null")
    /// Whether to draw from right to left.
    private let isRightToLeft = ProcessInfo.processInfo.environment["BNO_PICTURES_RTL"] != nil
    /// Which settings pages, separated by commas; all when it isn't set.
    private let wanted = ProcessInfo.processInfo.environment["BNO_PICTURES_PAGES"]?.split(separator: ",").map(
        String.init)

    /// Draws a view the way a window would.
    /// - Parameters:
    ///   - view: The view.
    ///   - name: The file's name.
    ///   - size: The window's size.
    private func draw(_ view: some View, as name: String, size: CGSize) async throws {
        // Both directions.
        let content = view.environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)
        // Controls only look right in a window.
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), styleMask: [.titled],
            backing: .buffered, defer: false)
        // Ours to release.
        window.isReleasedWhenClosed = false
        // Dark, like the owner's Mac.
        window.appearance = NSAppearance(named: .darkAqua)
        // The view.
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        // In the window.
        window.contentView = host
        // Rows and symbols come in after the first layout.
        for _ in 0..<8 {
            // Now.
            host.layoutSubtreeIfNeeded()
            // And what follows from it.
            try await Task.sleep(for: .milliseconds(40))
        }
        // As many pixels as the display has.
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        // Behind the view, as a window has it.
        host.appearance = window.appearance
        // Draw it.
        host.cacheDisplay(in: host.bounds, to: picture)
        // The folder.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The file.
        try picture.representation(using: .png, properties: [:])?.write(
            to: folder.appendingPathComponent("\(name).png"))
        // Done with it.
        window.close()
    }

    /// The tour's pages and What's New.
    @Test func tour() async throws {
        // The services.
        let services = SettingsPagesTests.makeServices()
        // What the app knows about permissions.
        services.permissions.registerCoreDescriptors()
        // What the tour reads.
        let welcome = WelcomeServices(
            settings: services.settings, features: services.features, permissions: services.permissions,
            loginItem: services.loginItem, updates: UpdateController(settings: services.settings),
            openSettings: { _ in })
        // Each page.
        for step in WelcomeStep.allCases {
            // In its own file.
            try await draw(
                WelcomeTourView(services: welcome, close: {}, step: step), as: "tour-\(step.rawValue)-\(step)",
                size: WelcomeLayout.size)
        }
        // Three points.
        let notes = ReleaseNotes(
            version: "1.0.0", changelog: "## 1.0.0\n\nThe first.\n\n- **One** thing.\n- Another [thing](https://a.b).\n"
        )
        // The list.
        try await draw(WhatsNewView(notes: notes, close: {}), as: "whats-new", size: WelcomeLayout.size)
    }

    /// The cards that come up on the island.
    @Test func cards() async throws {
        // Every tip, one below the other.
        try await draw(
            VStack(spacing: 6) {
                // Each on a black card of its own.
                ForEach(Tip.all) { tip in
                    // As large as on the island.
                    TipCard(tip: tip, open: {}).frame(width: TipCard.size.width, height: TipCard.size.height)
                        // The island.
                        .background(.black, in: .rect(cornerRadius: 16))
                }
            }, as: "tips", size: CGSize(width: 440, height: 1330))
        // The greeting's first word.
        try await draw(
            GreetingView(words: GreetingWords.all).background(.black), as: "greeting", size: GreetingView.size)
    }

    /// Every settings page, or the ones asked for.
    @Test func settings() async throws {
        // The services.
        let services = SettingsPagesTests.makeServices()
        // What the app knows about permissions.
        services.permissions.registerCoreDescriptors()
        // The real pages.
        let catalog = SettingsPagesTests.makeCatalog(services)
        // Each of them.
        for page in catalog.pages where wanted?.contains(page.id) ?? true {
            // As in the settings window, without the sidebar.
            try await draw(
                SettingsPageView(
                    page: page, navigation: SettingsNavigation(selectedPageID: page.id), settings: services.settings),
                as: "settings-\(page.id)", size: CGSize(width: 560, height: 900))
        }
    }
}
