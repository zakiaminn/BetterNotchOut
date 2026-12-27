// CoreGraphics gives the pixels of a picture.
import CoreGraphics
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the theme and the motion system.
import NotchUI
// SwiftUI provides the views and the renderer.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The wings of the closed island are as wide as their status items need (CORE-10): a number is never cut off,
/// never behind the camera housing and never at the edge.
@MainActor
@Suite("Status wings")
struct StatusWingTests {
    /// A 14-inch MacBook Pro.
    static let notched = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        notchRect: CGRect(x: 663, y: 950, width: 186, height: 32), hasHardwareNotch: true)
    /// An external display.
    static let external = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
        notchRect: CGRect(x: 1182, y: 1415, width: 196, height: 25), hasHardwareNotch: false)

    /// What the user can set that changes how wide a number is or how much room it has.
    struct Look: Sendable, CustomTestStringConvertible {
        /// The typeface.
        var design = IslandFontDesign.system
        /// The text's size.
        var text = IslandTextSize.standard
        /// The minimal layout's scale; nil when it's off.
        var minimal: Double?
        /// The closed island's size.
        var pill = 1.0

        /// Names a failure.
        var testDescription: String {
            // Everything in one line.
            "\(design) \(text), minimal \(minimal.map { "\($0)" } ?? "off"), pill \(pill)"
        }

        /// The usual one, every typeface and text size, and the ends of both scales.
        static let all = [
            Look(), Look(minimal: 0.85), Look(minimal: 0.6), Look(minimal: 1), Look(pill: 0.7), Look(pill: 1.4),
            Look(design: .monospaced), Look(design: .rounded), Look(design: .serif), Look(text: .small),
            Look(text: .large), Look(text: .extraLarge), Look(design: .rounded, text: .extraLarge, minimal: 0.85),
        ]
    }

    /// The services with a look.
    /// - Parameter look: What the user set.
    private func makeServices(_ look: Look = Look()) -> IslandServices {
        // In memory.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // The typeface.
        settings[AppearanceSettings.fontDesign] = look.design
        // The text's size.
        settings[AppearanceSettings.textSize] = look.text
        // The minimal layout.
        settings[AppearanceSettings.minimalEnabled] = look.minimal != nil
        // Its scale.
        settings[AppearanceSettings.minimalScale] = look.minimal ?? 1
        // The closed island's size.
        settings[AppearanceSettings.pillScale] = look.pill
        // Nothing else.
        return IslandServices(
            settings: settings, motion: MotionSystem(readSystemReduceMotion: { false }), tabs: TabRegistry(),
            buttons: HeaderButtonRegistry(), status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
    }

    /// The bell as Notifications posts it.
    /// - Parameter badge: The number.
    private func bell(_ badge: String?) -> IslandStatusItem {
        // On the trailing side.
        IslandStatusItem(
            id: "bell", systemImage: "bell.fill", tint: RGBAColor(red: 1, green: 0.3, blue: 0.3), badge: badge,
            priority: 5, accessibilityLabel: "new notifications")
    }

    /// The closed island's layout as the app makes it.
    /// - Parameters:
    ///   - services: The services.
    ///   - geometry: The display.
    private func layout(_ services: IslandServices, on geometry: NotchGeometry) -> IslandLayout {
        // A coordinator that isn't started shows nothing.
        DisplayCoordinator(services: services).layout(geometry: geometry, displayKey: "test", island: nil)
    }

    /// Which columns of pixels a view draws something bright into, with two pixels for each point.
    /// - Parameter view: The view.
    private func columns(of view: some View) throws -> [Bool] {
        // Without a window.
        let renderer = ImageRenderer(content: view)
        // As on the displays.
        renderer.scale = 2
        // The picture.
        let picture = try #require(renderer.cgImage)
        // Its size.
        let (width, height) = (picture.width, picture.height)
        // Red, green, blue and alpha of each pixel, over nothing.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        // Drawn into them.
        try pixels.withUnsafeMutableBytes { bytes in
            // One byte for each part.
            let context = try #require(
                CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // All of it.
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // Each column.
        return (0..<width).map { x in
            // Anything in it that's bright enough to be seen; black and empty pixels aren't.
            (0..<height).contains { y in
                // Red, green or blue.
                pixels[((y * width + x) * 4)..<((y * width + x) * 4 + 3)].contains { $0 > 50 }
            }
        }
    }

    /// The island at rest: its content in its outline, as large as its window.
    /// - Parameters:
    ///   - services: The services.
    ///   - layout: Its layout.
    private func island(_ services: IslandServices, layout: IslandLayout) -> some View {
        // Without the view around it, which takes files that are dropped: the renderer can't draw that.
        ClosedIslandContent(
            layout: layout, bodySize: layout.bodySize(for: .closed),
            flare: layout.style == .notch ? layout.topRadius(for: .closed) : 0, services: services
        )
        // On black, and cut off where the island ends.
        .background(.black).clipShape(layout.shape(for: .closed))
        // The look.
        .environment(\.islandTheme, services.theme)
    }

    /// Every number is drawn whole, beside the housing or the clock, and clear of the edge, on both kinds of display
    /// and with every look (issue 117).
    @Test(arguments: Look.all) func everyNumberIsReadable(_ look: Look) throws {
        // Both kinds of display.
        for geometry in [Self.notched, Self.external] {
            // One digit, two narrow ones, two wide ones, and the longest text there is.
            for badge in ["9", "10", "11", "88", "99+"] {
                // The look.
                let services = makeServices(look)
                // The bell.
                services.status.set(bell(badge))
                // The island's layout.
                let layout = layout(services, on: geometry)
                // The island.
                let drawn = try columns(of: island(services, layout: layout))
                // The same item with all the room it wants.
                let free = try columns(
                    of: StatusWingView(item: bell(badge)).fixedSize().padding(4)
                        .environment(\.islandTheme, services.theme))
                // How wide that is, from the first pixel to the last.
                let whole = try #require(free.lastIndex(of: true)) - (try #require(free.firstIndex(of: true)))
                // Where the housing, or the clock's part, ends.
                let middle = max(
                    geometry.hasHardwareNotch ? geometry.notchRect.width : 0,
                    geometry.notchRect.width * layout.closedScale)
                // In pixels from the left of the picture.
                let start = Int((CGFloat(drawn.count) + middle * 2) / 2)
                // Where the island's body ends, without the flare.
                let end = Int((CGFloat(drawn.count) / 2 + layout.bodySize(for: .closed).width).rounded())
                // What it's about, for a failure.
                let place = "\(badge) on the \(geometry.hasHardwareNotch ? "notch" : "external display")"
                // Some of the wing can be seen.
                try #require(start < end, "\(place): all of it is behind the camera")
                // What's drawn there.
                let wing = drawn[start..<end]
                // The first pixel.
                let first = try #require(wing.firstIndex(of: true), "\(place)")
                // The last one.
                let last = try #require(wing.lastIndex(of: true), "\(place)")
                // All of it, give or take a pixel for where the edges fall.
                #expect(abs((last - first) - whole) <= 1, "\(place): \(last - first) of \(whole) pixels")
                // At least half a point of black before it and behind it.
                #expect(first > start && last < end - 1, "\(place): \(first)...\(last) in \(start)..<\(end)")
                // Nothing is behind the housing.
                if geometry.hasHardwareNotch {
                    // Its left edge.
                    let left = drawn.count - start
                    // Black all the way.
                    #expect(!drawn[left..<start].contains(true), "\(place): something is behind the camera")
                }
            }
        }
    }

    /// One digit and a symbol alone leave the island as small as it was.
    @Test func smallItemsKeepTheIslandSmall() {
        // A symbol, and with each digit.
        for badge in [nil] + (0...9).map(String.init) {
            // The usual size and the minimal one.
            let (services, minimal) = (makeServices(), makeServices(Look(minimal: 0.85)))
            // The bell on both.
            for status in [services.status, minimal.status] { status.set(bell(badge)) }
            // On the notch.
            #expect(layout(services, on: Self.notched).statusWingWidth == 30, "\(badge ?? "no number")")
            // On another display.
            #expect(layout(services, on: Self.external).statusWingWidth == 30, "\(badge ?? "no number")")
            // Smaller by the minimal layout's scale.
            #expect(layout(minimal, on: Self.external).statusWingWidth == 25.5, "\(badge ?? "no number")")
        }
        // Without an item there are no wings.
        #expect(layout(makeServices(), on: Self.notched).statusWingWidth == 0)
    }

    /// The island only grows from 9 to 10 and from 99 to 99+, not with every number in between.
    @Test func mostNumbersDoNotMoveTheIsland() {
        // With each typeface.
        for design in IslandFontDesign.allCases {
            // The services.
            let services = makeServices(Look(design: design))
            // The width for each number.
            let widths = (1...100).map { count in
                // As the feature writes it.
                services.status.set(bell(count > 99 ? "99+" : "\(count)"))
                // The whole layout.
                return layout(services, on: Self.external).bodySize(for: .closed).width
            }
            // Where it changed.
            let changes = (1..<widths.count).filter { widths[$0] != widths[$0 - 1] }.map { $0 + 1 }
            // At ten and at a hundred.
            #expect(changes == [10, 100], "\(design)")
            // Wider each time.
            #expect(widths[0] < widths[9] && widths[9] < widths[99], "\(design)")
        }
    }

    /// The world clock's time has no symbol and fits too, also with other digits.
    @Test(arguments: ["9:58", "23:58", "٢٣:٥٨", "২৩:৫৮", "२३:५८"]) func timesFit(_ time: String) throws {
        // The services.
        let services = makeServices()
        // The time beside the notch.
        let item = IslandStatusItem(id: "city", badge: time, side: .leading, accessibilityLabel: "Tokyo")
        // Posted.
        services.status.set(item)
        // The layout.
        let layout = layout(services, on: Self.notched)
        // The island.
        let drawn = try columns(of: island(services, layout: layout))
        // The time with all the room it wants.
        let free = try columns(
            of: StatusWingView(item: item).fixedSize().padding(4).environment(\.islandTheme, services.theme))
        // Left of the housing; nothing else is on the island.
        let ink = drawn.indices.filter { drawn[$0] }
        // Its first and last pixel.
        let (first, last) = (try #require(ink.first), try #require(ink.last))
        // How wide it should be.
        let whole = try #require(free.lastIndex(of: true)) - (try #require(free.firstIndex(of: true)))
        // All of it.
        #expect(abs((last - first) - whole) <= 1)
        // Before the housing.
        #expect(CGFloat(last) < CGFloat(drawn.count) / 2 - Self.notched.notchRect.width)
        // Inside the island: after the flare.
        #expect(CGFloat(first) > 2 * layout.topRadius(for: .closed))
    }

    /// The clock in the middle keeps the room it has without any items, however wide the wings are.
    @Test(arguments: Look.all) func theClockKeepsItsRoom(_ look: Look) {
        // The services.
        let services = makeServices(look)
        // Without items.
        let alone = layout(services, on: Self.external).bodySize(for: .closed).width
        // The longest number.
        services.status.set(bell("99+"))
        // With it.
        let layout = layout(services, on: Self.external)
        // What the wings leave; the island is made of even points, so it can be a little more.
        #expect(layout.bodySize(for: .closed).width - 2 * layout.statusWingWidth >= alone - 2)
        // Never less than the clock's part.
        #expect(
            layout.bodySize(for: .closed).width - 2 * layout.statusWingWidth
                >= Self.external.notchRect.width * layout.closedScale)
    }

    /// An activity has a width of its own, whatever number is waiting behind it.
    @Test func activitiesKeepTheirWidth() {
        // The usual size and the minimal one.
        for look in [Look(), Look(minimal: 0.85)] {
            // Narrower than the usual wing, and wider.
            for width in [20, 64] as [CGFloat] {
                // The services.
                let services = makeServices(look)
                // Something going on.
                services.activities.set(
                    LiveActivity(
                        id: "timer", priority: .nowPlaying, wingWidth: width, leading: { EmptyView() },
                        trailing: { EmptyView() }, minimal: { EmptyView() }))
                // With one digit.
                services.status.set(bell("1"))
                // The width.
                let one = layout(services, on: Self.notched).statusWingWidth
                // With the longest number.
                services.status.set(bell("99+"))
                // The same.
                #expect(layout(services, on: Self.notched).statusWingWidth == one)
                // The larger of the two usual widths.
                let usual = max(30 * services.minimalScale, (width * services.minimalScale).rounded())
                // As it always was.
                #expect(one == usual)
            }
        }
    }

    /// From 9 to 10 the island grows frame by frame, and the next numbers don't move it.
    @Test func growsSmoothlyAndOnce() async throws {
        // The services.
        let services = makeServices()
        // Nine.
        services.status.set(bell("9"))
        // Not started, so nothing shows.
        let coordinator = DisplayCoordinator(services: services)
        // An island without a window.
        let island = IslandController(
            displayID: 1, layout: coordinator.layout(geometry: Self.external, displayKey: "test", island: nil),
            settings: services.settings, motion: services.motion, scheduler: ManualScheduler(),
            input: FakeInputMonitor())
        // It asks the coordinator for its layout.
        coordinator.connect(island, geometry: Self.external, displayKey: "test")
        // On screen.
        island.setHideReasons([])
        // Its frames, by hand.
        let frames = SteppedFrames()
        // From here on it moves instead of jumping.
        island.pose.frameSource = frames
        // How often the items asked for a new layout.
        var changes = 0
        // As the app follows them.
        let watcher = coordinator.followStatus {
            // Counted.
            changes += 1
            // As for every island.
            island.onNeedsLayout?(true)
        }
        // Done at the end.
        defer { watcher.cancel() }
        /// Posts a number and waits until the coordinator has heard of it.
        func post(_ badge: String) async {
            // How often so far.
            let before = changes
            // The number.
            services.status.set(bell(badge))
            // A few turns of the main thread; tries, not seconds.
            for _ in 0..<1000 where changes == before { await Task.yield() }
        }
        // As it is with one digit.
        let small = island.pose.current.outline.width
        // Ten.
        await post("10")
        // Heard, and nothing has jumped.
        #expect(changes == 1 && island.pose.isMoving && island.pose.current.outline.width == small)
        // The widths on the way.
        var widths: [CGFloat] = []
        // Until it rests.
        while frames.isRunning, widths.count < 600 {
            // One frame.
            frames.run(limit: 1)
            // Noted.
            widths.append(island.pose.current.outline.width)
        }
        // Where it ends.
        let large = island.layout.shapeSize(for: .closed).width
        // Wider, and there.
        #expect(large > small && widths.last == large)
        // In many small steps.
        #expect(widths.count > 10 && zip([small] + widths, widths).allSatisfy { abs($1 - $0) < 3 })
        // The next numbers.
        for badge in ["11", "12", "47", "99"] {
            // Posted.
            await post(badge)
            // Still.
            #expect(!island.pose.isMoving && island.layout.shapeSize(for: .closed).width == large, "\(badge)")
        }
        // Each was heard.
        #expect(changes == 5)
        // Looked at in the tab.
        services.status.remove(id: "bell")
        // Heard.
        for _ in 0..<1000 where changes == 5 { await Task.yield() }
        // To its end.
        frames.run()
        // No wings.
        #expect(island.layout.statusWingWidth == 0 && !island.pose.isMoving)
    }
}
