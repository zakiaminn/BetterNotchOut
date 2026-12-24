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
// The review's pictures.
@testable import YearInReview

/// Draws the tour and the settings pages into picture files, without showing a window: to look at them while
/// somebody uses the Mac, and in languages that are read from the right.
///
/// `BNO_PICTURES=<folder> swift test --package-path Packages/Features --filter PagePictures`. Without the
/// variable nothing happens. `BNO_PICTURES_RTL=1` draws from right to left, and `BNO_LANGUAGE` with
/// `BNO_LANGUAGE_RESOURCES` in another language.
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
            // Dates and numbers, too.
            .environment(\.locale, Languages.current == "en" ? .current : Locale(identifier: Languages.current))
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

    /// The pictures of a year and of the notch, and the Review tab, with made-up numbers.
    @Test func review() async throws {
        // A year.
        var year = YearSummary(period: YearPeriod(key: "2026"), activeDays: 312)
        // Its sums.
        year.totals = YearTotals(
            keystrokes: 2_345_678, clicks: 412_345, meters: 48_200, focusMinutes: 14_520, bytes: 1_840_000_000_000,
            apps: ["com.apple.dt.Xcode": 2_600_000, "com.apple.Safari": 1_400_000, "com.apple.mail": 420_000],
            songs: 87)
        // Its months.
        for month in 1...11 { year.months[month] = YearTotals(apps: ["a": Double(20 + (month * 37) % 60)]) }
        // A month.
        var month = YearSummary(period: YearPeriod(key: "2026-12"), activeDays: 20)
        // Its sums.
        month.totals = YearTotals(keystrokes: 145_678, clicks: 22_345, apps: year.totals.apps.mapValues { $0 / 12 })
        // Preferences of its own.
        let settings = SettingsPagesTests.makeServices().settings
        // Somewhere to put them; the tests run in any order.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The pictures as they're shared.
        for (name, summary) in [("year", year), ("month", month)] {
            // Drawn.
            let data = SharePicture.png(
                of: YearPictures.card(of: summary, settings: settings)
                    .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight), size: YearCard.size)
            // Written.
            try data?.write(to: folder.appendingPathComponent("share-\(name).png"))
        }
        // Three looks.
        var themes: [(String, IslandTheme)] = [("black", .standard), ("glass", .standard), ("color", .standard)]
        // Glass.
        themes[1].1.material = .glass
        // A color, and round letters.
        themes[2].1.fill = IslandFill(style: .linearGradient, primary: .init(red: 0.1, green: 0.2, blue: 0.5))
        // Round.
        themes[2].1.fontDesign = .rounded
        // Each.
        for (name, theme) in themes {
            // Drawn.
            let data = SharePicture.png(
                of: NotchCard(theme: theme, tabs: ["house", "music.note", "tray", "calendar", "timer"]),
                size: NotchCard.size)
            // Written.
            try data?.write(to: folder.appendingPathComponent("share-notch-\(name).png"))
        }
        // The tab.
        let model = YearModel()
        // With both.
        model.summaries = [month, year]
        // Each period.
        for period in [month.period, year.period, YearPeriod(key: "none")] {
            // Open.
            model.selected = period
            // Nothing at all, the last time.
            if period.key == "none" { model.summaries = [] }
            // Drawn.
            try await draw(
                YearInReviewTab(model: model, settings: settings, onUpdate: {}, openSettings: {}).background(.black),
                as: "tab-review-\(period.key)", size: CGSize(width: 556, height: 210))
        }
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
                as: "settings-\(page.id)",
                size: CGSize(width: 560, height: page.id == "feature.yearInReview" ? 1300 : 900))
        }
    }
}
