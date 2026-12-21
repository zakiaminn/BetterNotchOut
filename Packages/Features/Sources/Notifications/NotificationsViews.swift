// NotchKit provides the Home card size.
import NotchKit
// NotchUI provides the island's theme and buttons.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the buttons a banner has.
import SystemBridge

/// An app's icon, or a bell when the app isn't known.
struct NotificationIcon: View {
    /// The list, which finds icons.
    let model: NotificationsModel
    /// The notification.
    let item: MirroredNotification
    /// Its size.
    let size: CGFloat
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Icon or bell.
    var body: some View {
        // Either, the same size.
        Group {
            // The app's own.
            if let icon = model.icon(for: item) {
                // Scaled.
                Image(nsImage: icon).resizable()
            } else {
                // A bell.
                Image(systemName: "bell.badge.fill").resizable().scaledToFit().padding(size * 0.15)
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
            }
        }
        // Square.
        .frame(width: size, height: size)
        // The name is read with the text.
        .accessibilityHidden(true)
    }
}

/// A notification's words: app and time, title, and as much of the text as fits.
struct NotificationText: View {
    /// The notification.
    let item: MirroredNotification
    /// How many lines the text may have.
    let bodyLines: Int
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Three rows at most.
    var body: some View {
        // Tight rows.
        VStack(alignment: .leading, spacing: 1) {
            // App and time.
            HStack(spacing: 4) {
                // The app.
                Text(item.appName)
                // Then the time, at the end.
                Spacer(minLength: 4)
                // Hours and minutes.
                Text(item.date, format: .dateTime.hour().minute())
            }
            // Small and dim.
            .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            // The title, with the subtitle after it.
            if !item.title.isEmpty {
                // One line.
                Text(item.subtitle.isEmpty ? item.title : "\(item.title) · \(item.subtitle)")
                    // Emphasized.
                    .font(theme.font(.body).weight(.semibold))
            }
            // The text.
            if !item.body.isEmpty {
                // As much as fits.
                Text(item.body).font(theme.font(.caption)).lineLimit(bodyLines)
            }
        }
        // Everything else on one line.
        .lineLimit(1)
        // To the left.
        .frame(maxWidth: .infinity, alignment: .leading)
        // Bright.
        .foregroundStyle(theme.primary)
    }
}

/// A notification as a popup: click to open it, or use its buttons.
struct NotificationCardView: View {
    /// The room under the text for one row of buttons.
    static let actionsHeight: CGFloat = 32

    /// The list, which does the work.
    let model: NotificationsModel
    /// The notification.
    let item: MirroredNotification
    /// Takes the popup down.
    let onDone: @MainActor () -> Void

    /// The card's size: buttons need a row of their own.
    /// - Parameter item: The notification.
    static func size(for item: MirroredNotification) -> CGSize {
        // Text beside the icon; two lines of it when there is any.
        CGSize(width: 440, height: (item.body.isEmpty ? 48 : 78) + (item.actions.isEmpty ? 0 : actionsHeight))
    }

    /// Icon and words, then buttons.
    var body: some View {
        // Two rows.
        VStack(spacing: 6) {
            // The notification itself.
            Button {
                // Opened in its app.
                model.onOpen(item)
                // Done with it.
                onDone()
            } label: {
                // Icon beside the words.
                HStack(alignment: .top, spacing: 10) {
                    // The app.
                    NotificationIcon(model: model, item: item, size: 32)
                    // The words.
                    NotificationText(item: item, bodyLines: 2)
                }
                // The gaps take clicks too.
                .contentShape(Rectangle())
            }
            // No button look.
            .buttonStyle(.plain)
            // Its buttons, while macOS still takes them.
            if !item.actions.isEmpty {
                // One row.
                NotificationActions(model: model, item: item, onDone: onDone)
            }
        }
        // Away from the edges.
        .padding(.horizontal, 16).padding(.vertical, 8)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// A notification's own buttons, and one to close it.
struct NotificationActions: View {
    /// How many of its own fit.
    private static let limit = 3

    /// The list, which does the work.
    let model: NotificationsModel
    /// The notification.
    let item: MirroredNotification
    /// Called after one was used.
    var onDone: @MainActor () -> Void = {}

    /// One row.
    var body: some View {
        // Side by side.
        HStack(spacing: 6) {
            // Close comes first, like on the left of an alert.
            Button(String(localized: "Close", bundle: .module)) {
                // Also out of Notification Center.
                model.onClose(item)
                // Done with it.
                onDone()
            }
            // Then its own.
            ForEach(item.actions.prefix(Self.limit)) { action in
                // Named by the app.
                Button(action.title) {
                    // As if clicked on the banner.
                    model.onAction(item, action.id)
                    // Done with it.
                    onDone()
                }
            }
        }
        // Capsules.
        .buttonStyle(IslandPillButtonStyle())
        // They work only while macOS shows the notification.
        .disabled(!model.onScreen.contains(item.id))
        // To the right, under the text.
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// An alert that stays until it's answered, under the closed notch.
struct NotificationAlertView: View {
    /// The strip's height under the notch row.
    static let height: CGFloat = 96

    /// The list, which does the work.
    let model: NotificationsModel
    /// The notification.
    let item: MirroredNotification

    /// The same as a popup, narrower.
    var body: some View {
        // Words, then buttons.
        VStack(spacing: 6) {
            // Clicking the words opens the app.
            Button {
                // Opened.
                model.onOpen(item)
            } label: {
                // The words; the icon is beside the notch.
                NotificationText(item: item, bodyLines: 1).contentShape(Rectangle())
            }
            // No button look.
            .buttonStyle(.plain)
            // The buttons.
            NotificationActions(model: model, item: item)
        }
        // Away from the edges.
        .padding(.horizontal, 14).padding(.vertical, 6)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// One line in the list.
struct NotificationRow: View {
    /// The list.
    let model: NotificationsModel
    /// The notification.
    let item: MirroredNotification
    /// Whether the pointer is on it.
    @State private var isHovered = false
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Icon, words, and a button to remove it.
    var body: some View {
        // Side by side.
        HStack(alignment: .top, spacing: 8) {
            // Opens it.
            Button {
                // In its app.
                model.onOpen(item)
            } label: {
                // Icon beside the words.
                HStack(alignment: .top, spacing: 8) {
                    // The app.
                    NotificationIcon(model: model, item: item, size: 24)
                    // The words.
                    NotificationText(item: item, bodyLines: 2)
                }
                // The gaps take clicks too.
                .contentShape(Rectangle())
            }
            // No button look.
            .buttonStyle(.plain)
            // Removes it.
            Button {
                // From this list; Notification Center keeps it.
                model.remove(item)
            } label: {
                // A small cross.
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.secondary)
                    // A comfortable target.
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            // No button look.
            .buttonStyle(.plain)
            // Only under the pointer, without moving anything.
            .opacity(isHovered ? 1 : 0)
            // For VoiceOver it's always there.
            .accessibilityLabel(Text("Remove from the list", bundle: .module))
        }
        // Follow the pointer.
        .onHover { isHovered = $0 }
    }
}

/// The Notifications tab: everything that came, newest first.
struct NotificationsTabView: View {
    /// The list.
    let model: NotificationsModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Heading over list.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // Nothing yet.
            if model.items.isEmpty {
                // Said plainly.
                IslandNote(Text("New notifications show here. The list is kept until you quit.", bundle: .module))
            } else {
                // How many, and a way to clear them.
                HStack {
                    // The number.
                    Text("\(model.items.count) notifications", bundle: .module)
                        // Small and dim.
                        .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                    // The button goes right.
                    Spacer()
                    // This list only.
                    Button(String(localized: "Clear list", bundle: .module)) { model.clear() }
                        // A capsule.
                        .buttonStyle(IslandPillButtonStyle())
                }
                // All of them.
                ScrollView {
                    // Only the visible ones are built.
                    LazyVStack(alignment: .leading, spacing: 8) {
                        // One line each.
                        ForEach(model.items) { item in NotificationRow(model: model, item: item) }
                    }
                }
                // No scroll bar over the island.
                .scrollIndicators(.never)
            }
        }
        // Like every tab.
        .islandTabLayout()
        // Seen.
        .onAppear { model.listAppeared() }
        // No longer.
        .onDisappear { model.listDisappeared() }
    }
}

/// The Notifications card on Home: the newest few.
struct NotificationsHomeView: View {
    /// The list.
    let model: NotificationsModel
    /// The card's size.
    let span: HomeCardSpan
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Heading over lines.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // The name.
            Text("Notifications", bundle: .module).font(theme.font(.caption).weight(.semibold))
            // Nothing yet.
            if model.items.isEmpty {
                // Said plainly.
                IslandNote(Text("Nothing new.", bundle: .module))
            }
            // One line each, as many as fit.
            ForEach(model.items.prefix(span.rows * 3 - 1)) { item in
                // Opens it.
                Button {
                    // In its app.
                    model.onOpen(item)
                } label: {
                    // Icon and one line.
                    HStack(spacing: 6) {
                        // The app.
                        NotificationIcon(model: model, item: item, size: 14)
                        // What it says.
                        Text([item.title, item.body].filter { !$0.isEmpty }.joined(separator: ": "))
                            // Small, on one line.
                            .font(theme.font(.caption)).lineLimit(1)
                    }
                    // The gaps take clicks too.
                    .contentShape(Rectangle())
                }
                // No button look.
                .buttonStyle(.plain)
            }
            // At the top.
            Spacer(minLength: 0)
        }
        // To the left.
        .frame(maxWidth: .infinity, alignment: .leading)
        // Seen.
        .onAppear { model.listAppeared() }
        // No longer.
        .onDisappear { model.listDisappeared() }
    }
}
