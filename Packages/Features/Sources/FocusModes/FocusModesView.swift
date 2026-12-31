// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Focus tab: one tile per mode (the active one lit) and a way to turn Focus off.
struct FocusModesView: View {
    /// The modes and state.
    let model: FocusModesModel
    /// Turns a mode on, or Focus off (nil).
    let onSwitch: @MainActor (String?) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Tiles, then a line for problems.
    var body: some View {
        // Stacked.
        VStack(spacing: 8) {
            // No modes: the database can't be read yet.
            if model.snapshot.modes.isEmpty {
                // Explain.
                Text("Click to allow Full Disk Access in Settings, to see your Focus modes.", bundle: .texts)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                    // Centered.
                    .multilineTextAlignment(.center)
                    // There.
                    .opensSettings(at: FocusModesFeature.settingsPlace("permission.fullDiskAccess"))
            } else {
                // The tiles, scrolling when there are many.
                ScrollView(.horizontal, showsIndicators: false) {
                    // In a row.
                    HStack(spacing: 8) {
                        // Each mode.
                        ForEach(model.snapshot.modes) { mode in
                            // Its tile.
                            FocusTile(mode: mode, isActive: mode.id == model.snapshot.activeID) {
                                // The active one turns Focus off; others turn on.
                                onSwitch(mode.id == model.snapshot.activeID ? nil : mode.id)
                            }
                        }
                    }
                }
                // Dimmed while a Shortcut runs.
                .opacity(model.isSwitching ? 0.5 : 1)
                // No double switching.
                .disabled(model.isSwitching)
            }
            // A problem, if any.
            if let problem = model.problem {
                // Its words.
                Text(Self.text(for: problem)).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                    // To the Shortcuts, when one is missing.
                    .opensSettings(
                        at: problem == .noShortcut ? FocusModesFeature.settingsPlace("shortcuts") : nil)
            }
        }
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Padding.
        .padding(.horizontal, 12)
    }

    /// The words for a problem.
    /// - Parameter problem: The problem.
    static func text(for problem: FocusProblem) -> String {
        // One each.
        switch problem {
        case .noShortcut:
            // How to fix it.
            return String(localized: "Click to pick a Shortcut for this in Settings.", bundle: .texts)
        case .shortcutFailed(let name):
            // Which one failed.
            return String(localized: "The Shortcut “\(name)” didn't finish.", bundle: .texts)
        }
    }
}

/// One mode's tile: its symbol in its tint and its name.
struct FocusTile: View {
    /// The mode.
    let mode: FocusMode
    /// Whether it's on.
    let isActive: Bool
    /// What a click does.
    let action: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tile.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // Symbol over name.
            VStack(spacing: 4) {
                // The symbol in the mode's tint.
                Image(systemName: mode.symbol).font(.system(size: 18, weight: .medium))
                    // Tinted, or white when lit.
                    .foregroundStyle(isActive ? Color.white : Self.color(mode.tint))
                // The name.
                Text(mode.name).font(theme.font(.caption)).lineLimit(1)
            }
            // A fixed tile size.
            .frame(width: 84, height: 56)
            // Lit while on.
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    // The tint while on, faint otherwise.
                    .fill(isActive ? Self.color(mode.tint).opacity(0.85) : theme.primary.opacity(0.1))
            )
            // The whole tile is clickable.
            .contentShape(Rectangle())
        }
        // No default chrome.
        .buttonStyle(.plain)
        // VoiceOver says whether it's on.
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// The tint names Focus uses, as SwiftUI colors.
    static let tints: [String: Color] = [
        "systemRedColor": .red,  // Red.
        "systemOrangeColor": .orange,  // Orange.
        "systemYellowColor": .yellow,  // Yellow.
        "systemGreenColor": .green,  // Green.
        "systemMintColor": .mint,  // Mint.
        "systemTealColor": .teal,  // Teal.
        "systemCyanColor": .cyan,  // Cyan.
        "systemBlueColor": .blue,  // Blue.
        "systemPurpleColor": .purple,  // Purple.
        "systemPinkColor": .pink,  // Pink.
        "systemBrownColor": .brown,  // Brown.
        "systemGrayColor": .gray,  // Gray.
    ]

    /// A system color name as a color (indigo, Do Not Disturb's, when unknown).
    /// - Parameter name: e.g. "systemPurpleColor".
    static func color(_ name: String?) -> Color {
        // Look it up.
        name.flatMap { tints[$0] } ?? .indigo
    }
}
