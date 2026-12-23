// Foundation provides text tools.
import Foundation
// NotchKit provides the list of call apps.
import NotchKit
// SystemBridge provides the banners and the names of call buttons.
import SystemBridge

/// A call that rings, read from its banner.
struct IncomingCall: Equatable, Identifiable {
    /// The banner's ID.
    let id: String
    /// Who calls: a name or a number.
    let caller: String
    /// What kind of call it is, in the app's words: "FaceTime Video", "Incoming call".
    let kind: String
    /// The app's name.
    let appName: String
    /// The app, if known.
    let bundleID: String?
    /// The button that takes it.
    let accept: BannerAction
    /// The button that turns it down.
    let decline: BannerAction
}

/// Tells calls from other banners. Every macOS alert with an answer looks alike (AirDrop asks with
/// Accept and Decline too), so only apps that can call count.
struct CallBanners: Sendable {
    /// Names of call apps, in case the language or version uses another one than the app's file.
    private static let commonNames: Set<String> = [
        // Apple's.
        "facetime", "facetime video", "facetime audio", "phone", "iphone",
        // Others.
        "whatsapp", "zoom", "zoom.us", "zoom workplace", "microsoft teams", "webex", "slack", "discord", "skype",
        // And more.
        "telegram", "signal", "viber", "messenger", "line", "wechat",
    ]

    /// Lowercase names of the call apps on this Mac.
    private let names: Set<String>

    /// Learns what the call apps are called here.
    /// - Parameter apps: Finds names.
    @MainActor init(apps: any AppDirectory) {
        // In the user's language, and the usual ones.
        names = Self.commonNames.union(CallApps.all.compactMap { apps.name(of: $0)?.lowercased() })
    }

    /// Whether a banner is a ringing call.
    /// - Parameter banner: The banner.
    func isCall(_ banner: ScreenBanner) -> Bool {
        // It can be read as one.
        call(in: banner) != nil
    }

    /// The call a banner tells about, or nil when it's something else.
    /// - Parameters:
    ///   - banner: The banner.
    ///   - bundleID: The app, if known.
    func call(in banner: ScreenBanner, bundleID: String? = nil) -> IncomingCall? {
        // From an app that can call, with both answers.
        guard names.contains(banner.appName.lowercased()),
            let accept = banner.actions.first(where: { CallWords.takesCall($0.title) }),
            let decline = banner.actions.first(where: { CallWords.declinesCall($0.title) }), accept != decline
        else { return nil }
        // Who: the first thing it says.
        let caller = [banner.title, banner.subtitle, banner.body].first { !$0.isEmpty } ?? banner.appName
        // What kind: the next thing, or the app.
        let kind = [banner.subtitle, banner.body].first { !$0.isEmpty && $0 != caller } ?? banner.appName
        // Together.
        return IncomingCall(
            id: banner.id, caller: caller, kind: kind, appName: banner.appName, bundleID: bundleID, accept: accept,
            decline: decline)
    }
}
