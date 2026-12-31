// AppKit provides windows that are never shown.
import AppKit
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the motion the island's services carry.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides made-up presets.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The Displays tab.
@testable import Displays
// What Extra Brightness says when a display holds it back.
@testable import ExtraBrightness
// Face Unlock's cards.
@testable import FaceUnlock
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

/// A window that stays where it's put, also behind the wallpaper.
private final class HiddenWindow: NSWindow {
    /// macOS would move it below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Not here.
        frameRect
    }

    /// Drawn like the window somebody works in, without taking the keyboard from anybody.
    override var isKeyWindow: Bool {
        // It only looks like it.
        true
    }

    /// The same for its title bar.
    override var isMainWindow: Bool {
        // It only looks like it.
        true
    }
}

/// Draws the tour and the settings pages into picture files, without showing a window: to look at them while
/// somebody uses the Mac, and in languages that are read from the right.
///
/// `BNO_PICTURES=<folder> swift test --package-path Packages/Features --filter PagePictures`. Without the
/// variable nothing happens. `BNO_PICTURES_RTL=1` draws from right to left, and `BNO_LANGUAGE` with
/// `BNO_LANGUAGE_RESOURCES` in another language. `BNO_PICTURES_PAGES=feature.huds,tabs` draws only those settings pages,
/// and `BNO_PICTURES_ON=1` turns their features on first.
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

    /// Draws a view with a sidebar and a toolbar, in a window that has both. Its glass only exists on the screen, so
    /// the window is there, but behind the wallpaper, where nobody sees it, and macOS's own tool takes the picture. That
    /// needs a shell that may do it already; nobody is asked.
    /// - Parameters:
    ///   - view: The view.
    ///   - title: The title it begins with.
    ///   - name: The file's name.
    ///   - size: The window's size.
    ///   - isDark: Whether it's dark.
    ///   - looks: How often it's drawn before the picture is taken.
    private func drawWindow(
        _ view: some View, title: String, as name: String, size: CGSize, isDark: Bool, looks: Int = 12
    ) async throws {
        // Light or dark; before anything is made, because the search field chooses its color then.
        NSApplication.shared.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        // As the Mac is set, for the other pictures.
        defer { NSApplication.shared.appearance = nil }
        // As the settings window is made; the toolbar and the title come from the view.
        let window = HiddenWindow(
            contentViewController: NSHostingController(
                // In color, like the window somebody works in.
                rootView: view.environment(\.controlActiveState, .key)
                    // Both directions.
                    .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)))
        // Ours to release.
        window.isReleasedWhenClosed = false
        // The first page's name.
        window.title = title
        // The same parts.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // The same toolbar.
        window.toolbarStyle = .unified
        // As large as asked.
        window.setContentSize(size)
        // Behind the wallpaper.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        // On the display with the finest pixels.
        let screen = try #require(NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor })
        // In its corner.
        window.setFrameOrigin(screen.frame.origin)
        // It's drawn from now on, without taking the keyboard from anybody.
        window.orderFrontRegardless()
        // Done with it at the end.
        defer { window.close() }
        // The sidebar and the toolbar come in after the first layout.
        for _ in 0..<looks {
            // Now.
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            // And what follows from it.
            try await Task.sleep(for: .milliseconds(60))
        }
        // The folder.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Without the permission macOS would ask for it.
        try #require(CGPreflightScreenCaptureAccess(), "Allow Screen Recording for the terminal first")
        // Only this window, without its shadow and without a sound.
        let camera = Process()
        // macOS's own.
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // The window and the file.
        camera.arguments = ["-x", "-o", "-l\(window.windowNumber)", folder.appendingPathComponent("\(name).png").path]
        // Take it.
        try camera.run()
        // The window has to stay until then.
        while camera.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        // It worked.
        #expect(camera.terminationStatus == 0)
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
        // What Face Unlock asks for, as large as on the island.
        for need in FaceUnlockNeed.allCases {
            // Each in its own file.
            try await draw(
                FaceUnlockCard(need: need, act: {}, close: {}, shown: {}).background(.black),
                as: "face-unlock-\(need)", size: FaceUnlockCard.size)
        }
    }

    /// What Extra Brightness says about a display: the card on the island, and each sentence on its page.
    @Test func brightnessLimits() async throws {
        // The names a 14-inch MacBook Pro has.
        let current = DisplayPreset(name: "Apple Display (P3-500 nits)", whiteNits: 500, peakNits: 500)
        // And the one to choose.
        let brighter = DisplayPreset(name: "Apple XDR Display (P3-1600 nits)", whiteNits: 500, peakNits: 1600)
        // The card.
        try await draw(
            PresetCard(current: current, brighter: brighter, open: {}).background(.black), as: "brightness-card",
            size: PresetCard.size)
        // The page's row, once for each answer.
        try await draw(
            Form {
                // The preset is in the way.
                BrightnessLimitNote(limit: .preset(current: current, brighter: brighter), wasRefused: false)
                // No such display.
                BrightnessLimitNote(limit: .noDisplay, wasRefused: false)
                // macOS gave nothing.
                BrightnessLimitNote(limit: nil, wasRefused: true)
                // Nothing in the way.
                BrightnessLimitNote(limit: nil, wasRefused: false)
            }
            // As in the settings window.
            .formStyle(.grouped), as: "brightness-page", size: CGSize(width: 520, height: 420))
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

    /// The open island's top row with every button there is, at three widths: a small notch and the narrowest
    /// panel, the standard panel, and the minimal layout.
    @Test func header() async throws {
        // Everything is allowed, so every feature starts.
        let permissions = await TestPermissions(granted: [.accessibility, .inputMonitoring]).center(
            knowing: [.accessibility, .inputMonitoring])
        // Throwaway settings.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // Shared by the features and the island.
        let (tabs, buttons) = (TabRegistry(), HeaderButtonRegistry())
        // The features with a button, and a few tabs.
        let wanted: Set<FeatureID> = [
            "cursorEffects", "extraBrightness", "keepAwake", "keyboardCleaner", "keystrokes", "lidAwake", "lockButton",
            "lowPower", "micMute", "timer", "screenshots", "songID", "screenRecorder", "home", "clipboard",
        ]
        // They start and stop here.
        let registry = FeatureRegistry(
            featureTypes: BuiltInFeatures.all().filter { wanted.contains($0.id) }, settings: settings,
            permissions: permissions, tabs: tabs, buttons: buttons)
        // The island's services.
        let services = IslandServices(
            settings: settings, motion: MotionSystem(), tabs: tabs, buttons: buttons, status: StatusRegistry(),
            actions: IslandActions(openSettings: { _ in }))
        // As the user would turn them on.
        for type in registry.featureTypes { await registry.setEnabled(true, for: type) }
        // Every button, also those that nobody asked for.
        settings[TabSettings.headerButtons] = buttons.buttons.map(\.id)
        // The minimal layout has a list of its own.
        settings[AppearanceSettings.minimalButtons] = buttons.buttons.map(\.id)
        // A 14-inch MacBook Pro.
        let geometry = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            notchRect: CGRect(x: 663, y: 950, width: 186, height: 32), hasHardwareNotch: true)
        // The narrowest panel, the usual one, and the minimal layout.
        let widths = [("narrow", 440.0, false), ("standard", 580.0, false), ("minimal", 580.0, true)]
        // Each width.
        for (name, width, isMinimal) in widths {
            // On or off.
            settings[AppearanceSettings.minimalEnabled] = isMinimal
            // The panel.
            let layout = IslandLayout(
                geometry: geometry, openWidth: width * services.minimalScale, openContentHeight: 60)
            // An island that's only looked at.
            let island = IslandController(
                displayID: 1, layout: layout, settings: settings, motion: MotionSystem(),
                scheduler: TaskIslandScheduler(), input: SystemIslandInputMonitor())
            // Its outline.
            let size = layout.shapeSize(for: .open)
            // The panel with the camera's housing drawn over it, which is what hides on a real screen.
            try await draw(
                OpenPanelView(island: island, services: services, layout: layout)
                    // As the island sets it.
                    .environment(\.islandTheme, services.theme)
                    // The island.
                    .background(.black, in: layout.shape(for: .open))
                    // The housing.
                    .overlay(alignment: .top) {
                        // As wide and high as the notch.
                        Rectangle().fill(Color(white: 0.35))
                            .frame(width: geometry.notchRect.width, height: geometry.notchRect.height)
                    },
                as: "header-\(name)", size: CGSize(width: size.width + 40, height: size.height))
        }
        // Nothing keeps running.
        await registry.stopAll()
    }

    /// The Displays tab in the open island, with three displays held in memory: the narrowest panel, the usual one,
    /// the largest text on the narrowest, and the smallest and largest minimal layout.
    @Test func displays() async throws {
        // The Mac's screen, a monitor that answers and one that doesn't; nothing on this Mac is asked or changed.
        let model = DisplaysModel(hardware: DisplaysTests.Rig().hardware) {
            // As macOS might call them.
            [
                DisplaysTests.builtIn: "Built-in Retina Display", DisplaysTests.monitor: "Wide Monitor",
                DisplaysTests.silent: "Old Monitor",
            ]
        }
        // Read.
        await model.load()
        // Only this tab.
        let tabs = TabRegistry()
        // As the feature adds it.
        tabs.add(
            IslandTab(id: DisplaysFeature.tabID, title: "Displays", systemImage: "display.2") {
                // The real view.
                DisplaysTab(model: model) { _, _ in }
            })
        // Throwaway settings.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // The island's services.
        let services = IslandServices(
            settings: settings, motion: MotionSystem(), tabs: tabs, buttons: HeaderButtonRegistry(),
            status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // A 14-inch MacBook Pro.
        let geometry = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            notchRect: CGRect(x: 663, y: 950, width: 186, height: 32), hasHardwareNotch: true)
        // Each size: its name, the panel's width, the minimal layout's scale if it's on, and the text's size.
        let sizes: [(String, Double, Double?, IslandTextSize)] = [
            ("narrow", 440, nil, .standard), ("standard", 580, nil, .standard),
            ("narrow-large-text", 440, nil, .extraLarge), ("narrow-minimal-60", 440, 0.6, .standard),
            ("narrow-minimal-60-large-text", 440, 0.6, .extraLarge), ("narrow-minimal-100", 440, 1, .standard),
        ]
        // Drawn one after the other.
        for (name, width, scale, text) in sizes {
            // On or off.
            settings[AppearanceSettings.minimalEnabled] = scale != nil
            // How small.
            settings[AppearanceSettings.minimalScale] = scale ?? 1
            // The letters.
            settings[AppearanceSettings.textSize] = text
            // The panel, high enough to see everything at once.
            let layout = IslandLayout(
                geometry: geometry, openWidth: width * services.minimalScale, openContentHeight: 340)
            // An island that's only looked at.
            let island = IslandController(
                displayID: 1, layout: layout, settings: settings, motion: MotionSystem(),
                scheduler: TaskIslandScheduler(), input: SystemIslandInputMonitor())
            // Its outline.
            let size = layout.shapeSize(for: .open)
            // As on the screen.
            try await draw(
                OpenPanelView(island: island, services: services, layout: layout)
                    // As the island sets it.
                    .environment(\.islandTheme, services.theme)
                    // The island.
                    .background(.black, in: layout.shape(for: .open)),
                as: "displays-\(name)", size: CGSize(width: size.width + 40, height: size.height))
        }
    }

    /// The closed island with more and more new notifications, on a notch and on a display without one, at the usual
    /// size, in the minimal layout and with the largest text. The camera's housing is drawn over it in grey.
    @Test func closedIsland() async throws {
        // A 14-inch MacBook Pro.
        let notched = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            notchRect: CGRect(x: 663, y: 950, width: 186, height: 32), hasHardwareNotch: true)
        // An external display.
        let external = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            notchRect: CGRect(x: 1182, y: 1415, width: 196, height: 25), hasHardwareNotch: false)
        // Each size: its name, whether the layout is the minimal one, and the text's size.
        let sizes: [(String, Bool, IslandTextSize)] = [
            ("standard", false, .standard), ("minimal", true, .standard), ("large-text", false, .extraLarge),
        ]
        // One picture for each.
        for (name, isMinimal, text) in sizes {
            // The islands, one below the other.
            var rows: [AnyView] = []
            // Both kinds of display.
            for geometry in [notched, external] {
                // A symbol alone, one digit, two and the longest text.
                for badge in [nil, "9", "10", "88", "99+"] {
                    // Throwaway settings.
                    let settings = SettingsStore(defaults: MemoryDefaults())
                    // On or off.
                    settings[AppearanceSettings.minimalEnabled] = isMinimal
                    // The letters.
                    settings[AppearanceSettings.textSize] = text
                    // The island's services.
                    let services = IslandServices(
                        settings: settings, motion: MotionSystem(), tabs: TabRegistry(),
                        buttons: HeaderButtonRegistry(),
                        status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
                    // The bell as Notifications posts it.
                    services.status.set(
                        IslandStatusItem(
                            id: "bell", systemImage: "bell.fill", tint: RGBAColor(red: 1, green: 0.33, blue: 0.3),
                            badge: badge, accessibilityLabel: "new"))
                    // A city's time on the other side.
                    if badge == "88" {
                        // As World Clock posts it.
                        services.status.set(
                            IslandStatusItem(id: "city", badge: "23:58", side: .leading, accessibilityLabel: "Tokyo"))
                    }
                    // As the app lays it out; nothing is started, so nothing shows.
                    let layout = DisplayCoordinator(services: services).layout(
                        geometry: geometry, displayKey: "picture", island: nil)
                    // The island.
                    rows.append(
                        AnyView(
                            ClosedIslandContent(
                                layout: layout, bodySize: layout.bodySize(for: .closed),
                                flare: layout.style == .notch ? layout.topRadius(for: .closed) : 0, services: services
                            )
                            // As the island sets it.
                            .environment(\.islandTheme, services.theme)
                            // The island.
                            .background(.black).clipShape(layout.shape(for: .closed))
                            // The housing.
                            .overlay(alignment: .top) {
                                // As wide and high as the notch.
                                if geometry.hasHardwareNotch {
                                    // Grey, to tell it from the island.
                                    Rectangle().fill(Color(white: 0.35))
                                        .frame(width: geometry.notchRect.width, height: geometry.notchRect.height)
                                }
                            }))
                }
            }
            // All of them.
            try await draw(
                VStack(spacing: 8) { ForEach(rows.indices, id: \.self) { rows[$0] } }
                    // On something that isn't black.
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(
                        Color(red: 0.4, green: 0.55, blue: 0.7)),
                as: "closed-\(name)", size: CGSize(width: 360, height: 400))
        }
    }

    /// The Contacts row before macOS's question, after a "no" and after a "yes".
    @Test func contactsRow() async throws {
        // What macOS can say.
        for state in [PermissionState.unknown, .denied, .granted] {
            // Knows only this permission.
            let permissions = PermissionsCenter()
            // The real words.
            let real = PermissionDescriptor.contacts
            // With this answer; the button does nothing.
            permissions.register(
                PermissionDescriptor(
                    permission: real.permission, title: real.title, reason: real.reason, settingsURL: real.settingsURL,
                    suggestsRestartAfterGrant: real.suggestsRestartAfterGrant,
                    keepsRefusalUntilRestart: real.keepsRefusalUntilRestart, check: { state }, request: {}))
            // Known.
            await permissions.refresh()
            // The row.
            let row = PermissionRow(descriptor: try #require(permissions.descriptors.first), center: permissions)
            // As on a settings page.
            try await draw(
                Form { row }.formStyle(.grouped), as: "contacts-\(state.rawValue)",
                size: CGSize(width: 560, height: 300))
        }
    }

    /// The whole settings window, sidebar and all, in light and dark, at its first size and at its smallest: on General,
    /// or on the places in `BNO_PICTURES_PAGES`, where `?battery` is a search. Some features are switched on, but none of them runs.
    @Test func settingsWindow() async throws {
        // From right to left, macOS turns the title bar around as well, as soon as the app speaks such a language. Said
        // to this process only, before it has an application; nothing is saved.
        if isRightToLeft {
            // As if it had been started with these arguments.
            UserDefaults.standard.setVolatileDomain(
                ["AppleTextDirection": true, "NSForceRightToLeftWritingDirection": true],
                forName: UserDefaults.argumentDomain)
        }
        // The services.
        let services = SettingsPagesTests.makeServices()
        // What the app knows about permissions.
        services.permissions.registerCoreDescriptors()
        // The real pages.
        let catalog = SettingsPagesTests.makeCatalog(services)
        // What somebody might use.
        let on: Set<FeatureID> = ["huds", "notifications", "calls", "weather", "windowSnapping", "battery", "songID"]
        // Only their switches; a feature that ran would look at this Mac.
        for type in services.features.featureTypes where on.contains(type.id) {
            // Nothing starts it.
            services.settings[FeatureRegistry.enabledKey(for: type)] = true
        }
        // Where to look.
        for place in wanted ?? ["general"] {
            // Both looks and both sizes.
            for (look, size) in [
                ("light", SettingsWindowController.firstSize), ("dark", SettingsWindowController.firstSize),
                ("light-small", SettingsWindowController.smallestSize),
                ("dark-small", SettingsWindowController.smallestSize),
            ] {
                // The place.
                let navigation = SettingsNavigation()
                // As a link would go there.
                navigation.go(to: place)
                // Or somebody typed it: `?battery`.
                if place.hasPrefix("?") { navigation.query = String(place.dropFirst()) }
                // The real view.
                let root = SettingsRootView(catalog: catalog, navigation: navigation, settings: services.settings)
                // Drawn.
                try await drawWindow(
                    root, title: catalog.page(id: navigation.selectedPageID ?? "")?.title ?? "",
                    as: "window-\(place.replacing(/[#?]/, with: "-"))-\(look)", size: size,
                    isDark: look.hasPrefix("dark"),
                    // A link opens "More options", scrolls and lights the row up first.
                    looks: place.contains("#") ? 24 : 12)
            }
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
        // Turned on, if that's what should be seen.
        if ProcessInfo.processInfo.environment["BNO_PICTURES_ON"] != nil {
            // Only the features of those pages, and as the user would.
            for type in services.features.featureTypes
            where wanted?.contains(FeatureSettingsContext.pageID(for: type.id)) == true {
                // Runs, unless it has to wait for a permission.
                await services.features.setEnabled(true, for: type)
            }
        }
        // Each of them.
        for page in catalog.pages where wanted?.contains(page.id) ?? true {
            // As in the settings window, without the sidebar.
            try await draw(
                SettingsPageView(
                    page: page, navigation: SettingsNavigation(selectedPageID: page.id), settings: services.settings),
                as: "settings-\(page.id)",
                size: CGSize(width: 560, height: page.id == "feature.yearInReview" ? 1300 : 900))
        }
        // Nothing keeps running.
        await services.features.stopAll()
    }
}
