// AppKit provides NSWindow, and the names of the entries in the window list.
import AppKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// A window that never shows and notes what's done with it.
@MainActor
private final class StandInWindow: FrontWindow {
    /// Where it is.
    var frame = CGRect(x: 100, y: 100, width: 400, height: 300)
    /// Whether it's in the Dock.
    var isMiniaturized = false
    /// Whether it's open.
    var isVisible = false
    /// Whether it's on the desktop that shows.
    var isOnActiveSpace = true
    /// Whether it's the one typed into.
    var isKeyWindow = false
    /// Its number.
    var windowNumber = 7
    /// Whether it may show over an app that fills the screen, noted when it opened.
    var opensOverFullScreen = false
    /// What was done, in order.
    var done: [String] = []

    /// Over an app that fills the screen.
    func allowOverFullScreen() {
        // Only counts before it's open.
        opensOverFullScreen = !done.contains("key")
    }

    /// Moved.
    func move(to frame: CGRect) {
        // Its new place.
        self.frame = frame
        // Noted.
        done.append("moved")
    }

    /// Out of the Dock.
    func deminiaturize(_ sender: Any?) {
        // Open again.
        (isMiniaturized, isVisible) = (false, true)
        // Noted.
        done.append("out of the Dock")
    }

    /// Off the screen.
    func orderOut(_ sender: Any?) {
        // Not on any desktop.
        isVisible = false
        // Noted.
        done.append("off its desktop")
    }

    /// The one typed into.
    func makeKeyAndOrderFront(_ sender: Any?) {
        // On the desktop that shows, like every window that's opened.
        if !isVisible { isOnActiveSpace = true }
        // Open and chosen.
        (isVisible, isKeyWindow) = (true, true)
        // Noted.
        done.append("key")
    }

    /// In front of every app.
    func orderFrontRegardless() {
        // Noted.
        done.append("front")
    }
}

/// A Mac that says yes or no as a test wants.
@MainActor
private final class StandInMac {
    /// Whether the app is active.
    var isActive = false
    /// The request that macOS grants; nil for none.
    var grants: Int? = 0
    /// How often it was asked.
    var asked: [Int] = []
    /// The app in front.
    var appInFront: pid_t = 501
    /// Who got the keyboard back.
    var given: [pid_t] = []
    /// Where the pointer is.
    var pointer = CGPoint(x: 700, y: 900)
    /// The displays: the built-in one, and a larger one on its left.
    var displays = [
        FrontDisplay(
            frame: CGRect(x: 0, y: 0, width: 1500, height: 1000), visible: CGRect(x: 0, y: 50, width: 1500, height: 900)
        ),
        FrontDisplay(
            frame: CGRect(x: -2000, y: 0, width: 2000, height: 1200),
            visible: CGRect(x: -2000, y: 0, width: 2000, height: 1200)),
    ]
    /// Whether something covers the window.
    var isCovered = false
    /// Whether another window of the app is open.
    var hasAnotherWindow = false
    /// Runs between two looks.
    var betweenLooks: (Int) -> Void = { _ in }
    /// How often it was looked.
    var looks = 0
    /// The log.
    var lines: [String] = []

    /// The Mac as the helper sees it.
    var tools: FrontTools {
        // Everything answers from here.
        FrontTools(
            isActive: { self.isActive },
            activate: { again in
                // Counted.
                self.asked.append(again)
                // Granted or not.
                if again == self.grants { self.isActive = true }
            },
            otherAppInFront: { self.isActive ? nil : self.appInFront },
            giveKeyboard: { app in
                // Noted.
                self.given.append(app)
                // Taken over.
                self.isActive = false
            },
            pointer: { self.pointer }, displays: { self.displays }, isUncovered: { _ in !self.isCovered },
            hasAnotherWindow: { _ in self.hasAnotherWindow },
            pause: {
                // One more.
                self.looks += 1
                // Whatever happens meanwhile.
                self.betweenLooks(self.looks)
                // Others get their turn.
                await Task.yield()
            },
            log: { self.lines.append($0) })
    }

    /// Lets the looks run until the log has a line.
    /// - Parameter count: How many lines.
    func waitForLine(_ count: Int = 1) async {
        // Counted, not timed: a busy Mac takes longer.
        for _ in 0..<10_000 where lines.count < count { await Task.yield() }
    }
}

/// Windows that open because of a click come to the front, whatever macOS says (issue 66).
@MainActor
@Suite("Windows in front")
struct WindowFrontTests {
    /// The Mac.
    private let mac = StandInMac()
    /// The window.
    private let window = StandInWindow()
    /// Which app comes to the front, said by the test alone.
    private let workspace = NotificationCenter()

    /// The helper under test.
    private func makeFront() -> WindowFront {
        // With stand-ins for everything.
        WindowFront(tools: mac.tools, workspace: workspace)
    }

    /// macOS says yes at once: one request, one line in the log.
    @Test func grantedAtOnce() async {
        // The helper.
        let front = makeFront()
        // A click on the gear.
        front.show(window, as: "Settings")
        // Typed into, and in front of the others.
        #expect(window.done == ["key", "front"])
        // Until it's noted.
        await mac.waitForLine()
        // Asked once.
        #expect(mac.asked == [0])
        // As it was.
        #expect(
            mac.lines == ["Settings asked for: app active yes (asked 1x, 0 ms), window in front yes, keyboard yes"])
    }

    /// macOS says no at first, as on the owner's Mac: the window is in front anyway, and the app asks again.
    @Test func refusedAtFirst() async {
        // Yes the second time.
        mac.grants = 1
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // In front without waiting for macOS.
        #expect(window.done == ["key", "front"] && !mac.isActive)
        // Until it's noted.
        await mac.waitForLine()
        // Asked twice, and then no more.
        #expect(mac.asked == [0, 1])
        // As it was.
        #expect(
            mac.lines == ["Settings asked for: app active yes (asked 2x, 150 ms), window in front yes, keyboard yes"])
    }

    /// macOS never says yes: it isn't asked forever, and the log says so.
    @Test func neverGranted() async {
        // Never.
        mac.grants = nil
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // The first time and three more.
        #expect(mac.asked == [0, 1, 2, 3])
        // Not longer than a second.
        #expect(mac.looks == WindowFront.looks)
        // In front all the same.
        #expect(
            mac.lines == ["Settings asked for: app active no (asked 4x, 1000 ms), window in front yes, keyboard no"])
    }

    /// Whoever goes to another app meanwhile stays there.
    @Test func userWentElsewhere() async {
        // Never.
        mac.grants = nil
        // Another app after the first look.
        mac.betweenLooks = { [mac] look in if look == 1 { mac.appInFront = 777 } }
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // Only the click itself asked.
        #expect(mac.asked == [0])
    }

    /// The island's search field had the keyboard: the window gets it once the app is active.
    @Test func anotherOfOurWindowsHasTheKeyboard() async {
        // Taken by the island after the click.
        mac.betweenLooks = { [window] look in if look == 1 { window.isKeyWindow = false } }
        // Active a little later.
        mac.grants = 1
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // Chosen a second time.
        #expect(window.done == ["key", "front", "key"])
        // Typing goes there.
        #expect(window.isKeyWindow && mac.isActive)
    }

    /// In the Dock.
    @Test func minimized() async {
        // Put away.
        (window.isMiniaturized, window.isVisible) = (true, false)
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Out of it, and in front.
        #expect(window.done == ["out of the Dock", "key", "front"])
        // Until it's noted, so nothing runs on.
        await mac.waitForLine()
    }

    /// Open on another desktop: it comes to this one, and the user stays.
    @Test func onAnotherDesktop() async {
        // Left there.
        (window.isVisible, window.isOnActiveSpace) = (true, false)
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Off the other one first.
        #expect(window.done == ["off its desktop", "key", "front"])
        // Here now.
        #expect(window.isOnActiveSpace)
        // Until it's noted, so nothing runs on.
        await mac.waitForLine()
    }

    /// An app fills the screen: the window may show over it, and that's said before it opens.
    @Test func overFullScreen() async {
        // The helper.
        let front = makeFront()
        // A click on the island over that app.
        front.show(window, as: "Settings")
        // In time.
        #expect(window.opensOverFullScreen)
        // Until it's noted, so nothing runs on.
        await mac.waitForLine()
    }

    /// The same on a real window that never shows: a guest, and nothing it can't be at the same time.
    @Test(arguments: [NSWindow.CollectionBehavior.fullScreenPrimary, .fullScreenNone, .moveToActiveSpace, []])
    func guestOnFullScreen(before: NSWindow.CollectionBehavior) {
        // Never ordered in.
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        // As its maker left it.
        window.collectionBehavior = before
        // Twice, as with two clicks.
        for _ in 0..<2 { window.allowOverFullScreen() }
        // A guest, with everything else as it was.
        #expect(
            window.collectionBehavior
                == before.subtracting([.fullScreenPrimary, .fullScreenNone]).union(.fullScreenAuxiliary))
    }

    /// Already behind other windows on this desktop: only brought to the front.
    @Test func behindOtherWindows() async {
        // Open.
        window.isVisible = true
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Nothing else.
        #expect(window.done == ["key", "front"])
        // Until it's noted, so nothing runs on.
        await mac.waitForLine()
    }

    /// Something lies over it in the end: the log tells.
    @Test func coveredInTheEnd() async {
        // By another app.
        mac.isCovered = true
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // Said.
        #expect(mac.lines.first?.contains("window in front no") == true)
    }

    /// Two clicks one after the other make one line for the last, not two that ask against each other.
    @Test func clickedTwice() async {
        // Never, so the first would go on.
        mac.grants = nil
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Another one at once.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // Time for a second line, if there were one.
        for _ in 0..<200 { await Task.yield() }
        // Only one.
        #expect(mac.lines.count == 1)
    }

    /// Closing gives the keyboard back to the app that was in front, once.
    @Test func closingGivesTheKeyboardBack() async {
        // The helper.
        let front = makeFront()
        // Opened from app 501.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // Closed.
        front.closed(window)
        // Back.
        #expect(mac.given == [501])
        // The panel's answer and its closing can both say so.
        front.closed(window)
        // Not again.
        #expect(mac.given == [501])
    }

    /// The user went to another app and came back before closing: that one gets the keyboard.
    @Test func closingGivesTheKeyboardToTheLastApp() async {
        // The helper.
        let front = makeFront()
        // Opened from app 501.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // Another app was in front in between.
        front.cameToFront(888)
        // Closed.
        front.closed(window)
        // That one.
        #expect(mac.given == [888])
    }

    /// Nothing is taken from an app that has the keyboard already, or from another window of ours.
    @Test func closingLeavesOthersAlone() async {
        // The helper.
        let front = makeFront()
        // Opened.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine()
        // The tour is open too.
        mac.hasAnotherWindow = true
        // Closed.
        front.closed(window)
        // The tour has it.
        #expect(mac.given.isEmpty)
        // Opened again, this time alone.
        mac.hasAnotherWindow = false
        // A click.
        front.show(window, as: "Settings")
        // Until it's noted.
        await mac.waitForLine(2)
        // The user works in another app, and closes the window behind it.
        mac.isActive = false
        // Closed.
        front.closed(window)
        // It has it already.
        #expect(mac.given.isEmpty)
    }

    /// Closed right after the click: nobody asks for the keyboard any more, and nothing is noted.
    @Test func closedBeforeItWasThere() async {
        // Never.
        mac.grants = nil
        // The helper.
        let front = makeFront()
        // A click.
        front.show(window, as: "Settings")
        // Closed.
        front.closed(window)
        // Time for what mustn't happen.
        for _ in 0..<200 { await Task.yield() }
        // Only the click asked.
        #expect(mac.asked == [0] && mac.lines.isEmpty)
    }

    /// A window goes to the display with the pointer and keeps its place there; otherwise it stays.
    @Test func displays() {
        // The two displays.
        let (small, large) = (mac.displays[0], mac.displays[1])
        // A window in the upper right corner of the small one's free part.
        let corner = CGRect(x: 1100, y: 650, width: 400, height: 300)
        // The pointer is on the same one.
        #expect(WindowFront.frame(corner, pointer: CGPoint(x: 5, y: 5), displays: mac.displays) == nil)
        // On the other: the same corner there.
        #expect(
            WindowFront.frame(corner, pointer: CGPoint(x: -500, y: 1199), displays: mac.displays)
                == CGRect(x: -400, y: 900, width: 400, height: 300))
        // Larger than the small display: made to fit.
        #expect(
            WindowFront.frame(large.frame, pointer: CGPoint(x: 700, y: 999), displays: mac.displays) == small.visible)
        // Its display is gone: in the middle.
        #expect(
            WindowFront.frame(
                CGRect(x: 5000, y: 5000, width: 500, height: 300), pointer: CGPoint(x: 700, y: 999),
                displays: mac.displays) == CGRect(x: 500, y: 350, width: 500, height: 300))
        // The pointer rests at the very top edge, where the island is.
        #expect(WindowFront.frame(corner, pointer: CGPoint(x: 700, y: 1000), displays: [small]) == nil)
        // The pointer is nowhere.
        #expect(WindowFront.frame(corner, pointer: CGPoint(x: 9000, y: 9000), displays: mac.displays) == nil)
    }

    /// The window moves before it shows, so it never jumps.
    @Test func movesBeforeItShows() async {
        // On the other display.
        mac.pointer = CGPoint(x: -500, y: 600)
        // The helper.
        let front = makeFront()
        // A click there.
        front.show(window, as: "Settings")
        // In this order.
        #expect(window.done == ["moved", "key", "front"])
        // On that display.
        #expect(mac.displays[1].visible.contains(window.frame))
        // Until it's noted, so nothing runs on.
        await mac.waitForLine()
    }

    /// Only other apps' ordinary windows over the same place count as covering a window.
    @Test func whatCovers() {
        /// One entry as the window server lists it.
        func entry(layer: Int = 0, owner: pid_t = 501, alpha: Double = 1, x: CGFloat = 0) -> [String: Any] {
            // The keys that matter.
            [
                kCGWindowLayer as String: layer, kCGWindowOwnerPID as String: owner, kCGWindowAlpha as String: alpha,
                kCGWindowBounds as String: CGRect(x: x, y: 0, width: 500, height: 500).dictionaryRepresentation,
            ]
        }
        /// Whether one covers a window at 100, 100.
        func covers(_ entry: [String: Any]) -> Bool {
            // This app is 9.
            FrontTools.covers(CGRect(x: 100, y: 100, width: 200, height: 200), windows: [entry], ownProcess: 9)
        }
        // Another app's window.
        #expect(covers(entry()))
        // The menu bar, the Dock and the island.
        #expect(!covers(entry(layer: 25)))
        // One of ours.
        #expect(!covers(entry(owner: 9)))
        // One that can't be seen.
        #expect(!covers(entry(alpha: 0)))
        // One beside it.
        #expect(!covers(entry(x: 900)))
        // Nothing.
        #expect(!FrontTools.covers(CGRect(x: 0, y: 0, width: 1, height: 1), windows: [], ownProcess: 9))
    }

    /// Every window that a click opens goes through the helper. A plain `NSApp.activate()` is only a request: the
    /// window stays behind when macOS turns it down.
    @Test func nothingElseAsksForTheFront() {
        // Every file that does it on its own.
        let files = AppTracesTests.sources.filter { $0.value.contains("NSApp.activate") }.keys
        // The helper, and the updater, which is a program of its own with Sparkle's windows.
        #expect(Set(files) == ["App/FrontTools.swift", "Updater/UpdaterDelegate.swift"])
    }
}
