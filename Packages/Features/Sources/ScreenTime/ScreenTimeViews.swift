// AppKit provides app names and icons.
import AppKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Which span the tab shows.
enum UsageSpan: Hashable {
    /// Today.
    case today
    /// This week.
    case week
}

/// One app's line in the list.
struct AppUsage: Identifiable, Equatable {
    /// The bundle ID.
    let id: String
    /// Seconds in front.
    let seconds: Double

    /// The apps with the most time first, at most `limit` of them.
    /// - Parameters:
    ///   - usage: Seconds per bundle ID.
    ///   - limit: How many to keep.
    static func top(_ usage: [String: Double], limit: Int) -> [AppUsage] {
        // Most time first, ties by ID so the order is stable.
        usage.map { AppUsage(id: $0.key, seconds: $0.value) }
            // Sort.
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.id < $1.id }
            // Keep the top.
            .prefix(limit).map { $0 }
    }
}

/// Looks up and caches app names and icons by bundle ID.
@MainActor
enum AppInfo {
    /// Names and icons found so far.
    private static var cache: [String: (name: String, icon: NSImage?)] = [:]

    /// An app's name and icon (the bundle ID when the app is gone).
    /// - Parameter bundleID: The app's bundle ID.
    static func lookup(_ bundleID: String) -> (name: String, icon: NSImage?) {
        // Cached.
        if let hit = cache[bundleID] { return hit }
        // Where the app lives, if it's installed.
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        // Its display name, or the ID.
        let name = url.map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        }
        // Its icon.
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
        // Remember.
        let info = (name ?? bundleID, icon)
        // Store it.
        cache[bundleID] = info
        // The answer.
        return info
    }
}

/// The Screen Time tab: today or this week, the total and the top apps.
struct ScreenTimeTabView: View {
    /// The tracker.
    let tracker: ScreenTimeTracker
    /// Clears the history.
    let onClear: @MainActor () -> Void
    /// The span shown.
    @State private var span = UsageSpan.today
    /// Whether Clear is waiting for a second click.
    @State private var confirmingClear = false
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Picker, total, list.
    var body: some View {
        // The usage for the span.
        let usage = span == .today ? tracker.ledger.usage(on: Date()) : tracker.ledger.usage(weekOf: Date())
        // The top apps.
        let apps = AppUsage.top(usage, limit: 5)
        // The longest, for bar lengths.
        let longest = apps.first?.seconds ?? 1
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // Span picker, total and clear.
            HStack {
                // Today or this week.
                Picker(String(localized: "Span", bundle: .module), selection: $span) {
                    // Today.
                    Text("Today", bundle: .module).tag(UsageSpan.today)
                    // This week.
                    Text("This Week", bundle: .module).tag(UsageSpan.week)
                }
                // Segmented.
                .pickerStyle(.segmented)
                // No label.
                .labelsHidden()
                // Compact.
                .frame(width: 170)
                // Push the rest right.
                Spacer()
                // The total.
                Text(Self.duration(usage.values.reduce(0, +))).font(theme.font(.body).weight(.semibold))
                    .monospacedDigit()
                // Clear, with a second click to confirm.
                Button(
                    confirmingClear
                        ? String(localized: "Clear All?", bundle: .module) : String(localized: "Clear", bundle: .module)
                ) {
                    // Second click clears.
                    if confirmingClear {
                        // Clear.
                        onClear()
                        // Done.
                        confirmingClear = false
                    } else {
                        // Ask again.
                        confirmingClear = true
                    }
                }
                // Small.
                .controlSize(.small)
                // Red while confirming.
                .tint(confirmingClear ? .red : nil)
            }
            // Nothing yet.
            if apps.isEmpty {
                // A hint.
                Text("Nothing counted yet.", bundle: .module).font(theme.font(.caption)).foregroundStyle(
                    theme.secondary)
            }
            // One line per app.
            ForEach(apps) { app in
                // Icon, name, bar, time.
                UsageRow(app: app, fraction: app.seconds / longest)
            }
        }
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Padding.
        .padding(.horizontal, 12)
        // A moved mouse cancels a pending clear.
        .onHover { inside in if !inside { confirmingClear = false } }
    }

    /// Hours and minutes, e.g. "2h 05m" or "12m".
    /// - Parameter seconds: The time.
    static func duration(_ seconds: Double) -> String {
        // Whole minutes.
        let minutes = Int(seconds / 60)
        // Under an hour: minutes only.
        guard minutes >= 60 else { return String(localized: "\(minutes)m", bundle: .module) }
        // Hours and minutes.
        return String(localized: "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m", bundle: .module)
    }
}

/// One app's row: icon, name, a bar and the time.
struct UsageRow: View {
    /// The app and its time.
    let app: AppUsage
    /// Its bar's length relative to the longest.
    let fraction: Double
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Laid out in a line.
    var body: some View {
        // The app's name and icon.
        let info = AppInfo.lookup(app.id)
        // In a line.
        HStack(spacing: 8) {
            // The icon, or a blank square.
            Group {
                // The real icon.
                if let icon = info.icon {
                    // Drawn small.
                    Image(nsImage: icon).resizable()
                } else {
                    // A placeholder.
                    RoundedRectangle(cornerRadius: 3).fill(theme.primary.opacity(0.2))
                }
            }
            // Icon size.
            .frame(width: 16, height: 16)
            // The name.
            Text(info.name).font(theme.font(.caption)).lineLimit(1).frame(width: 110, alignment: .leading)
            // The bar.
            GeometryReader { proxy in
                // Filled to the fraction.
                Capsule().fill(theme.accent.opacity(0.8))
                    // At least a sliver.
                    .frame(width: max(3, proxy.size.width * fraction))
            }
            // Thin.
            .frame(height: 6)
            // The time.
            Text(ScreenTimeTabView.duration(app.seconds)).font(theme.font(.caption)).monospacedDigit()
                // Right-aligned in a fixed width.
                .frame(width: 56, alignment: .trailing)
        }
    }
}
