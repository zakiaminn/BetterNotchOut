// AppKit provides the screens.
import AppKit
// NotchKit provides the Feature protocol and settings.
import NotchKit
// SwiftUI provides the settings row.
import SwiftUI
// SystemBridge moves the banners.
import SystemBridge

/// Where macOS's banners go (NOTI-02).
enum BannerPositionSettings {
    /// The corner or edge.
    static let place = SettingKey<BannerPlace>("bannerPosition.place", default: .topLeft)
}

/// Puts macOS's own notification banners in any corner or at any edge of the screen (NOTI-02).
@MainActor
final class BannerPositionFeature: Feature {
    /// Stable key; also names its settings (`bannerPosition.*`).
    static let id: FeatureID = "bannerPosition"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Banner Position", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Moves the macOS notification banners to another corner or edge.", bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Moves the banners.
    private let banners: any NotificationBannerWatching
    /// How much room the Dock takes at the bottom.
    private let dockHeight: @MainActor () -> CGFloat
    /// Changes the rule in order.
    private let work = WorkQueue()

    /// Creates the feature with the real banners.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // Real banners and Dock.
        self.init(context: context, banners: NotificationBannerBridge.shared, dockHeight: Self.dockHeight)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - banners: Moves the banners.
    ///   - dockHeight: How much room the Dock takes at the bottom.
    init(
        context: FeatureContext, banners: any NotificationBannerWatching, dockHeight: @escaping @MainActor () -> CGFloat
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.banners = banners
        // Kept.
        self.dockHeight = dockHeight
    }

    /// The room between the bottom of the main screen and what windows may use.
    private static func dockHeight() -> CGFloat {
        // Banners show on the screen with the menu bar.
        guard let screen = NSScreen.screens.first else { return 0 }
        // Zero while the Dock is hidden or at a side.
        return screen.visibleFrame.minY - screen.frame.minY
    }

    /// Moves banners once Accessibility is granted.
    func start() async throws {
        // While granted.
        context.whileGranted([.accessibility], begin: { [weak self] in self?.begin() ?? [] })
        // Noted.
        context.logger.info("banner position started")
    }

    /// macOS shows its banners where it always does.
    func stop() async {
        // The rule goes.
        context.resources.releaseAll()
        // It's gone when this returns.
        await work.finish()
        // Noted.
        context.logger.info("banner position stopped")
    }

    /// Sets the rule and follows what it depends on.
    /// - Returns: What to release when Accessibility goes away.
    private func begin() -> [ResourceLedger.Token] {
        // As things are.
        apply()
        // Together.
        return [
            // Another place.
            context.onSettingChange(BannerPositionSettings.place) { [weak self] _ in self?.apply() },
            // The Dock moved, or a display came or went.
            context.resources.observe(NSApplication.didChangeScreenParametersNotification, in: .default) {
                [weak self] in self?.apply()
            },
            // The rule itself.
            context.resources.track(.registration) { [work, banners] in
                // Banners stay where macOS puts them.
                work.add { await banners.setRule(nil, for: Self.id.rawValue) }
            },
        ]
    }

    /// Sets the rule.
    private func apply() {
        // The place, above the Dock.
        let rule = BannerRule(.move(to: context.settings[BannerPositionSettings.place], bottomInset: dockHeight()))
        // For every banner.
        work.add { [banners] in await banners.setRule(rule, for: Self.id.rawValue) }
    }

    /// The page: where banners go, on a little screen.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The heading.
        let place = String(localized: "Place", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName,
            systemImage: "rectangle.inset.topright.filled",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The place.
                SettingsRow(
                    id: "place", title: place, section: place,
                    keywords: ["corner", "edge", "position", "top", "bottom", "left", "right", "banner"]
                ) { BannerPlacePicker(settings: context.settings) },
            ]
                + context.permissionRows(
                    [.accessibility], section: String(localized: "Permission", bundle: .texts)))
    }
}

/// A little screen with a spot in every corner and at every edge.
struct BannerPlacePicker: View {
    /// Where the choice is kept.
    let settings: SettingsStore

    /// The spots as they are on a screen; the middle has none.
    private static let rows: [[BannerPlace?]] = [
        [.topLeft, .topCenter, .topRight], [.left, nil, .right], [.bottomLeft, .bottomCenter, .bottomRight],
    ]

    /// The screen, then a note.
    var body: some View {
        // Centered.
        VStack(spacing: 8) {
            // Three rows.
            VStack(spacing: 14) {
                // Each.
                ForEach(Self.rows, id: \.self) { row in
                    // Three spots.
                    HStack(spacing: 14) {
                        // Each.
                        ForEach(row, id: \.self) { place in spot(place) }
                    }
                }
            }
            // Away from the edges.
            .padding(10)
            // The screen.
            .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
            // What it's for.
            Text(
                "Only while the macOS banners show. Notifications on the island are not affected.", bundle: .texts
            )
            // Small and dim.
            .font(.caption).foregroundStyle(.secondary)
        }
        // In the middle of the row.
        .frame(maxWidth: .infinity)
    }

    /// One spot.
    /// - Parameter place: Its place, or nil for the middle.
    @ViewBuilder private func spot(_ place: BannerPlace?) -> some View {
        // A real one.
        if let place {
            // Whether it's chosen.
            let isChosen = settings[BannerPositionSettings.place] == place
            // Chooses it.
            Button {
                // Stored.
                settings[BannerPositionSettings.place] = place
            } label: {
                // As flat as a banner.
                RoundedRectangle(cornerRadius: 5).fill(isChosen ? Color.accentColor : Color.secondary.opacity(0.35))
                    // Its size.
                    .frame(width: 64, height: 18)
                    // The gaps take clicks too.
                    .contentShape(Rectangle())
            }
            // No button look.
            .buttonStyle(.plain)
            // Its name.
            .accessibilityLabel(Text(Self.name(of: place)))
            // Whether it's chosen.
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            // Its name for the pointer.
            .help(Self.name(of: place))
        } else {
            // Nothing in the middle.
            Color.clear.frame(width: 64, height: 18)
        }
    }

    /// What a place is called.
    /// - Parameter place: The place.
    static func name(of place: BannerPlace) -> String {
        // Each one.
        switch place {
        // The top row.
        case .topLeft: String(localized: "Top left", bundle: .texts)
        // Centered.
        case .topCenter: String(localized: "Top center", bundle: .texts)
        // macOS's own.
        case .topRight: String(localized: "Top right", bundle: .texts)
        // The sides.
        case .left: String(localized: "Left edge", bundle: .texts)
        // The other side.
        case .right: String(localized: "Right edge", bundle: .texts)
        // The bottom row.
        case .bottomLeft: String(localized: "Bottom left", bundle: .texts)
        // Centered.
        case .bottomCenter: String(localized: "Bottom center", bundle: .texts)
        // The last corner.
        case .bottomRight: String(localized: "Bottom right", bundle: .texts)
        }
    }
}
