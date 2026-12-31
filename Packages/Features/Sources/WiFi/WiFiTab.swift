// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the connection's details.
import SystemBridge

/// The Wi-Fi tab: the connection beside its password.
struct WiFiTab: View {
    /// What to show.
    let model: WiFiModel
    /// Reads the connection again.
    let onUpdate: @MainActor () async -> Void
    /// Asks for the password.
    let onReveal: @MainActor () -> Void
    /// Takes the password away.
    let onHide: @MainActor () -> Void
    /// The tab went away.
    let onClose: @MainActor () -> Void
    /// Copies the password.
    let onCopy: @MainActor (String) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The details, or a note without a connection.
    var body: some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 8) {
            // Connected.
            if let details = model.details {
                // The network.
                header(details)
                // Two columns.
                HStack(alignment: .top, spacing: 18) {
                    // The radio.
                    VStack(spacing: 4) {
                        // How strong.
                        IslandValueRow(
                            String(localized: "Signal", bundle: .texts), value: "\(details.signal) dBm")
                        // How loud everything else is.
                        IslandValueRow(String(localized: "Noise", bundle: .texts), value: "\(details.noise) dBm")
                        // The difference is what counts.
                        IslandValueRow(
                            String(localized: "Signal over noise", bundle: .texts), value: "\(details.margin) dB")
                    }
                    // The channel.
                    VStack(spacing: 4) {
                        // Band, channel and width.
                        IslandValueRow(String(localized: "Channel", bundle: .texts), value: Self.channel(details))
                        // How fast.
                        IslandValueRow(
                            String(localized: "Link speed", bundle: .texts), value: Self.speed(details.rate))
                        // Which Wi-Fi.
                        if let generation = details.generation {
                            // As on the box.
                            IslandValueRow(String(localized: "Standard", bundle: .texts), value: generation)
                        }
                    }
                }
                // The password.
                password(of: details)
            } else if model.wasRead {
                // Off or not connected.
                IslandNote(Text("This Mac isn't connected to Wi-Fi.", bundle: .texts))
            }
        }
        // As every tab.
        .islandTabLayout()
        // Live while it's open.
        .whileVisible(every: .seconds(2)) { await onUpdate() }
        // A password never outlives the tab.
        .onDisappear { onClose() }
    }

    /// The network's name and bars.
    /// - Parameter details: The connection.
    private func header(_ details: WiFiDetails) -> some View {
        // Side by side.
        HStack(spacing: 8) {
            // As full as the signal.
            Image(systemName: "wifi", variableValue: Double(details.bars) / 4)
            // The name, when macOS gives it.
            Text(details.name ?? String(localized: "Wi-Fi", bundle: .texts)).lineLimit(1)
        }
        // A heading.
        .font(theme.font(.header))
        // Bright.
        .foregroundStyle(theme.primary)
        // Read together.
        .accessibilityElement(children: .combine)
    }

    /// The password, the button that asks for it, or why it can't be shown.
    /// - Parameter details: The connection.
    @ViewBuilder private func password(of details: WiFiDetails) -> some View {
        // macOS hides the name without Location, and the password is saved under the name.
        if details.name == nil {
            // Where to allow it.
            IslandNote(
                Text(
                    "Click to allow Location in Settings, to see the network's name and look up its password.",
                    bundle: .texts)
            )
            // There.
            .opensSettings(at: WiFiFeature.settingsPlace("permission.location"))
        } else {
            // One line.
            HStack(spacing: 8) {
                // By state.
                switch model.password {
                // Not asked for.
                case .hidden:
                    // macOS asks the user next.
                    Button(String(localized: "Show Password…", bundle: .texts)) { onReveal() }
                // macOS is asking.
                case .asking:
                    // A moment.
                    IslandNote(Text("Waiting for macOS…", bundle: .texts))
                // There it is.
                case .shown(let password):
                    // Every character tells.
                    Text(verbatim: password).font(theme.font(.body).monospaced()).foregroundStyle(theme.primary)
                        // Can be selected.
                        .textSelection(.enabled).lineLimit(1)
                    // To share it.
                    Button(String(localized: "Copy", bundle: .texts)) { onCopy(password) }
                    // Away again.
                    Button(String(localized: "Hide", bundle: .texts)) { onHide() }
                // It can't be shown.
                case .failed(let error):
                    // Why.
                    IslandNote(Text(Self.text(for: error)))
                    // Once more.
                    Button(String(localized: "Try Again", bundle: .texts)) { onReveal() }
                }
            }
            // Pills.
            .buttonStyle(IslandPillButtonStyle())
        }
    }

    /// Band, channel and width as one text: "5 GHz · 44 · 80 MHz".
    /// - Parameter details: The connection.
    static func channel(_ details: WiFiDetails) -> String {
        // What's known.
        let parts = [
            details.band, details.channel.map { String($0) }, details.width.map { "\($0) MHz" },
        ].compactMap { $0 }
        // A dash when nothing is.
        return parts.isEmpty ? "–" : parts.joined(separator: " · ")
    }

    /// A link speed: "866 Mbps".
    /// - Parameter megabits: Megabits each second.
    static func speed(_ megabits: Double) -> String {
        // Whole megabits.
        String(localized: "\(Int(megabits.rounded())) Mbps", bundle: .texts)
    }

    /// Why a password can't be shown.
    /// - Parameter error: The reason.
    static func text(for error: WiFiPasswordError) -> String {
        // One sentence each.
        switch error {
        // Never saved, or saved by a company profile.
        case .notFound: String(localized: "This Mac has no saved password for this network.", bundle: .texts)
        // The user closed the prompt.
        case .refused: String(localized: "macOS wasn't allowed to show it.", bundle: .texts)
        }
    }
}
