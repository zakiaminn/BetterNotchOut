// CoreGraphics provides the rectangles.
import CoreGraphics
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import NotchKit

/// Converting between AppKit's and the window server's coordinates, and finding displays.
@Suite("Screen map")
struct ScreenMapTests {
    /// A laptop display with a taller external one to its right, in top-left points.
    private let areas = [
        ScreenArea(
            displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 33, width: 1512, height: 870)),
        ScreenArea(
            displayID: 2, frame: CGRect(x: 1512, y: -200, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1512, y: -176, width: 2560, height: 1416)),
    ]

    /// Flipping twice gives the same rectangle, and the menu bar ends up at the top.
    @Test func flips() {
        // The bottom 100 points of a 982-point display in AppKit's system.
        let bottom = CGRect(x: 10, y: 0, width: 200, height: 100)
        // Flipped.
        let flipped = ScreenMap.flip(bottom, primaryHeight: 982)
        // Near the bottom, measured from the top.
        #expect(flipped == CGRect(x: 10, y: 882, width: 200, height: 100))
        // And back.
        #expect(ScreenMap.flip(flipped, primaryHeight: 982) == bottom)
        // Points too.
        #expect(ScreenMap.flip(CGPoint(x: 5, y: 982), primaryHeight: 982) == CGPoint(x: 5, y: 0))
    }

    /// A window belongs to the display it overlaps most; one off every display to the nearest.
    @Test func findsTheDisplay() {
        // Mostly on the second display.
        #expect(ScreenMap.area(for: CGRect(x: 1400, y: 100, width: 600, height: 400), in: areas)?.displayID == 2)
        // Mostly on the first.
        #expect(ScreenMap.area(for: CGRect(x: 1100, y: 100, width: 600, height: 400), in: areas)?.displayID == 1)
        // Left of everything.
        #expect(ScreenMap.area(for: CGRect(x: -900, y: 100, width: 300, height: 300), in: areas)?.displayID == 1)
        // No displays.
        #expect(ScreenMap.area(for: .zero, in: []) == nil)
    }

    /// A pointer pushed against an edge still counts as on that display.
    @Test func findsTheDisplayUnderAPoint() {
        // The very top of the first display.
        #expect(ScreenMap.area(at: CGPoint(x: 700, y: 0), in: areas)?.displayID == 1)
        // On the second.
        #expect(ScreenMap.area(at: CGPoint(x: 2000, y: -150), in: areas)?.displayID == 2)
        // Above the first, beside the second.
        #expect(ScreenMap.area(at: CGPoint(x: 700, y: -150), in: areas) == nil)
    }
}
