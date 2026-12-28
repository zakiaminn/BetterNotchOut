// AppKit provides a window of our own to look at.
import AppKit
// CoreGraphics provides rectangles.
import CoreGraphics
// Foundation provides data and defaults.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// Vision provides the picture handler.
import Vision

// The code under test.
@testable import SystemBridge

/// The bridges behind the lock screen and Face Unlock. Nothing here locks a screen, raises a window,
/// types a key, clicks or uses the camera.
@Suite("Lock screen bridges")
struct LockScreenBridgeTests {
    /// Everything the lock Space needs is there on this macOS, and the kill switch turns it off.
    @Test func lockSpaceChecksItself() async throws {
        // Its own suite.
        let name = "lockspace-\(UUID().uuidString)"
        // The defaults.
        let defaults = try #require(UserDefaults(suiteName: name))
        // Removed afterwards.
        defer { defaults.removePersistentDomain(forName: name) }
        // A bridge.
        let bridge = LockSpaceBridge(defaultsSuiteName: name)
        // Every call is there.
        #expect(await bridge.availability() == .available)
        // Switched off.
        LockSpaceBridge.killSwitch.setEngaged(true, in: defaults)
        // It says so.
        #expect(await bridge.availability() == .killed)
        // And raises nothing.
        #expect(await bridge.raise([1]) == false)
        // Windows that were never raised can be lowered without harm.
        await bridge.lower([1])
    }

    /// Windows that aren't on screen are never raised.
    @Test func lockSpaceSkipsMissingWindows() async {
        // Its own suite.
        let bridge = LockSpaceBridge(defaultsSuiteName: "lockspace-\(UUID().uuidString)")
        // No windows and AppKit's "not on screen".
        #expect(await bridge.raise([]) == false)
        // Neither one makes a Space.
        #expect(await bridge.raise([0, -1]) == false)
    }

    /// The bridge says where the window server draws a window, from the top left of the main display. If a macOS
    /// version changed that, a window that's drawn too small above the lock screen would go unnoticed.
    @MainActor
    @Test func lockSpaceSeesWhereWindowsAre() async throws {
        // Its own suite.
        let bridge = LockSpaceBridge(defaultsSuiteName: "lockspace-\(UUID().uuidString)")
        // Far off every screen, so nobody sees it.
        let frame = CGRect(x: -9000, y: -9000, width: 120, height: 40)
        // An empty window.
        let window = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // This test releases it.
        window.isReleasedWhenClosed = false
        // On screen, as far as the window server is concerned.
        window.orderFrontRegardless()
        // The window server hears of it now, not at the end of this turn.
        CATransaction.flush()
        // The main display's height; AppKit measures from its bottom.
        let height = try #require(NSScreen.screens.first?.frame.height)
        // The same place, measured from the top.
        let wanted = CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
        // Where it's drawn, right away.
        var drawn = await bridge.drawnFrame(of: window.windowNumber)
        // It's known from now on.
        #expect(drawn != nil)
        // A small window can be a point off until the next refresh.
        for _ in 0..<100 where drawn != wanted {
            // A moment.
            try await Task.sleep(for: .milliseconds(20))
            // Again.
            drawn = await bridge.drawnFrame(of: window.windowNumber)
        }
        // Exactly there.
        #expect(drawn == wanted)
        // Gone.
        window.close()
        // Numbers that AppKit gives to windows that aren't on screen, and one that no window has.
        for number in [0, -1, Int(UInt32.max)] {
            // Nobody can say.
            #expect(await bridge.drawnFrame(of: number) == nil)
        }
    }

    /// The double behaves like the bridge.
    @Test func memoryLockSpace() async {
        // One that works.
        let space = MemoryLockSpace()
        // Two windows up.
        await space.raise([1, 2])
        // One down.
        await space.lower([1, 3])
        // One left.
        #expect(await space.raised == [2])
        // One that can't.
        let missing = MemoryLockSpace(availability: .killed)
        // Refused.
        #expect(await missing.raise([1]) == false)
    }

    /// Only a locked session on the display, with the lock screen in front and its keyboard, takes a password.
    @Test func readsTheSession() {
        // The lock screen's process is 10; anything else is another app.
        func path(_ process: pid_t) -> String? {
            // By number.
            process == 10 ? LoginSessionBridge.loginWindowPath : "/Applications/Other"
        }
        // One session.
        func state(_ locked: Int?, _ console: Int?, _ holder: Int?, front: pid_t? = 10) -> LoginSessionState {
            // Only the entries that are given.
            var entries: [String: Any] = [:]
            // Locked.
            entries["CGSSessionScreenIsLocked"] = locked.map { NSNumber(value: $0) }
            // Here.
            entries["kCGSSessionOnConsoleKey"] = console.map { NSNumber(value: $0) }
            // Who has the keyboard.
            entries["kCGSSessionSecureInputPID"] = holder.map { NSNumber(value: $0) }
            // Read.
            return LoginSessionBridge.parse(entries, front: front, pathOfProcess: path)
        }
        // The real lock screen.
        #expect(state(1, 1, 10).takesPassword && state(1, 1, 10).keyboard == .lockScreen)
        // Unlocked, with the login window asking for something else.
        #expect(!state(nil, 1, 10).takesPassword)
        // Locked, but another app holds the keyboard.
        #expect(!state(1, 1, 11).takesPassword && state(1, 1, 11).keyboard == .otherApp)
        // Locked, and nobody holds it. The window server says so in two ways.
        for holder in [nil, 0] {
            #expect(!state(1, 1, holder).takesPassword && state(1, 1, holder).keyboard == .nobody)
        }
        // Another user is at the display.
        #expect(!state(1, 0, 10).takesPassword)
        // Some other app is in front, or nobody knows which.
        for front in [11, nil] as [pid_t?] { #expect(!state(1, 1, 10, front: front).takesPassword) }
        // Nothing known.
        #expect(!state(nil, nil, nil).takesPassword && !state(nil, nil, nil).isOnConsole)
        // Described by hand, the lock screen is in front while the Mac is locked, and only then.
        #expect(LoginSessionState(isLocked: true).isLockScreenInFront)
        // Not on an unlocked one.
        #expect(!LoginSessionState(isLocked: false).isLockScreenInFront)
    }

    /// macOS still says itself which app is in front. AppKit's answer can be an old one between two keys, so
    /// this has to fail when a macOS version takes the functions away.
    @Test func asksTheSystemWhatIsInFront() {
        // Which one it is.
        #expect(FrontProcess.front != nil)
        // And its number.
        #expect(FrontProcess.number != nil)
        // Either nothing is in front, or a real process.
        #expect(FrontProcess.current().map { $0 > 0 } ?? true)
    }

    /// The places for the click are on the main display, away from what macOS shows on the lock screen, and
    /// on the other side for languages that are read from the right.
    @Test func choosesPlacesForTheClick() {
        // Displays of different shapes.
        for size in [
            CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920),
        ] {
            // From the top left corner.
            let display = CGRect(origin: .zero, size: size)
            // Left.
            let places = LockScreenPointer.places(on: display, isMirrored: false)
            // Some, and all on the display.
            #expect(!places.isEmpty && places.allSatisfy { display.contains($0) })
            // Left of the clock and the password field, but not at the edge, where hot corners are.
            #expect(places.allSatisfy { $0.x > size.width * 0.05 && $0.x < size.width * 0.25 })
            // Below the menus at the top and above the lower edge.
            #expect(places.allSatisfy { $0.y > size.height * 0.3 && $0.y < size.height * 0.9 })
            // The same, seen in a mirror.
            let mirrored = LockScreenPointer.places(on: display, isMirrored: true)
            // Within a point, because of the rounding.
            #expect(zip(places, mirrored).allSatisfy { abs($0.x + $1.x - size.width) <= 1 && $0.y == $1.y })
        }
    }

    /// A click that isn't wanted any more is never sent, wherever this test runs.
    @MainActor
    @Test func sendsNoUnwantedClick() async {
        // The real one, with a "no" at the last moment.
        #expect(await LockScreenPointer().click { false } != .clicked)
        // The double asks too.
        let pointer = MemoryLockScreenPointer()
        // No.
        #expect(await pointer.click { false } == .notWanted)
        // It can't.
        pointer.answer = .noFreePlace
        // Said.
        #expect(await pointer.click { true } == .noFreePlace)
        // None was sent.
        #expect(pointer.clicks == 0)
    }

    /// The kernel knows this process's program, and has no answer for a process that isn't there.
    @Test func readsProcessPaths() {
        // This one.
        #expect(LoginSessionBridge.path(of: getpid())?.hasPrefix("/") == true)
        // Nobody.
        #expect(LoginSessionBridge.path(of: -1) == nil)
    }

    /// Alike prints score high, different ones low, and prints that don't fit together not at all.
    @Test func comparesPrints() throws {
        // A print.
        let first = FacePrint(revision: 1, values: [1, 0, 0, 1])
        // The same direction, twice as long.
        let same = FacePrint(revision: 1, values: [2, 0, 0, 2])
        // Alike.
        #expect(abs(try #require(first.similarity(to: same)) - 1) < 0.0001)
        // Nothing in common.
        #expect(first.similarity(to: FacePrint(revision: 1, values: [0, 1, 1, 0])) == 0)
        // Another model.
        #expect(first.similarity(to: FacePrint(revision: 2, values: [1, 0, 0, 1])) == nil)
        // Another length.
        #expect(first.similarity(to: FacePrint(revision: 1, values: [1, 0])) == nil)
        // No numbers.
        #expect(FacePrint(revision: 1, values: []).similarity(to: FacePrint(revision: 1, values: [])) == nil)
        // All zero.
        #expect(first.similarity(to: FacePrint(revision: 1, values: [0, 0, 0, 0])) == nil)
        // Broken.
        #expect(first.similarity(to: FacePrint(revision: 1, values: [.nan, 0, 0, 1])) == nil)
    }

    /// Only bytes that look like a print are read as one.
    @Test func readsPrintBytes() {
        // Bytes of some numbers.
        func bytes(_ values: [Float]) -> Data { values.withUnsafeBytes { Data($0) } }
        // As many as today's prints have.
        let values = (0..<128).map { Float($0) / 128 }
        // Read back.
        #expect(FacePrintBridge.numbers(in: bytes(values)) == values)
        // Too few.
        #expect(FacePrintBridge.numbers(in: bytes([1, 2])) == nil)
        // Cut off.
        #expect(FacePrintBridge.numbers(in: bytes(values).dropLast(1)) == nil)
        // Empty numbers.
        #expect(FacePrintBridge.numbers(in: bytes(Array(repeating: 0, count: 128))) == nil)
        // Broken numbers.
        #expect(FacePrintBridge.numbers(in: bytes(Array(repeating: .infinity, count: 128))) == nil)
    }

    /// Two rectangles are one face only when they mostly cover the same place.
    @Test func matchesRectangles() {
        // A face.
        let face = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        // Slightly moved.
        #expect(FacePrintBridge.sameFace(face, face.offsetBy(dx: 0.01, dy: 0.01)))
        // The person beside.
        #expect(!FacePrintBridge.sameFace(face, face.offsetBy(dx: 0.2, dy: 0)))
        // No size.
        #expect(!FacePrintBridge.sameFace(face, .zero))
    }

    /// The kill switch turns prints off, and a rectangle without a face never ends the app.
    @Test func facePrintChecksItself() throws {
        // Its own suite.
        let name = "faceprint-\(UUID().uuidString)"
        // The defaults.
        let defaults = try #require(UserDefaults(suiteName: name))
        // Removed afterwards.
        defer { defaults.removePersistentDomain(forName: name) }
        // Switched off.
        FacePrintBridge.killSwitch.setEngaged(true, in: defaults)
        // It says so.
        #expect(FacePrintBridge.availability(in: defaults) == .killed)
        // A gray picture, made here.
        let context = try #require(
            CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        // As an image.
        let image = try #require(context.makeImage())
        // A "face" in it: whatever comes back, asking is safe.
        _ = FacePrintBridge.print(
            of: VNFaceObservation(boundingBox: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)),
            with: VNImageRequestHandler(cgImage: image))
    }
}
