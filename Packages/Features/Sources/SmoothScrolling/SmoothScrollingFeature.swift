import AppKit
import NotchKit
import SystemBridge

/// Smooth scrolling's settings.
enum SmoothScrollingSettings {
    /// Distance per notch: 0.75, 1, 1.5 or 2 times normal.
    static let speed = SettingKey<Double>("smoothScrolling.speed", default: 1)
    /// "short", "medium" or "long" glides.
    static let smoothness = SettingKey<String>("smoothScrolling.smoothness", default: "medium")
    /// Leave games alone.
    static let skipGames = SettingKey<Bool>("smoothScrolling.skipGames", default: true)
    /// Apps (by bundle identifier) left alone.
    static let excludedApps = SettingKey<[String]>("smoothScrolling.excludedApps", default: [])

    /// Points per line at normal speed.
    static let basePoints = 40.0

    /// The per-frame share for a smoothness name.
    /// - Parameter name: The setting value.
    static func share(for name: String) -> Double {
        // By name.
        switch name {
        // Quick.
        case "short": 0.32
        // Long.
        case "long": 0.12
        // Medium.
        default: 0.2
        }
    }
}

/// One running app, as exclusions need it.
struct ScrollApp: Sendable, Equatable {
    /// Its process.
    let pid: pid_t
    /// Its bundle identifier.
    let bundleID: String?
    /// Whether it says it's a game.
    let isGame: Bool
}

/// What smooth scrolling needs from the outside world.
struct SmoothScrollingEnvironment {
    /// The event tap.
    var tapCenter: EventTapCenter
    /// Posts one smooth step.
    var post: @Sendable (_ dy: Double, _ dx: Double) -> Void
    /// Whether frames come from a real timer (tests step by hand).
    var usesTimer: Bool
    /// The running apps, read off the main thread.
    var runningApps: @Sendable () async -> [ScrollApp]
    /// The app in front.
    var frontmost: @MainActor () -> pid_t

    /// The real world.
    @MainActor static var live: SmoothScrollingEnvironment {
        // Each piece.
        SmoothScrollingEnvironment(
            tapCenter: .shared,
            post: { dy, dx in ScrollPoster.smoothStep(deltaY: dy, deltaX: dx, checksPermission: false) },
            usesTimer: true, runningApps: { await SmoothScrollingFeature.liveRunningApps() },
            frontmost: { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 })
    }
}

/// Makes wheel mice glide like trackpads (PRES-05). Trackpads, Magic Mouse, modified scrolls,
/// excluded apps and games are left untouched. Needs Accessibility, because it replaces the wheel's
/// events with smooth ones.
@MainActor
final class SmoothScrollingFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "smoothScrolling"
    /// Its place in Settings.
    static let group: FeatureGroup = .keyboard
    /// Replacing wheel events needs Accessibility.
    static var requiredPermissions: Set<Permission> {
        // An active tap.
        [.accessibility]
    }
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Smooth Scrolling", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Makes a wheel mouse glide like a trackpad.", bundle: .texts)
    }

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    private let environment: SmoothScrollingEnvironment
    /// The glide.
    let scroller: SmoothScroller
    /// What the tap's thread decides with.
    let policy = ScrollPolicyBox()
    /// The tap subscription, while allowed.
    private var tapToken: ResourceLedger.Token?
    /// Running apps by process, for exclusions.
    private var apps: [pid_t: ScrollApp] = [:]

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // The live environment.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: SmoothScrollingEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
        // The glide.
        self.scroller = SmoothScroller(usesTimer: environment.usesTimer, post: environment.post)
    }

    /// Reads the running apps, watches for changes, and starts smoothing once Accessibility is allowed.
    func start() async throws {
        // The settings.
        applySettings()
        // Each one follows.
        context.onSettingChange(SmoothScrollingSettings.speed) { [weak self] _ in self?.applySettings() }
        // Smoothness.
        context.onSettingChange(SmoothScrollingSettings.smoothness) { [weak self] _ in self?.applySettings() }
        // Games.
        context.onSettingChange(SmoothScrollingSettings.skipGames) { [weak self] _ in self?.updateExclusions() }
        // The list.
        context.onSettingChange(SmoothScrollingSettings.excludedApps) { [weak self] _ in self?.updateExclusions() }
        // The running apps.
        for app in await environment.runningApps() { apps[app.pid] = app }
        // Excluded ones.
        updateExclusions()
        // The app in front.
        frontmostChanged()
        // Apps launching and quitting.
        let workspace = NSWorkspace.shared.notificationCenter
        // Launched.
        context.resources.observe(NSWorkspace.didLaunchApplicationNotification, in: workspace) { [weak self] in
            // Re-read.
            self?.refreshApps()
        }
        // Quit.
        context.resources.observe(NSWorkspace.didTerminateApplicationNotification, in: workspace) { [weak self] in
            // Re-read.
            self?.refreshApps()
        }
        // Another app in front.
        context.resources.observe(NSWorkspace.didActivateApplicationNotification, in: workspace) { [weak self] in
            // Remembered.
            self?.frontmostChanged()
        }
        // Accessibility being granted or taken away.
        context.resources.own(context.permissions.onChange { [weak self] in self?.updateTap() })
        // Smoothing, if allowed.
        updateTap()
        // Note it.
        context.logger.info("smooth scrolling started")
    }

    /// Stops smoothing; the wheel's own events flow again.
    func stop() async {
        // No more glide.
        scroller.cancel()
        // The tap, observers and settings watches.
        context.resources.releaseAll()
        // Forgotten.
        tapToken = nil
        // Note it.
        context.logger.info("smooth scrolling stopped")
    }

    /// Subscribes while Accessibility is allowed, so a missing permission never blocks the shared tap.
    func updateTap() {
        // Allowed now.
        let allowed = context.permissions.state(of: .accessibility) == .granted
        // Allowed and not yet listening.
        if allowed, tapToken == nil {
            // The policy, for the tap's thread.
            let policy = policy
            // The glide.
            let scroller = scroller
            // Wheel events, replaced by smooth ones.
            tapToken = context.listen(to: .scroll, mode: .filter, center: environment.tapCenter) { event in
                // Left alone.
                guard let glide = policy.current.glide(for: event) else { return .pass }
                // Glided instead.
                scroller.add(dy: glide.dy, dx: glide.dx)
                // The notch itself never reaches the app.
                return .swallow
            }
        } else if !allowed, let tapToken {
            // Not allowed any more: the wheel's own events flow.
            context.resources.release(tapToken)
            // Forgotten.
            self.tapToken = nil
            // No glide.
            scroller.cancel()
        }
    }

    /// Whether wheel events are being smoothed.
    var isSmoothing: Bool {
        // Subscribed.
        tapToken != nil
    }

    /// Pushes speed and smoothness to the tap and the glide.
    private func applySettings() {
        // Points per line.
        let points =
            SmoothScrollingSettings.basePoints
            * min(3, max(0.25, context.settings.value(SmoothScrollingSettings.speed)))
        // To the tap.
        policy.update { $0.pointsPerLine = points }
        // To the glide.
        scroller.setShare(
            SmoothScrollingSettings.share(for: context.settings.value(SmoothScrollingSettings.smoothness)))
    }

    /// Recomputes which processes are left alone.
    private func updateExclusions() {
        // The user's list.
        let listed = Set(context.settings.value(SmoothScrollingSettings.excludedApps))
        // Games too, unless turned off.
        let skipGames = context.settings.value(SmoothScrollingSettings.skipGames)
        // The processes.
        let excluded = Set(
            apps.values.filter { app in (app.bundleID.map(listed.contains) ?? false) || (skipGames && app.isGame) }.map(
                \.pid))
        // To the tap.
        policy.update { $0.excluded = excluded }
    }

    /// Re-reads the running apps off the main thread.
    private func refreshApps() {
        // The reader.
        let read = environment.runningApps
        // In the background, then applied here.
        Task { [weak self] in
            // Read.
            let running = await read()
            // Applied.
            self?.replaceApps(running)
        }
    }

    /// Replaces the running apps.
    /// - Parameter running: The apps.
    func replaceApps(_ running: [ScrollApp]) {
        // By process.
        apps = Dictionary(running.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        // Exclusions follow.
        updateExclusions()
    }

    /// Remembers the app in front.
    private func frontmostChanged() {
        // The process.
        let pid = environment.frontmost()
        // To the tap.
        policy.update { $0.frontmost = pid }
    }

    /// The running apps with a window, and whether each says it's a game. Reads Info.plist files,
    /// so it runs off the main thread.
    nonisolated static func liveRunningApps() async -> [ScrollApp] {
        // Regular apps only.
        let running = await MainActor.run {
            // Process, bundle identifier and bundle URL.
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map {
                ($0.processIdentifier, $0.bundleIdentifier, $0.bundleURL)
            }
        }
        // Each one's category.
        return running.map { pid, bundleID, url in
            // The declared category.
            let category = url.flatMap {
                Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
            }
            // Games and every games subcategory.
            return ScrollApp(pid: pid, bundleID: bundleID, isGame: isGameCategory(category))
        }
    }

    /// Whether an App Store category is a games one.
    /// - Parameter category: The `LSApplicationCategoryType` value.
    nonisolated static func isGameCategory(_ category: String?) -> Bool {
        // "public.app-category.games" and "public.app-category.action-games" and the like.
        guard let category = category?.lowercased(), category.hasPrefix("public.app-category.") else { return false }
        // Ends in "games".
        return category.hasSuffix("games")
    }
}
