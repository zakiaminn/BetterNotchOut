// Foundation provides folders.
import Foundation
// NotchKit provides the settings and their backup.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SwiftUI draws views into pictures.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import LockWidgets

/// Where the cards are on the lock screen: right above the password field until somebody moves them. The real
/// view is drawn into a picture with made-up data, and the picture is measured.
@MainActor
@Suite("Lock screen widgets' place", .serialized)
struct LockWidgetsPlaceTests {
    /// Screens in points: a small MacBook with the largest text, usual ones, monitors, and one on its side.
    nonisolated static let screens = [
        CGSize(width: 1024, height: 640), CGSize(width: 1280, height: 720), CGSize(width: 1280, height: 800),
        CGSize(width: 1470, height: 956), CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080),
        CGSize(width: 2560, height: 1440), CGSize(width: 1080, height: 1920),
    ]

    /// Draws the widgets the way their window shows them, and measures them.
    /// - Parameters:
    ///   - settings: The settings.
    ///   - screen: The screen, in points.
    /// - Returns: From where to where something is drawn, in points from the screen's upper edge.
    private func drawn(_ settings: SettingsStore, on screen: CGSize) throws -> ClosedRange<CGFloat> {
        // Where things go on this screen.
        let geometry = LockWidgetsGeometry(screen: screen)
        // The window's size.
        let size = geometry.area.size
        // Examples stand in for a song, events and everything else.
        let view = LockWidgetsView(
            glances: GlanceCenter(), settings: settings, geometry: geometry, isPreview: true
        ).frame(width: size.width, height: size.height)
        // Into a picture.
        let renderer = ImageRenderer(content: view)
        // One pixel for each point.
        renderer.scale = 1
        // The picture.
        let image = try #require(renderer.cgImage)
        // As large as the window.
        #expect(image.width == Int(size.width) && image.height == Int(size.height))
        // Only how solid each pixel is.
        var solid = [UInt8](repeating: 0, count: image.width * image.height)
        // Copied.
        try solid.withUnsafeMutableBytes { bytes in
            // One byte per pixel.
            let context = try #require(
                CGContext(
                    data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue))
            // From the upper edge down.
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        // The lines with something solid in them; shadows don't count.
        let lines = (0..<image.height).filter { line in
            // Every eighth pixel is enough; a card is far wider.
            stride(from: line * image.width, to: (line + 1) * image.width, by: 8).contains { solid[$0] > 200 }
        }
        // There's something.
        let first = try #require(lines.first)
        // And an end.
        let last = try #require(lines.last)
        // The area's upper edge, from the screen's.
        let top = screen.height - geometry.area.maxY
        // From the first line to the end of the last.
        return top + CGFloat(first)...top + CGFloat(last + 1)
    }

    /// Fresh settings with solid cards, which can be measured.
    /// - Parameter cards: The cards that are on.
    private func settings(_ cards: [GlanceKind] = [.music]) -> SettingsStore {
        // In memory only.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // Not see-through.
        settings[LockWidgetsSettings.plate] = .dark
        // These cards.
        settings[LockWidgetsSettings.cards] = cards.map(\.rawValue)
        // Ready.
        return settings
    }

    /// Without a height that somebody set, a card ends right above the login's part of the screen.
    @Test(arguments: screens)
    func rightAboveThePasswordField(screen: CGSize) throws {
        // One card.
        let place = try drawn(settings(), on: screen)
        // The login's part begins here.
        let login = screen.height - LockWidgetsGeometry(screen: screen).area.minY
        // It ends there, and it's one card high.
        #expect(place == login - 88...login)
    }

    /// The place the owner chose, on the display it was seen on.
    @Test func onTheOwnersMonitor() throws {
        // A 1080p monitor.
        let place = try drawn(settings(), on: CGSize(width: 1920, height: 1080))
        // From 64 % of the way down.
        #expect(abs(place.lowerBound / 1080 - 0.64) < 0.005)
        // To 72 %.
        #expect(abs(place.upperBound / 1080 - 0.72) < 0.005)
    }

    /// macOS's clock, the user's picture and everything under it stay free on every screen.
    ///
    /// Measured in pictures of macOS 26 on a screen of 1470 by 956 points: the clock ends 228 points from the
    /// upper edge, which is 24 %, and the picture begins 165 points from the lower edge, which is 17 %. Nobody
    /// measured whether that grows with the screen, so both have to be free: the share and the points.
    @Test(arguments: screens)
    func clockAndLoginStayFree(screen: CGSize) {
        // Everything is drawn in here, and the window cuts off the rest.
        let area = LockWidgetsGeometry(screen: screen).area
        // Above the picture.
        #expect(area.minY > max(165, screen.height * 0.173))
        // Under the clock.
        #expect(screen.height - area.maxY > screen.height * 0.24)
    }

    /// Few or many, large or small, in cards or a strip, on every side: they end right above the login's part.
    @Test(arguments: [screens[0], screens[4], screens[5]])
    func everyArrangement(screen: CGSize) throws {
        // The login's part begins here.
        let login = screen.height - LockWidgetsGeometry(screen: screen).area.minY
        // The ones that are on at first.
        let usual = LockWidgetsSettings.cards.defaultValue.compactMap(GlanceKind.init(rawValue:))
        // One card, those, and all of them.
        for cards in [[.music], usual, LockWidgetsSettings.allCards] {
            // Fresh.
            let settings = settings(cards)
            // Cards or a strip.
            for layout in LockWidgetLayout.allCases {
                // Chosen.
                settings[LockWidgetsSettings.layout] = layout
                // Everything, or one line.
                for density in LockWidgetDensity.allCases {
                    // Chosen.
                    settings[LockWidgetsSettings.density] = density
                    // Left, center and right.
                    for side in LockWidgetSide.allCases {
                        // Chosen.
                        settings[LockWidgetsSettings.side] = side
                        // Measured.
                        let place = try drawn(settings, on: screen)
                        // No gap, and nothing under it.
                        #expect(place.upperBound == login, "\(cards.count) \(layout) \(density) \(side)")
                    }
                }
            }
        }
    }

    /// The strip under the lyrics is in the same place, whatever the height says.
    @Test(arguments: screens)
    func stripUnderLyrics(screen: CGSize) throws {
        // The login's part begins here.
        let login = screen.height - LockWidgetsGeometry(screen: screen).area.minY
        // A song and the weather.
        let settings = settings([.music, .weather])
        // With its words.
        settings[LockWidgetsSettings.lyrics] = true
        // Every size.
        for size in LockLyricsSize.allCases {
            // Chosen.
            settings[LockWidgetsSettings.lyricsSize] = size
            // Measured.
            let place = try drawn(settings, on: screen)
            // The strip ends there.
            #expect(place.upperBound == login, "\(size)")
        }
    }

    /// A height that was set in an older version stays, also if it's what used to be the standard.
    @Test(arguments: [0.0, 0.35, 0.7, 1.0])
    func aHeightThatWasSetStays(height: Double) throws {
        // Fresh.
        let settings = settings()
        // As the older version stored it.
        settings.defaults.set(height, forKey: "lockWidgets.height")
        // Read as it is.
        #expect(settings[LockWidgetsSettings.height] == height)
        // A usual screen.
        let screen = CGSize(width: 1512, height: 982)
        // The room for the cards.
        let area = LockWidgetsGeometry(screen: screen).area
        // Where the card has to be.
        let top = screen.height - area.maxY + (area.height - 88) * height
        // Measured.
        let place = try drawn(settings, on: screen)
        // It's there, give or take a rounded pixel.
        #expect(abs(place.lowerBound - top) <= 1 && abs(place.upperBound - top - 88) <= 1)
    }

    /// The old standard can be chosen with the slider and is kept like any other height.
    @Test func theOldStandardCanBeChosen() {
        // Fresh.
        let settings = settings()
        // Nothing is stored, and the cards are at the lower end.
        #expect(settings.defaults.object(forKey: "lockWidgets.height") == nil)
        // All the way.
        #expect(settings[LockWidgetsSettings.height] == 1)
        // Moved.
        settings[LockWidgetsSettings.height] = 0.7
        // Stored, so a later standard can't change it either.
        #expect(settings.defaults.object(forKey: "lockWidgets.height") as? Double == 0.7)
    }

    /// "Restore Defaults" on the page brings the cards back down to the password field.
    @Test func restoreDefaultsBringsThemBack() {
        // Fresh.
        let settings = settings()
        // Set.
        settings[LockWidgetsSettings.height] = 0.7
        // The page's settings.
        let page = ["lockWidgets."]
        // It can be put back.
        #expect(settings.restorable(page).contains("lockWidgets.height"))
        // Do it.
        settings.restoreDefaults(page)
        // Nothing is stored any more.
        #expect(settings.defaults.object(forKey: "lockWidgets.height") == nil)
        // The new standard.
        #expect(settings[LockWidgetsSettings.height] == 1)
    }

    /// A backup brings a height that was set to another Mac, and none if nobody set one.
    @Test(arguments: [0.7, nil])
    func backupKeepsWhatWasSet(height: Double?) throws {
        // Places nothing is in.
        let places = AppPlaces(
            home: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            identity: AppIdentity(bundleID: "io.github.zakiaminn.betternotchout.test"))
        // The first Mac.
        let old = settings()
        // Set, or not.
        if let height { old[LockWidgetsSettings.height] = height }
        // Its file.
        let file = try SettingsBackup(of: places, defaults: old.defaults, appVersion: "1").encoded()
        // The other Mac.
        let new = settings()
        // Its own height, which the backup replaces.
        new[LockWidgetsSettings.height] = 0.2
        // Brought over.
        try SettingsBackup(reading: file).restore(to: places, defaults: new.defaults)
        // The first Mac's height, or the standard.
        #expect(new[LockWidgetsSettings.height] == height ?? 1)
    }
}
