// AppKit tells which app is in front.
import AppKit
// NotchKit provides the feature protocol, the moment and Focus.
import NotchKit
// NotchUI provides the island's look and buttons.
import NotchUI
// SwiftUI provides the card.
import SwiftUI

/// What the tips remember.
enum TipSettings {
    /// The tips that were shown.
    static let seen = SettingKey<[String]>("tips.seen", default: [])
    /// When the last one was shown, in seconds since 1970; 0 for never.
    static let last = SettingKey<Double>("tips.last", default: 0)
}

/// What the tips ask the Mac.
struct TipEnvironment {
    /// The app in front.
    var app: @MainActor () -> String?
    /// How many displays there are.
    var displays: @MainActor () -> Int
    /// Whether the user is in a call, in full screen, presenting or in a Focus.
    var isBusy: @MainActor () async -> Bool
    /// The time.
    var now: @MainActor () -> Date
    /// How long the user has to stay in an app before a tip comes.
    var settling: Duration

    /// The real Mac.
    @MainActor static var live: TipEnvironment {
        // Each question is asked only when a tip is due.
        TipEnvironment(
            app: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }, displays: { NSScreen.screens.count },
            isBusy: {
                // A Pomodoro runs.
                if FocusSession.shared.isFocusing { return true }
                // macOS's own Focus, which can only be read with Full Disk Access.
                if SystemFocus.shared.isOn ?? FocusDatabase.isFocusOn(in: FocusDatabase.directory) ?? false {
                    return true
                }
                // A call, something in full screen or a slideshow.
                return await SystemMoment().isQuietTime()
            }, now: { Date() }, settling: .seconds(20))
    }
}

/// Now and then points out something the app can do, going by what the user does (CORE-14).
///
/// At most one a day, each one once, and never in a Focus, a call or in full screen. It looks only when another
/// app comes to the front, so it costs nothing in between.
@MainActor
final class TipsFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "tips"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// Name in Settings.
    static var displayName: String {
        // Localized in this module.
        String(localized: "Tips", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized in this module.
        String(
            localized: "Now and then points out something useful. At most one a day, never in a Focus or a call.",
            bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What it asks the Mac.
    private let environment: TipEnvironment
    /// Waits until the user has settled in an app.
    private let settled = DeadlineAlarm()

    /// Creates the feature.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // The real Mac.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature with its own answers.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - environment: What it asks the Mac.
    init(context: FeatureContext, environment: TipEnvironment) {
        // Kept.
        self.context = context
        // Kept.
        self.environment = environment
    }

    /// Looks whenever another app comes to the front.
    func start() async throws {
        // Costs nothing until then.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: NSWorkspace.shared.notificationCenter
        ) { [weak self] in
            // Maybe.
            self?.appChanged()
        }
        // The alarm goes with the feature.
        context.resources.track(.timer) { [settled] in settled.cancel() }
        // Note it.
        context.logger.info("tips started")
    }

    /// Stops looking.
    func stop() async {
        // The observer and the alarm.
        context.resources.releaseAll()
        // Note it.
        context.logger.info("tips stopped")
    }

    /// Another app is in front: waits a little, unless today's tip was shown already.
    func appChanged() {
        // On most days that's the end of it.
        guard TipEngine.isDue(last: last, now: environment.now()) else { return settled.cancel() }
        // From the beginning, if the user is only passing through.
        settled.cancel()
        // Once they've stayed.
        settled.arm(at: .now + environment.settling, tolerance: .seconds(5)) { [weak self] in
            // The checks take a moment.
            self?.context.resources.task { [weak self] in await self?.look() }
        }
    }

    /// Shows a tip if there's a useful one and it doesn't disturb.
    func look() async {
        // What's known.
        let settings = context.settings
        // The facts.
        let facts = TipFacts(
            app: environment.app(), displays: environment.displays(), seen: Set(settings[TipSettings.seen]), last: last,
            now: environment.now(),
            isOn: { settings[SettingKey<Bool>("feature.\($0).enabled", default: false)] })
        // Nothing useful, or not today.
        guard let tip = TipEngine.next(from: Tip.all, facts: facts) else { return }
        // Not now.
        guard await !environment.isBusy(), !Task.isCancelled else { return }
        // Once is enough.
        settings[TipSettings.seen].append(tip.id)
        // Not another one today.
        settings[TipSettings.last] = facts.now.timeIntervalSince1970
        // On the island.
        show(tip)
    }

    /// Shows a tip.
    /// - Parameter tip: The tip.
    private func show(_ tip: Tip) {
        // To take it down after a click.
        let id = UUID()
        // The card with its button.
        let card = IslandPopupCard(size: TipCard.size) { [weak self] in
            // Type-erased for the popup.
            AnyView(
                TipCard(tip: tip) {
                    // The popup is done.
                    self?.context.dismissPopup(id: id)
                    // The switch, lit up.
                    self?.context.openSettings(tip.place)
                })
        }
        // Long enough to read; waits while the pointer is on it.
        context.showPopup(
            IslandPopup(
                systemImage: "lightbulb.fill", title: tip.title, duration: 10, importance: .notice, card: card, id: id))
        // Which one isn't about the user, but what they do is: only the fact.
        context.logger.info("showed a tip")
    }

    /// When the last tip was shown.
    private var last: Date? {
        // Zero is never.
        let seconds = context.settings[TipSettings.last]
        // As a date.
        return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    /// The page: the switch, what Focus means here, and a fresh start.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Typed preferences.
        let settings = context.settings
        // The permissions.
        let permissions = context.permissions
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "lightbulb",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Every tip again.
                SettingsRow(
                    id: "again", title: String(localized: "Show tips again", bundle: .texts),
                    keywords: ["reset", "seen", "hint"]
                ) { TipsAgainRow(settings: settings, permissions: permissions) },
            ])
    }
}

/// How many tips there were, and a button to begin again.
private struct TipsAgainRow: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// Tells whether macOS's Focus can be read.
    let permissions: PermissionsCenter

    /// A row with a button, and a note.
    var body: some View {
        // How many.
        let seen = settings[TipSettings.seen].count
        // The usual row.
        LabeledContent {
            // From the beginning.
            Button {
                // Forgotten.
                settings.reset(TipSettings.seen)
            } label: {
                Text("Start Over", bundle: .texts)
            }
            // Nothing to forget.
            .disabled(seen == 0)
        } label: {
            // What it does.
            Text("Show tips again", bundle: .texts)
            // How far it is.
            Text("\(seen) of \(Tip.all.count) shown", bundle: .texts)
        }
        // Honest about what it can't see.
        if permissions.state(of: .fullDiskAccess) != .granted {
            // Why.
            Text(
                "Without Full Disk Access, BetterNotchOut can't see whether a macOS Focus is on. It still holds tips back during calls, in full screen and while a Pomodoro runs.",
                bundle: .texts
            )
            // Quiet.
            .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// A tip on the island.
struct TipCard: View {
    /// The card's size.
    static let size = CGSize(width: 400, height: 62)

    /// The tip.
    let tip: Tip
    /// Opens its setting.
    let open: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A symbol, two lines and a button.
    var body: some View {
        // Side by side.
        HStack(spacing: 12) {
            // What it's about.
            Image(systemName: tip.systemImage)
                // As large as the two lines.
                .font(.system(size: 20 * theme.layoutScale)).foregroundStyle(theme.accent)
                // Lined up from tip to tip.
                .frame(width: 28)
                // The title says it.
                .accessibilityHidden(true)
            // The words.
            VStack(alignment: .leading, spacing: 2) {
                // Strong.
                Text(verbatim: tip.title).font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(1)
                // Quiet.
                Text(verbatim: tip.detail).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(2)
                    // Both lines.
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Between them.
            Spacer(minLength: 0)
            // To the setting.
            Button(action: open) { Text("Show Me", bundle: .texts) }
                // Like the others on the island.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
        }
        // Off the edges.
        .padding(.horizontal, 18).padding(.bottom, 6)
        // In the middle of the card.
        .frame(maxHeight: .infinity)
    }
}
