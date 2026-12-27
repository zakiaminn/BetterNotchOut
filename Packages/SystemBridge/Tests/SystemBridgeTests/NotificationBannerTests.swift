// CoreGraphics provides CGRect.
import CoreGraphics
// Foundation provides UserDefaults.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides a lock for what a rule notes.
import os

// The module under test.
@testable import SystemBridge

/// Making sense of Notification Center's elements (NOTI-01, NOTI-02, NOTI-03).
@Suite("Notification banners")
struct NotificationBannerTests {
    /// The main display with banners' window over it.
    private let window = CGRect(x: 0, y: 0, width: 1512, height: 982)

    /// A banner where macOS puts it.
    /// - Parameters:
    ///   - id: Its name.
    ///   - origin: The window's origin.
    private func banner(_ id: String = "1", window origin: CGPoint = .zero) -> ScreenBanner {
        // 344 × 73 points, 16 from the right and 49 from the top.
        ScreenBanner(
            id: id, appName: "Mail", title: "Hello",
            frame: CGRect(x: origin.x + 1152, y: origin.y + 49, width: 344, height: 73))
    }

    /// The app's name comes from what VoiceOver says.
    @Test func readsABanner() {
        // As macOS 26 describes one.
        let banner = BannerReading.banner(
            id: "A", kind: "AXNotificationCenterBanner", description: "Mail, Anna, Lunch, See you, at 12?",
            texts: ["title": "Anna", "subtitle": "Lunch", "body": "See you, at 12?"], others: [], actions: [],
            frame: .zero)
        // Each part.
        #expect(banner.appName == "Mail" && banner.title == "Anna" && banner.subtitle == "Lunch")
        // With its comma.
        #expect(banner.body == "See you, at 12?")
        // It leaves by itself.
        #expect(!banner.staysUntilAnswered)
    }

    /// Without named texts the order decides, and alerts stay.
    @Test func readsAnAlertWithoutNames() {
        // Texts in order only.
        let banner = BannerReading.banner(
            id: "A", kind: "AXNotificationCenterAlert", description: "AirDrop, Anna, wants to share a photo",
            texts: [:],
            others: ["Anna", "wants to share a photo"], actions: [BannerAction(id: "x", title: "Accept")], frame: .zero)
        // Title first, the rest is text.
        #expect(banner.title == "Anna" && banner.body == "wants to share a photo" && banner.appName == "AirDrop")
        // It waits for an answer.
        #expect(banner.staysUntilAnswered && banner.actions.map(\.title) == ["Accept"])
        // Nothing known at all still has the app.
        let bare = BannerReading.banner(
            id: "A", kind: "AXNotificationCenterBanner", description: "Mail, new message", texts: [:], others: [],
            actions: [], frame: .zero)
        // Up to the comma.
        #expect(bare.appName == "Mail" && bare.title.isEmpty)
    }

    /// Only the app's own actions are offered; clicking, showing and closing have their own way.
    @Test func sortsActions() {
        // As macOS writes them.
        #expect(BannerReading.action(named: "Name:Reply\nTarget:0x0\nSelector:(null)")?.title == "Reply")
        // The rest every banner has.
        #expect(BannerReading.action(named: "AXPress") == nil)
        // Opening it.
        #expect(BannerReading.action(named: "Name:Show Details\nTarget:0x0\nSelector:(null)") == nil)
        // Closing it.
        #expect(BannerReading.action(named: "Name:Close\nTarget:0x0\nSelector:(null)") == nil)
        // Known as closing, in other languages too.
        #expect(BannerReading.isClose("Name:Close\nTarget:0x0") && BannerReading.isClose("Name:Schließen\nTarget:0x0"))
        // Not that.
        #expect(!BannerReading.isClose("Name:Reply\nTarget:0x0"))
        // Buttons are named by number.
        #expect(BannerReading.buttonNumber(BannerReading.buttonID(3)) == 3)
        // A named action is no button.
        #expect(BannerReading.buttonNumber("Name:Reply") == nil)
    }

    /// Hiding wins over moving, and nothing applies while Notification Center itself is open.
    @Test func placesTheWindow() {
        // One feature moves, another hides.
        let rules = [BannerRule(.move(to: .topLeft, bottomInset: 0)), BannerRule(.hide)]
        // Hidden.
        let hidden = BannerReading.position(home: .zero, rules: rules, banners: [banner()], window: window)
        // Below every display.
        #expect(hidden == CGPoint(x: 0, y: BannerReading.hiddenOffset))
        // No banners means the user opened Notification Center.
        #expect(BannerReading.position(home: .zero, rules: rules, banners: [], window: window) == .zero)
        // Hiding only calls.
        let calls = BannerRule(.hide) { $0.appName == "FaceTime" }
        // Mail stays.
        #expect(BannerReading.position(home: .zero, rules: [calls], banners: [banner()], window: window) == .zero)
    }

    /// A rule can judge the whole window, and hears when the last banner leaves. When a feature sets its rule again, a
    /// hidden banner comes back, to where another feature wants it.
    @Test func asksAboutTheWholeWindow() async {
        // How many banners it was asked about.
        let asked = OSAllocatedUnfairLock<[Int]>(initialState: [])
        // Whether something shows them instead.
        let isShown = OSAllocatedUnfairLock(initialState: true)
        // Hides them as long as that's so.
        let rule = BannerRule(
            .hide,
            fits: { banners in
                // Noted.
                asked.withLock { $0.append(banners.count) }
                // For now.
                return isShown.withLock { $0 }
            })
        // Banners by hand.
        let banners = MemoryNotificationBanners()
        // One feature moves them.
        await banners.setRule(BannerRule(.move(to: .topLeft, bottomInset: 0)), for: "position")
        // Another one hides them.
        await banners.setRule(rule, for: "island")
        // Two at once.
        await banners.show([banner(), banner("2")])
        // Off screen.
        #expect(await banners.isHidden)
        // Nothing shows them any more.
        isShown.withLock { $0 = false }
        // So it's set again.
        await banners.setRule(rule, for: "island")
        // Back, in their corner.
        #expect(await banners.origin == CGPoint(x: -1136, y: 0))
        // They leave.
        await banners.show([])
        // Asked each time, also about none.
        #expect(asked.withLock { $0 } == [0, 2, 2, 0])
    }

    /// Every corner and edge has the same gap, wherever the window is now.
    @Test func movesToEveryPlace() {
        // Where the banner ends up, for a window at any place.
        func landing(_ place: BannerPlace, from origin: CGPoint, inset: CGFloat = 0) -> CGRect {
            // The window as it is now.
            let current = window.offsetBy(dx: origin.x, dy: origin.y)
            // Where it goes.
            let position = BannerReading.position(
                home: .zero, rules: [BannerRule(.move(to: place, bottomInset: inset))],
                banners: [banner(window: origin)], window: current)
            // The banner in it.
            return banner(window: position).frame
        }
        // From home, and from anywhere else.
        for origin in [CGPoint.zero, CGPoint(x: -580, y: 200), CGPoint(x: 0, y: 8_000)] {
            // The left edge with the usual gap.
            #expect(landing(.topLeft, from: origin).origin == CGPoint(x: 16, y: 49))
            // In the middle of the screen.
            #expect(landing(.topCenter, from: origin).midX == window.midX)
            // Where macOS puts it.
            #expect(landing(.topRight, from: origin).origin == CGPoint(x: 1152, y: 49))
            // Halfway down.
            #expect(landing(.left, from: origin).midY == window.midY)
            // Above a Dock.
            #expect(landing(.bottomRight, from: origin, inset: 70).maxY == CGFloat(896))
            // Both.
            #expect(landing(.bottomCenter, from: origin).midX == window.midX)
            // At the bottom.
            #expect(landing(.bottomLeft, from: origin).origin == CGPoint(x: 16, y: 982 - 16 - 73))
        }
    }

    /// The window belongs to the nearest display of its size.
    @Test func findsTheDisplay() {
        // Two displays.
        let displays = [window, CGRect(x: 1512, y: -100, width: 1920, height: 1080)]
        // Moved down on the main one.
        #expect(BannerReading.home(of: window.offsetBy(dx: 0, dy: 8_000), displays: displays) == .zero)
        // On the other.
        #expect(
            BannerReading.home(of: CGRect(x: 1512, y: -100, width: 1920, height: 1080), displays: displays)
                == CGPoint(x: 1512, y: -100))
        // Unknown size: where it is.
        let small = CGRect(x: 5, y: 6, width: 7, height: 8)
        // Its own origin.
        #expect(BannerReading.home(of: small, displays: displays) == small.origin)
    }

    /// Sliding in is no news.
    @Test func ignoresMovement() {
        // The same banner somewhere else.
        #expect(BannerReading.sameContent([banner()], [banner(window: CGPoint(x: 300, y: 0))]))
        // Another one.
        #expect(!BannerReading.sameContent([banner("1")], [banner("2")]))
        // One more.
        #expect(!BannerReading.sameContent([banner("1")], [banner("1"), banner("2")]))
    }

    /// The kill switch turns the bridge off.
    @Test func killSwitch() async throws {
        // A private suite.
        let name = "test.\(UUID().uuidString)"
        // Opened.
        let defaults = try #require(UserDefaults(suiteName: name))
        // Removed afterwards.
        defer { defaults.removePersistentDomain(forName: name) }
        // Off.
        NotificationBannerBridge.killSwitch.setEngaged(true, in: defaults)
        // Says so.
        #expect(await NotificationBannerBridge(defaultsSuiteName: name).availability() == .killed)
        // Nothing to act on.
        #expect(await !NotificationBannerBridge(defaultsSuiteName: name).close("1"))
    }

    /// Call buttons are known by name.
    @Test func callWords() {
        // Taking.
        #expect(CallWords.takesCall("Accept") && CallWords.takesCall("Answer") && CallWords.takesCall("Annehmen"))
        // With more after it.
        #expect(CallWords.takesCall("Accept Video") && CallWords.declinesCall("Decline with Message"))
        // Turning down.
        #expect(CallWords.declinesCall("Decline") && !CallWords.takesCall("Decline"))
        // Ending, with a shortcut in the name.
        #expect(CallWords.endsCall("Leave call (⌘D)") && CallWords.endsCall("End"))
        // Not everything that starts like it.
        #expect(!CallWords.endsCall("Leave a comment") && !CallWords.endsCall("End of page"))
    }

    /// Reading who uses the camera and microphone works without permission and never lists this process.
    @MainActor @Test func cameraAndMicrophoneRead() {
        // Whoever records.
        let users = CoreAudioMicrophoneUse().users()
        // Not us.
        #expect(!users.contains { $0.processID == getpid() })
        // Names, or none.
        #expect(CoreMediaCameraUse().camerasInUse().count >= 0)
        // Watching starts and stops.
        let microphone = CoreAudioMicrophoneUse().observe {}
        // Both.
        let camera = CoreMediaCameraUse().observe {}
        // Stopped.
        microphone.cancel()
        // Stopped.
        camera.cancel()
    }

    /// A process that works for nobody else is its own owner; a switched-off bridge says so for all.
    @Test func processOwners() throws {
        // A private suite.
        let name = "test.\(UUID().uuidString)"
        // Opened.
        let defaults = try #require(UserDefaults(suiteName: name))
        // Removed afterwards.
        defer { defaults.removePersistentDomain(forName: name) }
        // Someone.
        #expect(ProcessOwnerBridge.owner(of: getpid(), defaults: defaults) > 0)
        // Off.
        ProcessOwnerBridge.killSwitch.setEngaged(true, in: defaults)
        // Itself.
        #expect(ProcessOwnerBridge.owner(of: getpid(), defaults: defaults) == getpid())
    }
}
