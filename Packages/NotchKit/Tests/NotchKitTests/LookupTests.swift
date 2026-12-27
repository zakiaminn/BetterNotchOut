// SystemBridge provides the banners.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Finding apps and people, and doing things in order.
@MainActor
@Suite("Lookups")
struct LookupTests {
    /// Numbers, addresses and names are told apart, however they're written.
    @Test func tellsTextsApart() {
        // Numbers, with the odd characters macOS puts in them.
        for number in ["+1 (555) 010-0199", "0301234567", "+49\u{A0}30\u{2011}123456"] {
            // Each one.
            #expect(PersonText.kind(of: number) == .phone)
        }
        // An address.
        #expect(PersonText.kind(of: "anna@example.com") == .email)
        // Names, also ones with digits or an @.
        for name in ["Anna Example", "Agent 47", "Meet @ noon", "12"] { #expect(PersonText.kind(of: name) == .name) }
    }

    /// Finder is on every Mac and runs, so its name and icon are always found.
    @Test func findsFinder() async {
        // The real one.
        let apps = SystemAppDirectory()
        // By its bundle ID.
        #expect(apps.name(of: "com.apple.finder") != nil && apps.icon(of: "com.apple.finder") != nil)
        // An installed app by name, without regard to capitals.
        await apps.prepare()
        // Calculator comes with macOS; its name depends on the language.
        if let name = apps.name(of: "com.apple.calculator") {
            // Found again.
            #expect(apps.bundleID(named: name.uppercased()) == "com.apple.calculator")
        }
        // Nobody.
        #expect(apps.bundleID(named: "") == nil && apps.name(of: "com.example.nobody") == nil)
    }

    /// Steps run in the order they were added, however long each takes.
    @Test func worksInOrder() async {
        // The queue.
        let queue = WorkQueue()
        // What happened.
        var steps: [Int] = []
        // A slow one.
        queue.add {
            // A moment.
            try? await Task.sleep(for: .milliseconds(20))
            // Done.
            steps.append(1)
        }
        // A quick one.
        queue.add { steps.append(2) }
        // Both.
        await queue.finish()
        // In order.
        #expect(steps == [1, 2])
    }

    /// Claimed banners are known until they're given back.
    @Test func claimsBanners() {
        // Nobody's yet.
        let claims = BannerClaims()
        // A call.
        let banner = ScreenBanner(id: "1", appName: "FaceTime", title: "Anna")
        // Free.
        #expect(!claims.isClaimed(banner))
        // Claimed.
        claims.claim(for: "calls", as: .activity) { $0.appName == "FaceTime" }
        // Known.
        #expect(claims.isClaimed(banner) && !claims.isClaimed(ScreenBanner(id: "2", appName: "Mail", title: "")))
        // Given back.
        claims.release("calls")
        // Free.
        #expect(!claims.isClaimed(banner))
    }

    /// Lists show a name for the usual meeting apps, installed or not, and the bundle ID for unknown ones.
    @Test func namesAppsThatAreMissing() {
        // Each usual one.
        for id in CallApps.names.keys {
            // Never the bundle ID, and a kind of app that can call.
            #expect(AppListRow.name(for: id) != id && CallApps.all.contains(id))
        }
        // Unknown.
        #expect(AppListRow.name(for: "com.example.nothing") == "com.example.nothing")
    }
}
