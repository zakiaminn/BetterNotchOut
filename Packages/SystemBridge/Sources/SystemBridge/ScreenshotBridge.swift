import CoreGraphics
import Foundation
import ScreenCaptureKit

/// A window on screen that can be captured.
public struct CapturableWindow: Sendable, Equatable, Identifiable {
    /// The window server's number for it.
    public let id: CGWindowID
    /// Where it is, in global points with the origin at the top left of the main display.
    public let frame: CGRect
    /// The app that owns it.
    public let processID: pid_t
    /// The owning app's name.
    public let appName: String
    /// The window's title (empty without Screen Recording).
    public let title: String

    /// Creates a window description.
    /// - Parameters:
    ///   - id: The window number.
    ///   - frame: Its frame in global top-left points.
    ///   - processID: The owner's process.
    ///   - appName: The owner's name.
    ///   - title: The title.
    public init(id: CGWindowID, frame: CGRect, processID: pid_t, appName: String, title: String) {
        // Keep the number.
        self.id = id
        // Keep the frame.
        self.frame = frame
        // Keep the owner.
        self.processID = processID
        // Keep the owner's name.
        self.appName = appName
        // Keep the title.
        self.title = title
    }
}

/// Why a capture didn't happen.
public enum ScreenshotError: Error, Equatable, Sendable {
    /// Screen Recording isn't allowed.
    case notAllowed
    /// The area is off every display, or the window is gone.
    case nothingToCapture
    /// ScreenCaptureKit failed.
    case failed(String)
}

/// Takes still pictures of the screen.
public protocol ScreenCapturing: Sendable {
    /// Whether captures are allowed (Screen Recording granted). Never prompts.
    func isAllowed() -> Bool
    /// Captures an area of one display, without this app's own windows.
    /// - Parameter area: The area in global top-left points; it's clipped to the display under its center.
    /// - Returns: The picture at the display's full resolution.
    func capture(area: CGRect) async throws -> CGImage
    /// Captures one window on its own.
    /// - Parameter window: The window's number.
    func capture(window: CGWindowID) async throws -> CGImage
    /// The normal windows on screen, front to back, without this app's.
    func windows() async -> [CapturableWindow]
    /// Small pictures of several windows at once, for a switcher. Windows that can't be captured
    /// are left out.
    /// - Parameters:
    ///   - windows: The windows' numbers.
    ///   - longestSide: The longest side of each picture, in pixels.
    func previews(of windows: [CGWindowID], longestSide: Int) async -> [CGWindowID: CGImage]
}

extension ScreenCapturing {
    /// One capture after another; the real capturer does better.
    /// - Parameters:
    ///   - windows: The windows' numbers.
    ///   - longestSide: Ignored here.
    public func previews(of windows: [CGWindowID], longestSide: Int) async -> [CGWindowID: CGImage] {
        // The pictures so far.
        var pictures: [CGWindowID: CGImage] = [:]
        // Each window that can be captured.
        for window in windows { pictures[window] = try? await capture(window: window) }
        // All of them.
        return pictures
    }
}

/// The real capturer, built on ScreenCaptureKit (macOS 14).
public struct ScreenCaptureKitCapturer: ScreenCapturing {
    /// Creates the capturer.
    public init() {}

    /// Whether Screen Recording is granted. Never prompts.
    public func isAllowed() -> Bool {
        // The system's cached answer for this process.
        CGPreflightScreenCaptureAccess()
    }

    /// Captures an area of the display under its center, without this app's windows.
    /// - Parameter area: The area in global top-left points.
    public func capture(area: CGRect) async throws -> CGImage {
        // ScreenCaptureKit would prompt; the features ask through their own flow instead.
        guard isAllowed() else { throw ScreenshotError.notAllowed }
        // What's on screen now.
        let content = try await Self.shareableContent()
        // The display under the area's center, or the one it overlaps most.
        guard let display = Self.display(for: area, in: content.displays.map { ($0, $0.frame) }) else {
            // Off every display.
            throw ScreenshotError.nothingToCapture
        }
        // The part of the area on that display.
        let clipped = area.intersection(display.frame).integral
        // Nothing left after clipping.
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else {
            // Nothing to take.
            throw ScreenshotError.nothingToCapture
        }
        // This app's own windows (the picker, previews, the island) stay out of the picture.
        let own = content.applications.filter { $0.processID == getpid() }
        // The display without them.
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        // How to take it.
        let configuration = SCStreamConfiguration()
        // The area relative to the display's corner.
        configuration.sourceRect = clipped.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        // Pixels per point on that display.
        let scale = Self.scale(of: display.displayID)
        // Full resolution width.
        configuration.width = Int((clipped.width * scale).rounded())
        // Full resolution height.
        configuration.height = Int((clipped.height * scale).rounded())
        // No pointer in screenshots.
        configuration.showsCursor = false
        // The display's own resolution, not a scaled-down one.
        configuration.captureResolution = .best
        // Take it.
        return try await Self.take(filter, configuration)
    }

    /// Captures one window on its own, wherever it is.
    /// - Parameter window: The window's number.
    public func capture(window: CGWindowID) async throws -> CGImage {
        // ScreenCaptureKit would prompt; the features ask through their own flow instead.
        guard isAllowed() else { throw ScreenshotError.notAllowed }
        // What's on screen now.
        let content = try await Self.shareableContent()
        // The window, if it's still there.
        guard let target = content.windows.first(where: { $0.windowID == window }) else {
            // Closed since it was picked.
            throw ScreenshotError.nothingToCapture
        }
        // Just that window.
        let filter = SCContentFilter(desktopIndependentWindow: target)
        // How to take it.
        let configuration = SCStreamConfiguration()
        // The display it's mostly on decides the scale.
        let display = Self.display(for: target.frame, in: content.displays.map { ($0, $0.frame) })
        // Pixels per point there (2 on a Retina display).
        let scale = display.map { Self.scale(of: $0.displayID) } ?? 2
        // Full resolution width.
        configuration.width = Int((target.frame.width * scale).rounded())
        // Full resolution height.
        configuration.height = Int((target.frame.height * scale).rounded())
        // No pointer in screenshots.
        configuration.showsCursor = false
        // The display's own resolution.
        configuration.captureResolution = .best
        // Take it.
        return try await Self.take(filter, configuration)
    }

    /// The normal windows on screen, front to back, without this app's. Titles are empty without
    /// Screen Recording, but frames are always there.
    public func windows() async -> [CapturableWindow] {
        // The window server is asked off the main thread.
        await Task.detached(priority: .userInitiated) {
            // On-screen windows, front to back.
            guard
                let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]]
            else { return [CapturableWindow]() }
            // This process.
            let own = getpid()
            // Read each one.
            return list.compactMap { info -> CapturableWindow? in
                // Normal windows only (menus, the Dock and overlays sit on other layers).
                guard (info[kCGWindowLayer as String] as? Int) == 0 else { return nil }
                // The owner, if it isn't this app.
                guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != own else { return nil }
                // Its number.
                guard let number = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
                // Its frame.
                guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                    let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
                else { return nil }
                // Tiny windows are helpers, not something to capture.
                guard frame.width >= 40, frame.height >= 40 else { return nil }
                // Fully transparent windows can't be seen.
                guard ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0 else { return nil }
                // Describe it.
                return CapturableWindow(
                    id: number, frame: frame, processID: pid,
                    appName: info[kCGWindowOwnerName as String] as? String ?? "",
                    title: info[kCGWindowName as String] as? String ?? "")
            }
        }.value
    }

    /// Small pictures of several windows, asking for the window list once and capturing straight at
    /// the small size, so a switcher never holds full-size pictures.
    /// - Parameters:
    ///   - windows: The windows' numbers.
    ///   - longestSide: The longest side of each picture, in pixels.
    public func previews(of windows: [CGWindowID], longestSide: Int) async -> [CGWindowID: CGImage] {
        // Not allowed, or nothing to do.
        guard isAllowed(), !windows.isEmpty, let content = try? await Self.shareableContent() else { return [:] }
        // The ones asked for.
        let targets = content.windows.filter { windows.contains($0.windowID) }
        // The pictures so far.
        var pictures: [CGWindowID: CGImage] = [:]
        // One after another: they're small, and a burst would make the pointer stutter.
        for target in targets {
            // The switcher closed meanwhile.
            guard !Task.isCancelled else { break }
            // The size that fits.
            let size = Self.previewSize(of: target.frame.size, longestSide: longestSide)
            // Only the window.
            let filter = SCContentFilter(desktopIndependentWindow: target)
            // The picture's options.
            let configuration = SCStreamConfiguration()
            // Its width.
            configuration.width = Int(size.width)
            // Its height.
            configuration.height = Int(size.height)
            // Without the pointer.
            configuration.showsCursor = false
            // Scaled to the size above.
            configuration.scalesToFit = true
            // Taken; a window that just closed is skipped.
            pictures[target.windowID] = try? await Self.take(filter, configuration)
        }
        // All of them.
        return pictures
    }

    /// A window's size scaled down so its longest side fits, never up and never to nothing.
    /// - Parameters:
    ///   - size: The window's size.
    ///   - longestSide: The limit.
    static func previewSize(of size: CGSize, longestSide: Int) -> CGSize {
        // Its longest side.
        let longest = max(size.width, size.height)
        // An empty window.
        guard longest > 0 else { return CGSize(width: 1, height: 1) }
        // Down only.
        let scale = min(1, CGFloat(longestSide) / longest)
        // Whole pixels.
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    /// The display that should take an area: the one under its center, else the one it overlaps most.
    /// - Parameters:
    ///   - area: The area in global points.
    ///   - displays: Each display with its frame.
    static func display<Display>(for area: CGRect, in displays: [(Display, CGRect)]) -> Display? {
        // The area's center.
        let center = CGPoint(x: area.midX, y: area.midY)
        // The display under it.
        if let match = displays.first(where: { $0.1.contains(center) }) { return match.0 }
        // Otherwise the biggest overlap.
        let best = displays.max { first, second in
            // Overlapping areas, compared.
            overlap(area, first.1) < overlap(area, second.1)
        }
        // Only if it overlaps at all.
        guard let best, overlap(area, best.1) > 0 else { return nil }
        // That one.
        return best.0
    }

    /// How much of one rectangle lies inside another, in square points.
    /// - Parameters:
    ///   - first: One rectangle.
    ///   - second: The other.
    static func overlap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        // The shared part.
        let shared = first.intersection(second)
        // None.
        guard !shared.isNull else { return 0 }
        // Its area.
        return shared.width * shared.height
    }

    /// Pixels per point on a display (2 on Retina displays).
    /// - Parameter display: The display.
    static func scale(of display: CGDirectDisplayID) -> CGFloat {
        // The current mode.
        guard let mode = CGDisplayCopyDisplayMode(display), mode.width > 0 else { return 2 }
        // Pixels over points.
        return CGFloat(mode.pixelWidth) / CGFloat(mode.width)
    }

    /// What's on screen, from ScreenCaptureKit.
    private static func shareableContent() async throws -> SCShareableContent {
        // Turn its errors into ours.
        do {
            // On-screen windows only; the desktop's own windows aren't needed.
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            // Most often Screen Recording was turned off since the check.
            throw ScreenshotError.failed(error.localizedDescription)
        }
    }

    /// Takes one picture.
    /// - Parameters:
    ///   - filter: What to include.
    ///   - configuration: Size and options.
    private static func take(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws
        -> CGImage
    {
        // Turn its errors into ours.
        do {
            // One frame.
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            // Hand the reason on.
            throw ScreenshotError.failed(error.localizedDescription)
        }
    }
}

/// A capturer for tests: pictures come from closures, so nothing touches the screen.
public struct MemoryScreenCapturer: ScreenCapturing {
    /// Whether captures are allowed.
    public var allowed: Bool
    /// Makes the picture of an area.
    public var areaImage: @Sendable (CGRect) throws -> CGImage
    /// Makes the picture of a window.
    public var windowImage: @Sendable (CGWindowID) throws -> CGImage
    /// The window list.
    public var windowList: [CapturableWindow]

    /// Creates a capturer.
    /// - Parameters:
    ///   - allowed: Whether Screen Recording counts as granted.
    ///   - windowList: The windows it reports.
    ///   - areaImage: Makes the picture of an area.
    ///   - windowImage: Makes the picture of a window.
    public init(
        allowed: Bool = true, windowList: [CapturableWindow] = [],
        areaImage: @escaping @Sendable (CGRect) throws -> CGImage,
        windowImage: @escaping @Sendable (CGWindowID) throws -> CGImage = { _ in
            // No windows unless a test says so.
            throw ScreenshotError.nothingToCapture
        }
    ) {
        // Keep the answer.
        self.allowed = allowed
        // Keep the windows.
        self.windowList = windowList
        // Keep the area maker.
        self.areaImage = areaImage
        // Keep the window maker.
        self.windowImage = windowImage
    }

    /// Whether captures are allowed.
    public func isAllowed() -> Bool {
        // As set.
        allowed
    }

    /// The area's picture from the closure.
    /// - Parameter area: The area.
    public func capture(area: CGRect) async throws -> CGImage {
        // Refused like the real one.
        guard allowed else { throw ScreenshotError.notAllowed }
        // Made by the test.
        return try areaImage(area)
    }

    /// The window's picture from the closure.
    /// - Parameter window: The window's number.
    public func capture(window: CGWindowID) async throws -> CGImage {
        // Refused like the real one.
        guard allowed else { throw ScreenshotError.notAllowed }
        // Made by the test.
        return try windowImage(window)
    }

    /// The windows as set.
    public func windows() async -> [CapturableWindow] {
        // As set.
        windowList
    }
}
