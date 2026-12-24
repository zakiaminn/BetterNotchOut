// CoreGraphics makes pictures.
import CoreGraphics
// Foundation provides files and dates.
import Foundation
// ImageIO writes pictures.
import ImageIO
// NotchKit provides the services.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// UniformTypeIdentifiers names the pictures' format.
import UniformTypeIdentifiers

// The feature under test.
@testable import DesktopWidgets

/// Where widgets go, what they read, and that they rest while nobody looks. The windows of these tests are
/// far away from every real display.
@MainActor
@Suite("Desktop widgets", .serialized)
struct DesktopWidgetsTests {
    /// A made-up display with a menu bar and a Dock, far away.
    private static let main = DesktopScreen(
        id: "main", frame: CGRect(x: -30_000, y: -30_000, width: 1440, height: 900),
        visibleFrame: CGRect(x: -30_000, y: -29_930, width: 1440, height: 800))
    /// Another one next to it.
    private static let side = DesktopScreen(
        id: "side", frame: CGRect(x: -28_560, y: -30_000, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -28_560, y: -30_000, width: 1920, height: 1080))

    /// The displays that are connected.
    @MainActor
    private final class Displays {
        /// Which.
        var list = [DesktopWidgetsTests.main, DesktopWidgetsTests.side]
    }

    /// Makes a feature with its own file.
    private func make(_ harness: FeatureHarness, _ displays: Displays, folder: URL) -> DesktopWidgetsFeature {
        // The parts.
        DesktopWidgetsFeature(
            context: harness.context,
            file: FeatureDataFile(feature: "desktopWidgets", name: "w.json", directory: folder),
            screens: { displays.list })
    }

    /// An empty folder.
    private func folder() throws -> URL {
        // Its own.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Made.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Here.
        return url
    }

    /// Widgets are added without covering each other, changed, removed and brought back.
    @Test func addsAndRemembers() async throws {
        // The file.
        let folder = try folder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The services.
        let harness = FeatureHarness(DesktopWidgetsFeature.id)
        // The displays.
        let displays = Displays()
        // The feature.
        let feature = make(harness, displays, folder: folder)
        // On.
        try await feature.start()
        // An empty desktop at first.
        #expect(feature.windows.isEmpty)
        // One of each.
        for kind in DesktopWidgetKind.allCases { feature.add(kind) }
        // Each has a window of its size, above the icons.
        #expect(feature.windows.count == DesktopWidgetKind.allCases.count)
        // All frames.
        let frames = feature.windows.values.map(\.window.frame)
        // None covers another, and all are inside.
        for (index, frame) in frames.enumerated() {
            // Inside.
            #expect(Self.main.visibleFrame.contains(frame))
            // Apart.
            #expect(!frames.dropFirst(index + 1).contains { $0.intersects(frame) })
        }
        // The first one, larger.
        let first = try #require(feature.model.widgets.first)
        // Resized.
        feature.resize(first.id, to: .large)
        // The top left corner stayed.
        let window = try #require(feature.windows[first.id]?.window)
        // Larger.
        #expect(window.frame.size == DesktopWidgetSize.large.points)
        // The same corner.
        #expect(window.frame.minX == Self.main.frame.minX + CGFloat(first.x))
        // From the top.
        #expect(abs(Self.main.frame.maxY - window.frame.maxY - first.y) < 0.01)
        // The second one goes.
        feature.remove(feature.model.widgets[1].id)
        // What's there now.
        let widgets = feature.model.widgets
        // Off.
        await feature.stop()
        // Nothing is left.
        #expect(feature.windows.isEmpty && harness.context.resources.isEmpty)
        // Another start.
        let second = make(harness, displays, folder: folder)
        // On.
        try await second.start()
        // The same widgets.
        #expect(second.model.widgets == widgets && second.windows.count == widgets.count)
        // Off.
        await second.stop()
    }

    /// Dragging a widget to another display stores it there, lined up with its neighbors. Without that
    /// display it's shown on the main one, and it goes back later.
    @Test func followsDisplays() async throws {
        // The file.
        let folder = try folder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The services.
        let harness = FeatureHarness(DesktopWidgetsFeature.id)
        // The displays.
        let displays = Displays()
        // The feature.
        let feature = make(harness, displays, folder: folder)
        // On.
        try await feature.start()
        // A clock.
        feature.add(.clock)
        // Its window.
        let window = try #require(feature.windows.values.first?.window)
        // Dragged to the other display, nearly to its corner.
        window.setFrameOrigin(CGPoint(x: Self.side.frame.minX + 27, y: Self.side.frame.maxY - 156 - 14))
        // Once it rests, it's stored there, in line with the margin.
        #expect(await harness.eventually { feature.model.widgets.first?.display == "side" })
        // Both ways.
        #expect(feature.model.widgets.first?.x == 20 && feature.model.widgets.first?.y == 20)
        // Moved there.
        #expect(window.frame.minX == Self.side.frame.minX + 20)
        // The display goes.
        displays.list = [Self.main]
        // macOS says so.
        NotificationCenter.default.post(
            name: Notification.Name("NSApplicationDidChangeScreenParametersNotification"), object: nil)
        // On the main one, under the menu bar.
        #expect(await harness.eventually { Self.main.visibleFrame.contains(window.frame) })
        // But not forgotten.
        #expect(feature.model.widgets.first?.display == "side")
        // Back again.
        displays.list = [Self.main, Self.side]
        // macOS says so.
        NotificationCenter.default.post(
            name: Notification.Name("NSApplicationDidChangeScreenParametersNotification"), object: nil)
        // Where it was.
        #expect(await harness.eventually { window.frame.minX == Self.side.frame.minX + 20 })
        // Off.
        await feature.stop()
    }

    /// Only a widget that can be seen reads data, asks for lyrics and keeps the feature behind it busy.
    @Test func restsWhileCovered() async {
        // The services.
        let harness = FeatureHarness(DesktopWidgetsFeature.id)
        // How often the song was read.
        var reads = 0
        // Whether the player thinks that somebody looks.
        var isWatched = false
        // A song.
        harness.glances.music = GlanceSource(
            read: {
                // Counted.
                reads += 1
                // The same.
                return MusicGlance(title: "Song \(reads)")
            }, onVisibility: { isWatched = $0 })
        // A widget.
        let model = DesktopWidgetModel(
            widget: DesktopWidget(kind: .music, size: .medium, display: "main", x: 0, y: 0), glances: harness.glances,
            settings: harness.settings)
        // Covered: nothing.
        #expect(model.data.music == nil && reads == 0 && !isWatched)
        // Seen.
        model.setVisible(true)
        // Read.
        #expect(model.data.music?.title == "Song 1" && isWatched && harness.glances.wantsLyrics)
        // Covered.
        model.setVisible(false)
        // The last look.
        let count = reads
        // It stays, without reading again.
        #expect(model.data.music?.title == "Song \(count)" && model.data.music?.title == "Song \(count)")
        // Nobody looks.
        #expect(reads == count && !isWatched && !harness.glances.wantsLyrics)
        // Without lyrics.
        harness.settings[DesktopWidgetsSettings.lyrics] = false
        // Seen.
        model.setVisible(true)
        // Not looked up.
        #expect(isWatched && !harness.glances.wantsLyrics)
        // Over.
        model.end()
        // Nobody looks.
        #expect(!isWatched)
    }

    /// A widget whose feature is off says so, and the month needs no feature.
    @Test func saysWhatIsMissing() {
        // Nothing offered.
        let glances = GlanceCenter()
        // Those that need a feature.
        for kind in DesktopWidgetKind.allCases {
            // By itself, or not.
            #expect(DesktopWidgetData(kind, from: glances).isOffered == kind.glances.isEmpty)
            // Every kind has a size to begin with, and none twice.
            #expect(!kind.sizes.isEmpty && Set(kind.sizes).count == kind.sizes.count)
        }
        // One battery is enough.
        glances.battery = GlanceSource(read: { BatteryGlance(percent: 50) })
        // Offered.
        #expect(DesktopWidgetData(.batteries, from: glances).isOffered)
    }

    /// Edges that come close jump to each other, far ones don't, and nothing leaves the desktop.
    @Test func snapping() {
        // The desktop.
        let area = CGRect(x: 0, y: 30, width: 1440, height: 800)
        // A neighbor.
        let neighbor = CGRect(x: 200, y: 200, width: 156, height: 156)
        // A widget.
        func snap(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            // The same size.
            DesktopWidgetsLayout.snap(CGRect(x: x, y: y, width: 156, height: 156), to: [neighbor], in: area)
        }
        // Next to it, a little off.
        #expect(snap(378, 192) == CGPoint(x: 370, y: 200))
        // Under it.
        #expect(snap(205, 361) == CGPoint(x: 200, y: 370))
        // Far away.
        #expect(snap(800, 500) == CGPoint(x: 800, y: 500))
        // In the corner.
        #expect(snap(10, 40) == CGPoint(x: 20, y: 50))
        // Outside.
        #expect(snap(5000, 5000) == CGPoint(x: 1284, y: 674))
        // There and back.
        let screen = CGRect(x: 100, y: -500, width: 1440, height: 900)
        // Any rectangle.
        let frame = CGRect(x: 300, y: -300, width: 156, height: 326)
        // Turned around twice.
        #expect(DesktopWidgetsLayout.global(DesktopWidgetsLayout.local(frame, on: screen), on: screen) == frame)
        // A full desktop still has a place.
        let place = DesktopWidgetsLayout.freePlace(
            for: DesktopWidgetSize.extraLarge.points, among: [area], in: area)
        // Inside.
        #expect(area.contains(CGRect(origin: place, size: DesktopWidgetSize.extraLarge.points)))
    }

    /// The sun by day, by night, and before the first sunrise that's known.
    @Test func sun() throws {
        // A day.
        let day = Date(timeIntervalSinceReferenceDate: 800_000_000)
        // Hours after its beginning.
        func hour(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }
        // Two days.
        let rises = [hour(6), hour(30)]
        // Their ends.
        let sets = [hour(18), hour(42)]
        // At noon.
        let noon = try #require(SunArc(rises: rises, sets: sets, now: hour(12)))
        // Halfway.
        #expect(noon.isDay && noon.progress(hour(12)) == 0.5)
        // At midnight.
        let night = try #require(SunArc(rises: rises, sets: sets, now: hour(24)))
        // Halfway.
        #expect(!night.isDay && night.progress(hour(24)) == 0.5)
        // Before the first sunrise.
        let early = try #require(SunArc(rises: rises, sets: sets, now: hour(3)))
        // Half a day is assumed.
        #expect(!early.isDay && early.start == hour(-6))
        // Nothing known.
        #expect(SunArc(rises: [], sets: [], now: day) == nil)
    }

    /// A month that starts on a Sunday, for people whose week starts on Monday and on Sunday.
    @Test func month() throws {
        // A calendar.
        var calendar = Calendar(identifier: .gregorian)
        // Without surprises.
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        // In English.
        calendar.locale = Locale(identifier: "en_US")
        // The 15th of November 2026.
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 15)))
        // Monday first.
        calendar.firstWeekday = 2
        // Six places before it.
        let monday = MonthGrid(date: date, calendar: calendar)
        // Six weeks.
        #expect(monday.weeks.count == 6 && monday.weeks[0] == [nil, nil, nil, nil, nil, nil, 1])
        // Starting with M.
        #expect(monday.weekdays.first == "M" && monday.weekdays.last == "S" && monday.today == 15)
        // Sunday first.
        calendar.firstWeekday = 1
        // Nothing before it.
        let sunday = MonthGrid(date: date, calendar: calendar)
        // Five weeks.
        #expect(sunday.weeks.count == 5 && sunday.weeks[0].first == 1 && sunday.weeks.allSatisfy { $0.count == 7 })
    }

    /// Photos of a folder come in turn, other files are left out, and pictures are made small.
    @Test func photos() async throws {
        // A folder.
        let folder = try folder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // Three pictures.
        for name in ["10.png", "2.png", "1.png"] { try Self.writePicture(to: folder.appendingPathComponent(name)) }
        // And a text.
        try Data("text".utf8).write(to: folder.appendingPathComponent("0.txt"))
        // What counts.
        let files = DesktopPhoto.files(at: folder.path)
        // As Finder sorts them.
        #expect(files.map(\.lastPathComponent) == ["1.png", "2.png", "10.png"])
        // One file stands for itself.
        #expect(DesktopPhoto.files(at: files[0].path).count == 1 && DesktopPhoto.files(at: "/nowhere").isEmpty)
        // Made small.
        let image = try #require(DesktopPhoto.image(at: files[0], pixels: 100))
        // In proportion.
        #expect(image.width == 100 && image.height == 50)
        // One after another.
        let day = Date(timeIntervalSinceReferenceDate: 0)
        // Every hour.
        let shown = (0..<4).map {
            DesktopPhoto.index(of: 3, at: day.addingTimeInterval(Double($0) * 3600), pace: 3600, skipped: 0)
        }
        // Around.
        #expect(shown == [0, 1, 2, 0])
        // Skipped, also long ago.
        #expect(DesktopPhoto.index(of: 3, at: day.addingTimeInterval(-3600), pace: 3600, skipped: 0) == 2)
        // None.
        #expect(DesktopPhoto.index(of: 0, at: day, pace: 3600, skipped: 0) == nil)
        // In a widget.
        let harness = FeatureHarness(DesktopWidgetsFeature.id)
        // With the folder.
        let model = DesktopWidgetModel(
            widget: DesktopWidget(kind: .photo, size: .small, display: "main", x: 0, y: 0, photo: folder.path),
            glances: harness.glances, settings: harness.settings)
        // Seen.
        model.setVisible(true)
        // Shown.
        #expect(await harness.eventually { model.photo != nil })
        // The folder is gone.
        model.change(
            to: DesktopWidget(
                id: model.widget.id, kind: .photo, size: .small, display: "main", x: 0, y: 0, photo: "/nowhere"))
        // Said.
        #expect(await harness.eventually { model.photoIsMissing && model.photo == nil })
        // Over.
        model.end()
    }

    /// Writes a gray picture that's twice as wide as high.
    private static func writePicture(to url: URL) throws {
        // Pixels.
        let context = try #require(
            CGContext(
                data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        // As a picture.
        let image = try #require(context.makeImage())
        // A file.
        let file = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        // Written.
        CGImageDestinationAddImage(file, image, nil)
        // Done.
        #expect(CGImageDestinationFinalize(file))
    }
}
