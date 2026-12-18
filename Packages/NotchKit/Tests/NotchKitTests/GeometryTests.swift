// CoreGraphics provides CGRect.
import CoreGraphics
// NotchUI provides IslandMetrics.
import NotchUI
// SwiftUI provides Path.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Tests for notch detection and per-presentation layout.
@Suite("Notch geometry and layout")
struct GeometryTests {
    /// A 14" MacBook Pro at "More Space": the values this Mac's NSScreen reports.
    @Test func hardwareNotchOnMacBookPro14() {
        // The built-in display frame.
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        // Resolve with the reported insets and strips.
        let geometry = NotchGeometry.resolve(
            screenFrame: screen, safeAreaTop: 38, auxiliaryLeftWidth: 790, auxiliaryRightWidth: 790,
            menuBarHeight: 38, virtualNotchWidth: 196)
        // It's a real notch.
        #expect(geometry.hasHardwareNotch)
        // 220 pt wide, 38 pt tall, flush with the top edge, between the two strips.
        #expect(geometry.notchRect == CGRect(x: 790, y: 1131, width: 220, height: 38))
    }

    /// The same display arranged to the right of another one keeps its offset.
    @Test func hardwareNotchOnOffsetDisplay() {
        // The built-in display placed at x = 1920.
        let screen = CGRect(x: 1920, y: -200, width: 1512, height: 982)
        // Resolve with symmetric strips.
        let geometry = NotchGeometry.resolve(
            screenFrame: screen, safeAreaTop: 32, auxiliaryLeftWidth: 650, auxiliaryRightWidth: 650,
            menuBarHeight: 32, virtualNotchWidth: 196)
        // The notch is offset by the display origin.
        #expect(geometry.notchRect == CGRect(x: 2570, y: 750, width: 212, height: 32))
    }

    /// External displays get a virtual notch at top-center, as tall as the menu bar.
    @Test func virtualNotchOnExternalDisplay() {
        // A 1920 × 1080 display above the built-in one.
        let screen = CGRect(x: 0, y: 1169, width: 1920, height: 1080)
        // No inset and no strips.
        let geometry = NotchGeometry.resolve(
            screenFrame: screen, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil,
            menuBarHeight: 25, virtualNotchWidth: 196)
        // Not a real notch.
        #expect(geometry.hasHardwareNotch == false)
        // Centered, flush with the top, menu-bar tall.
        #expect(geometry.notchRect == CGRect(x: 862, y: 2224, width: 196, height: 25))
    }

    /// An auto-hidden menu bar reports zero height; the virtual notch still gets a height.
    @Test func virtualNotchWithHiddenMenuBar() {
        // A display with no visible menu bar.
        let geometry = NotchGeometry.resolve(
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), safeAreaTop: 0,
            auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 0, virtualNotchWidth: 196)
        // Falls back to 24 pt.
        #expect(geometry.notchRect.height == 24)
    }

    /// Each presentation grows from the notch; window frames stay centered and top-anchored.
    @Test func layoutGrowsFromTheNotch() {
        // The MacBook Pro geometry from above.
        let geometry = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            notchRect: CGRect(x: 790, y: 1131, width: 220, height: 38), hasHardwareNotch: true)
        // Layout with the standard metrics.
        let layout = IslandLayout(geometry: geometry)
        // Closed is exactly the notch.
        #expect(layout.bodySize(for: .closed) == CGSize(width: 220, height: 38))
        // Peek is larger than closed but smaller than open.
        #expect(layout.bodySize(for: .peek).width > 220)
        // Open is the widest.
        #expect(layout.bodySize(for: .open).width > layout.bodySize(for: .popup).width)
        // Every presentation's window is centered on the notch and touches the top edge.
        for presentation in IslandPresentation.allCases {
            // The frame for this presentation.
            let frame = layout.windowFrame(for: presentation)
            // Centered on x = 900.
            #expect(frame.midX == 900)
            // Top edge at the top of the screen.
            #expect(frame.maxY == 1169)
            // The window includes both flares.
            #expect(frame.width == layout.bodySize(for: presentation).width + 2 * layout.topRadius(for: presentation))
        }
    }

    /// The resize corner takes clicks in the margins only, never over a tab's bottom-right button.
    @Test func resizeCornerLeavesTheContentAlone() throws {
        // The square in the panel's corner.
        let square = CGRect(x: 0, y: 0, width: 44, height: 44)
        // Below a tab, and below the dock.
        for bottom in [TabBarGeometry.bottomPadding, TabBarGeometry.dockPadding] {
            // The margins.
            let margin = CGSize(width: TabBarGeometry.sidePadding, height: bottom)
            // What takes clicks.
            let path = CornerMargin(margin: margin).path(in: square)
            // The tab's content in that square.
            let content = CGRect(x: 0, y: 0, width: 44 - margin.width, height: 44 - margin.height)
            // Its last point before the corner is free.
            #expect(!path.contains(CGPoint(x: content.maxX - 0.5, y: content.maxY - 0.5)))
            // So are its other edges.
            #expect(!path.contains(CGPoint(x: 1, y: content.maxY - 0.5)))
            // Along the right too.
            #expect(!path.contains(CGPoint(x: content.maxX - 0.5, y: 1)))
            // Past the content, the corner can be grabbed.
            #expect(path.contains(CGPoint(x: content.maxX + 1, y: content.maxY + 1)))
            // Along the bottom as well.
            #expect(path.contains(CGPoint(x: 1, y: 43)))
        }
        // The drawn curve.
        let curve = GripShape(cornerRadius: 28).path(in: square)
        // Points along it.
        for step in 1...20 {
            // This far along.
            let point = try #require(curve.trimmedPath(from: 0, to: Double(step) / 20).currentPoint)
            // Right of the tab's content or below it, half the line's thickness included.
            #expect(
                point.x - 1 >= 44 - TabBarGeometry.sidePadding || point.y - 1 >= 44 - TabBarGeometry.bottomPadding)
        }
    }
}
