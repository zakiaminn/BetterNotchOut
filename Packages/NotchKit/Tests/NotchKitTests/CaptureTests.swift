import Foundation
import SystemBridge
import Testing

@testable import NotchKit

/// The capture picker's geometry and capture file names.
@Suite("Capture")
struct CaptureTests {
    /// Drags in any direction make the same rectangle; flipping and clamping are right.
    @Test func geometry() {
        // Down-right and up-left give the same rectangle.
        #expect(
            CaptureGeometry.rect(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 110, y: 70))
                == CGRect(x: 10, y: 20, width: 100, height: 50))
        // The reverse drag.
        #expect(
            CaptureGeometry.rect(from: CGPoint(x: 110, y: 70), to: CGPoint(x: 10, y: 20))
                == CGRect(x: 10, y: 20, width: 100, height: 50))
        // A point near the bottom of a 1000-point-high main display is near the top-left origin's bottom.
        #expect(CaptureGeometry.topLeft(CGPoint(x: 5, y: 990), mainHeight: 1000) == CGPoint(x: 5, y: 10))
        // A rectangle flips by its top edge.
        #expect(
            CaptureGeometry.flipped(CGRect(x: 0, y: 900, width: 50, height: 100), mainHeight: 1000)
                == CGRect(x: 0, y: 0, width: 50, height: 100))
        // Flipping twice gives it back.
        let rect = CGRect(x: 3, y: 40, width: 20, height: 30)
        // Its own inverse.
        #expect(CaptureGeometry.flipped(CaptureGeometry.flipped(rect, mainHeight: 800), mainHeight: 800) == rect)
        // Clamped into bounds.
        #expect(
            CaptureGeometry.clamp(CGPoint(x: -5, y: 500), to: CGRect(x: 0, y: 0, width: 100, height: 100))
                == CGPoint(x: 0, y: 100))
    }

    /// The front-most window under the pointer wins.
    @Test func windowUnderPointer() {
        // A front window inside a big back one.
        let front = CapturableWindow(
            id: 1, frame: CGRect(x: 100, y: 100, width: 200, height: 200), processID: 2, appName: "Front", title: "")
        // The back one.
        let back = CapturableWindow(
            id: 2, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), processID: 3, appName: "Back", title: "")
        // Inside both: the front one.
        #expect(CaptureGeometry.window(at: CGPoint(x: 150, y: 150), in: [front, back])?.id == 1)
        // Only inside the back one.
        #expect(CaptureGeometry.window(at: CGPoint(x: 500, y: 500), in: [front, back])?.id == 2)
        // Outside both.
        #expect(CaptureGeometry.window(at: CGPoint(x: 2000, y: 5), in: [front, back]) == nil)
    }

    /// Patterns fill their tokens and never make bad file names.
    @Test func fileNames() {
        // 11 December 2026, 20:15:04 UTC.
        let date = Date(timeIntervalSince1970: 1_797_020_104)
        // UTC, so the test doesn't depend on the machine.
        let utc = TimeZone(identifier: "UTC") ?? .current
        // The default pattern.
        #expect(
            CaptureFiles.name(
                pattern: "Screenshot {date} at {time}", date: date, app: "Safari", counter: 1, timeZone: utc)
                == "Screenshot 2026-12-11 at 20.15.04")
        // The app and counter, with a slash and colon cleaned.
        #expect(
            CaptureFiles.name(pattern: "{app}/{n}: shot", date: date, app: "Mail", counter: 7, timeZone: utc)
                == "Mail-7. shot")
        // Leading dots would hide the file.
        #expect(CaptureFiles.name(pattern: ".{app}", date: date, app: "X", counter: 1, timeZone: utc) == "X")
        // Never empty.
        #expect(CaptureFiles.name(pattern: "  ", date: date, app: "", counter: 1, timeZone: utc) == "Capture")
    }

    /// A taken name gets a number.
    @Test func unusedNames() {
        // A folder.
        let folder = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
        // Two names taken.
        let taken: Set<String> = ["/tmp/shots/Shot.png", "/tmp/shots/Shot 2.png"]
        // The first free one.
        let url = CaptureFiles.unusedURL(name: "Shot", fileExtension: "png", in: folder) { taken.contains($0.path) }
        // Three.
        #expect(url.lastPathComponent == "Shot 3.png")
        // A free name stays as is.
        #expect(
            CaptureFiles.unusedURL(name: "New", fileExtension: "mov", in: folder) { _ in false }.lastPathComponent
                == "New.mov")
    }

    /// A chosen folder that's gone falls back to a real one.
    @Test func folders() {
        // A missing folder isn't used.
        let folder = CaptureFiles.folder(setting: "/nonexistent-\(UUID().uuidString)")
        // Something that exists or the Desktop.
        #expect(!folder.path.contains("nonexistent"))
        // An existing folder is used.
        #expect(
            CaptureFiles.folder(setting: NSTemporaryDirectory()).standardizedFileURL.path
                == URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path)
    }
}
