// AppKit provides NSScreen.
import AppKit
// NotchUI provides IslandMetrics (the virtual notch width).
import NotchUI

/// A display's identity, stable while it stays connected.
public typealias DisplayID = CGDirectDisplayID

/// Where the notch (real or virtual) sits on one display, in AppKit screen coordinates
/// (origin bottom-left of the main display, y grows up).
public struct NotchGeometry: Equatable, Sendable {
    /// The display's full frame.
    public var screenFrame: CGRect
    /// The notch: the camera housing on notched MacBooks, or a virtual one at top-center elsewhere.
    public var notchRect: CGRect
    /// True when `notchRect` is a real camera housing.
    public var hasHardwareNotch: Bool

    /// Creates a geometry from already-resolved rects.
    /// - Parameters:
    ///   - screenFrame: The display's full frame.
    ///   - notchRect: The notch rect in the same coordinates.
    ///   - hasHardwareNotch: Whether the rect is a real camera housing.
    public init(screenFrame: CGRect, notchRect: CGRect, hasHardwareNotch: Bool) {
        // Store the screen frame.
        self.screenFrame = screenFrame
        // Store the notch rect.
        self.notchRect = notchRect
        // Store the kind.
        self.hasHardwareNotch = hasHardwareNotch
    }

    /// Works out the notch from the values NSScreen reports. Pure, so it can be unit-tested.
    ///
    /// On notched displays macOS reports the menu-bar strips left and right of the camera housing
    /// (`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`) and a non-zero top safe-area inset; the
    /// housing is the gap between the two strips. Only their widths are used, so the result
    /// doesn't depend on which coordinate space those rects are reported in.
    /// - Parameters:
    ///   - screenFrame: `NSScreen.frame`.
    ///   - safeAreaTop: `NSScreen.safeAreaInsets.top` (0 on displays without a notch).
    ///   - auxiliaryLeftWidth: Width of `auxiliaryTopLeftArea`, if any.
    ///   - auxiliaryRightWidth: Width of `auxiliaryTopRightArea`, if any.
    ///   - menuBarHeight: Height of the menu bar on this display (0 if it auto-hides).
    ///   - virtualNotchWidth: Width to use for the virtual notch.
    public static func resolve(
        screenFrame: CGRect,
        safeAreaTop: CGFloat,
        auxiliaryLeftWidth: CGFloat?,
        auxiliaryRightWidth: CGFloat?,
        menuBarHeight: CGFloat,
        virtualNotchWidth: CGFloat
    ) -> NotchGeometry {
        // A real notch needs a top inset and both side strips.
        if safeAreaTop > 0, let left = auxiliaryLeftWidth, let right = auxiliaryRightWidth {
            // The housing is whatever the two strips don't cover.
            let width = screenFrame.width - left - right
            // Guard against odd values (e.g. both strips spanning the screen).
            if width > 0 {
                // The housing starts where the left strip ends.
                let rect = CGRect(
                    x: screenFrame.minX + left,
                    y: screenFrame.maxY - safeAreaTop,
                    width: width,
                    height: safeAreaTop)
                // Report a hardware notch.
                return NotchGeometry(screenFrame: screenFrame, notchRect: rect, hasHardwareNotch: true)
            }
        }
        // No housing: use the menu bar height, or a sensible fallback if the menu bar auto-hides.
        let height = menuBarHeight > 0 ? menuBarHeight : 24
        // Center the virtual notch at the top of the display, on whole points.
        let rect = CGRect(
            x: (screenFrame.midX - virtualNotchWidth / 2).rounded(),
            y: screenFrame.maxY - height,
            width: virtualNotchWidth,
            height: height)
        // Report a virtual notch.
        return NotchGeometry(screenFrame: screenFrame, notchRect: rect, hasHardwareNotch: false)
    }

    /// Reads the notch for a live screen.
    /// - Parameters:
    ///   - screen: The screen to measure.
    ///   - metrics: Supplies the virtual notch width.
    ///   - ignoreHardwareNotch: Treat a notched display as notch-less (a debug setting for testing
    ///     the floating pill without an external display).
    @MainActor
    public static func resolve(
        for screen: NSScreen, metrics: IslandMetrics, ignoreHardwareNotch: Bool = false
    ) -> NotchGeometry {
        // The menu bar height is the strip between the visible frame and the top of the screen.
        let menuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
        // Hand the raw values to the pure resolver.
        return resolve(
            screenFrame: screen.frame,
            // A zero inset makes the resolver fall back to a virtual notch.
            safeAreaTop: ignoreHardwareNotch ? 0 : screen.safeAreaInsets.top,
            auxiliaryLeftWidth: screen.auxiliaryTopLeftArea?.width,
            auxiliaryRightWidth: screen.auxiliaryTopRightArea?.width,
            menuBarHeight: menuBarHeight,
            virtualNotchWidth: metrics.virtualNotchWidth)
    }
}

extension NSScreen {
    /// The Core Graphics display ID for this screen, used to key per-display windows.
    public var displayID: DisplayID? {
        // AppKit stores it in the device description under "NSScreenNumber".
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
