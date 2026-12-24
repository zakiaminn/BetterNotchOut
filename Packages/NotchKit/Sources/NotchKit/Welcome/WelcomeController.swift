// AppKit provides the window.
import AppKit
// NotchUI provides the island's look and buttons.
import NotchUI
// SwiftUI provides the hosting controller.
import SwiftUI

/// What the tour reads and changes.
@MainActor
struct WelcomeServices {
    /// Typed preferences.
    let settings: SettingsStore
    /// The features to choose from.
    let features: FeatureRegistry
    /// Permission states and requests.
    let permissions: PermissionsCenter
    /// Open at login.
    let loginItem: LoginItemController
    /// Looks for updates.
    let updates: UpdateController
    /// Opens a page of the settings window, and a row on it.
    let openSettings: @MainActor (_ place: String) -> Void
}

/// Shows the tour to new users and what changed to those who updated (APP-03).
///
/// The window exists only while it's open. The tour comes up by itself once, on the first start. After an
/// update, only a popup on the island asks whether to see what changed: nobody wants a window for that.
@MainActor
public final class WelcomeController: NSObject, NSWindowDelegate {
    /// What the tour reads and changes.
    private let services: WelcomeServices
    /// Shows a popup on the island.
    private let activities: ActivityCenter
    /// Whether the app had stored anything before this start.
    private let hadSettings: Bool
    /// The open window.
    private var window: NSWindow?

    /// Creates the controller; nothing is shown before `start()`.
    /// - Parameters:
    ///   - settings: Typed preferences.
    ///   - features: The features to choose from.
    ///   - permissions: Permission states and requests.
    ///   - loginItem: Open at login.
    ///   - updates: Looks for updates.
    ///   - activities: Shows the popup after an update.
    ///   - hadSettings: Whether the app had stored anything before this start.
    ///   - openSettings: Opens a page of the settings window.
    public init(
        settings: SettingsStore, features: FeatureRegistry, permissions: PermissionsCenter,
        loginItem: LoginItemController, updates: UpdateController, activities: ActivityCenter, hadSettings: Bool,
        openSettings: @escaping @MainActor (_ place: String) -> Void
    ) {
        // Together.
        services = WelcomeServices(
            settings: settings, features: features, permissions: permissions, loginItem: loginItem, updates: updates,
            openSettings: openSettings)
        // Kept.
        self.activities = activities
        // Kept.
        self.hadSettings = hadSettings
        // NSObject's initializer.
        super.init()
    }

    /// Shows what's due, once per version.
    public func start() {
        // The version that ran last.
        let last = services.settings[WelcomeSettings.lastVersion]
        // What to show.
        let due = WelcomeKind.due(hadSettings: hadSettings, lastVersion: last, current: AppVersion.short)
        // From now on it's this one, whatever the user does with the window.
        services.settings[WelcomeSettings.lastVersion] = AppVersion.short
        // Each of them.
        switch due {
        // Every ordinary start.
        case .nothing: break
        // Somebody new.
        case .tour: showTour()
        // Only when there's something to say.
        case .whatsNew: if ReleaseNotes.current != nil { offerWhatsNew() }
        }
    }

    /// Opens the tour.
    public func showTour() {
        // The first page.
        show(
            WelcomeTourView(services: services) { [weak self] in self?.close() },
            title: String(localized: "Welcome to BetterNotchOut", bundle: .module))
    }

    /// Opens the list of what changed in this version.
    public func showWhatsNew() {
        // The part of the changelog.
        show(
            WhatsNewView(notes: .current) { [weak self] in self?.close() },
            title: String(localized: "What’s New", bundle: .module))
    }

    /// Asks on the island whether to see what changed.
    private func offerWhatsNew() {
        // To take it down after a click.
        let id = UUID()
        // The question and its button.
        let card = IslandPopupCard(size: CGSize(width: 340, height: 56)) { [weak self] in
            // Type-erased for the popup.
            AnyView(
                UpdatedCard(version: AppVersion.short) {
                    // The popup is done.
                    self?.activities.dismissPopup(id: id)
                    // The list.
                    self?.showWhatsNew()
                })
        }
        // Long enough to notice after a restart.
        activities.post(
            IslandPopup(
                systemImage: "sparkles",
                title: String(localized: "BetterNotchOut was updated to \(AppVersion.short)", bundle: .module),
                duration: 12, alert: .updates, card: card, id: id))
    }

    /// Opens the window with a view, or shows the view in the open one.
    /// - Parameters:
    ///   - view: What to show.
    ///   - title: The window's title, which isn't drawn but is read aloud.
    private func show(_ view: some View, title: String) {
        // The one that's open, or a new one.
        let window = window ?? makeWindow()
        // Remembered while it's open.
        self.window = window
        // For VoiceOver and Mission Control.
        window.title = title
        // The view, at its own size.
        window.contentViewController = NSHostingController(rootView: view)
        // Its size right away, so that the middle is the middle.
        window.setContentSize(WelcomeLayout.size)
        // In the middle.
        window.center()
        // An agent app has to come forward first.
        NSApp.activate()
        // In front, with the keyboard.
        window.makeKeyAndOrderFront(nil)
    }

    /// Makes an empty window.
    private func makeWindow() -> NSWindow {
        // The content comes later.
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: WelcomeLayout.size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: true)
        // Only the close button on top of the page.
        window.titlebarAppearsTransparent = true
        // The page has a heading of its own.
        window.titleVisibility = .hidden
        // Anywhere without a control.
        window.isMovableByWindowBackground = true
        // Released when it closes, by us.
        window.isReleasedWhenClosed = false
        // Tells us when that happens.
        window.delegate = self
        // Ready.
        return window
    }

    /// Closes the window.
    private func close() {
        // As if by its button.
        window?.close()
    }

    /// Lets go of the window and its views.
    public func windowWillClose(_ notification: Notification) {
        // Nothing keeps it.
        window = nil
    }
}

/// The popup after an update.
private struct UpdatedCard: View {
    /// The new version.
    let version: String
    /// Opens the list.
    let open: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A line and a button.
    var body: some View {
        // Side by side.
        HStack(spacing: 12) {
            // What happened.
            Text("BetterNotchOut was updated to \(version)", bundle: .module)
                // Readable at a glance.
                .font(theme.font(.body))
                // Bright.
                .foregroundStyle(theme.primary)
                // Never more.
                .lineLimit(2)
            // Between them.
            Spacer(minLength: 0)
            // The list.
            Button(action: open) { Text("What’s New", bundle: .module) }
                // Like the others on the island.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
        }
        // Off the edges.
        .padding(.horizontal, 18)
        // In the middle of the card.
        .frame(maxHeight: .infinity)
    }
}
