// SwiftUI provides the view types.
import SwiftUI

/// A toggle with a one-line explanation under its label.
public struct SettingToggleRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The Bool setting it edits.
    let key: SettingKey<Bool>
    /// The label.
    let title: String
    /// The explanation, or nil.
    let detail: String?

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The Bool setting.
    ///   - title: The label.
    ///   - detail: An optional explanation.
    public init(settings: SettingsStore, key: SettingKey<Bool>, title: String, detail: String? = nil) {
        // Store the store.
        self.settings = settings
        // Store the key.
        self.key = key
        // Store the label.
        self.title = title
        // Store the explanation.
        self.detail = detail
    }

    /// A switch-style toggle.
    public var body: some View {
        // Bound straight to the store.
        Toggle(isOn: settings.binding(key)) {
            // Label.
            Text(title)
            // Explanation, shown smaller by the form.
            if let detail {
                // The second line.
                Text(detail)
            }
        }
    }
}

/// A slider for a number of seconds, with the value shown beside it.
public struct SecondsSliderRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The Double setting it edits, in seconds.
    let key: SettingKey<Double>
    /// The label.
    let title: String
    /// The allowed range.
    let range: ClosedRange<Double>

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The Double setting, in seconds.
    ///   - title: The label.
    ///   - range: The allowed range.
    public init(settings: SettingsStore, key: SettingKey<Double>, title: String, range: ClosedRange<Double>) {
        // Store the store.
        self.settings = settings
        // Store the key.
        self.key = key
        // Store the label.
        self.title = title
        // Store the range.
        self.range = range
    }

    /// Label, slider and value.
    public var body: some View {
        // The current value.
        let value = settings[key]
        // Label on the left, control on the right.
        LabeledContent {
            // Slider plus readout.
            HStack {
                // Steps of 0.05 s.
                Slider(value: settings.binding(key), in: range, step: 0.05)
                    // A fixed width keeps rows aligned.
                    .frame(width: 180)
                // The value, e.g. "0.25 s".
                Text(Duration.seconds(value), format: .units(width: .narrow, fractionalPart: .show(length: 2)))
                    // Digits don't jiggle while dragging.
                    .monospacedDigit()
                    // Dimmed.
                    .foregroundStyle(.secondary)
                    // Room for "1.50 s".
                    .frame(width: 52, alignment: .trailing)
            }
        } label: {
            // The label.
            Text(title)
        }
    }
}

/// A picker of timeouts in seconds, where 0 reads "Never".
public struct TimeoutPickerRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The Double setting it edits, in seconds.
    let key: SettingKey<Double>
    /// The label.
    let title: String
    /// The choices, in seconds.
    let choices: [Double]

    /// Creates the row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The Double setting, in seconds.
    ///   - title: The label.
    ///   - choices: The choices, in seconds (0 = never).
    public init(settings: SettingsStore, key: SettingKey<Double>, title: String, choices: [Double]) {
        // Store the store.
        self.settings = settings
        // Store the key.
        self.key = key
        // Store the label.
        self.title = title
        // Store the choices.
        self.choices = choices
    }

    /// A menu-style picker.
    public var body: some View {
        // Bound straight to the store.
        Picker(selection: settings.binding(key)) {
            // One item per choice.
            ForEach(choices, id: \.self) { seconds in
                // Zero means never.
                if seconds == 0 {
                    // "Never".
                    Text("Never", bundle: .module).tag(seconds)
                } else {
                    // e.g. "8 seconds".
                    Text(Duration.seconds(seconds), format: .units(allowed: [.seconds, .minutes], width: .wide))
                        // Selection value.
                        .tag(seconds)
                }
            }
        } label: {
            // The label.
            Text(title)
        }
    }
}

/// A feature's on/off switch with its summary and status.
struct FeatureToggleRow: View {
    /// The feature.
    let type: any Feature.Type
    /// Starts and stops it.
    let registry: FeatureRegistry

    /// Toggle plus status.
    var body: some View {
        // Read the switch through the registry, write through it so the feature starts or stops.
        Toggle(
            isOn: Binding(
                get: { registry.isEnabled(type) },
                set: { enabled in
                    // Starting and stopping are async.
                    Task { await registry.setEnabled(enabled, for: type) }
                })
        ) {
            // The feature's name.
            Text(type.displayName)
            // Its summary and, when relevant, its status.
            if let detail = detailText {
                // The second line.
                Text(detail)
            }
        }
    }

    /// The summary, followed by a status note when the feature is waiting or failed.
    private var detailText: String? {
        // Start with the summary.
        var parts: [String] = type.summary.isEmpty ? [] : [type.summary]
        // Add a status note.
        switch registry.status(of: type.id) {
        case .needsPermission(let missing):
            // The missing permissions, as System Settings calls them.
            let names = missing.map { registry.name(of: $0) }.formatted(.list(type: .and))
            // What it waits for.
            parts.append(String(localized: "Waiting for permission: \(names)", bundle: .module))
        case .failed(let message):
            // Show the error.
            parts.append(String(localized: "Couldn't start: \(message)", bundle: .module))
        default:
            // Nothing to add.
            break
        }
        // Nil when there's nothing to say.
        return parts.isEmpty ? nil : parts.joined(separator: " — ")
    }
}

/// One permission: its state, why it's needed and what to do about it (APP-02).
struct PermissionRow: View {
    /// The permission.
    let descriptor: PermissionDescriptor
    /// Live states and actions.
    let center: PermissionsCenter
    /// The names of the features that can't run without it; empty where the page says so already.
    var neededBy: [String] = []

    /// Title, badge, reason, buttons and the steps.
    var body: some View {
        // The live state.
        let state = center.state(of: descriptor.permission)
        // A small column.
        VStack(alignment: .leading, spacing: 8) {
            // Title and badge.
            HStack {
                // The permission's name.
                Text(descriptor.title)
                    // Emphasized.
                    .fontWeight(.semibold)
                // Push the badge right.
                Spacer()
                // Allowed / not allowed / checking.
                PermissionBadge(state: state)
            }
            // Why the app asks.
            Text(descriptor.reason)
                // Smaller.
                .font(.callout)
                // Dimmed.
                .foregroundStyle(.secondary)
                // Wrap freely.
                .fixedSize(horizontal: false, vertical: true)
            // Which features wait for it.
            if !neededBy.isEmpty {
                // By name.
                Text("Needed by: \(neededBy.formatted(.list(type: .and)))", bundle: .module)
                    // Smaller.
                    .font(.callout)
                    // Dimmed.
                    .foregroundStyle(.secondary)
                    // Wrap freely.
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Actions.
            HStack {
                // Not allowed yet: offer macOS's own prompt, which Full Disk Access doesn't have.
                if state != .granted, descriptor.permission != .fullDiskAccess {
                    // Shows the system prompt.
                    Button {
                        // Ask macOS.
                        Task { await center.request(descriptor.permission) }
                    } label: {
                        // Label.
                        Text("Ask macOS", bundle: .module)
                    }
                }
                // Always offer the pane, so the user can also turn it off.
                Button {
                    // Deep-link to Privacy & Security.
                    center.openSystemSettings(for: descriptor.permission)
                } label: {
                    // Label.
                    Text("Open System Settings", bundle: .module)
                }
                // Some grants only apply after a relaunch.
                if descriptor.suggestsRestartAfterGrant {
                    // Relaunches the app.
                    Button {
                        // Quit and reopen.
                        AppLifecycle.restart()
                    } label: {
                        // Label.
                        Text("Restart App", bundle: .module)
                    }
                }
            }
            // What to do in System Settings, while it's missing.
            if state != .granted { PermissionStepsView(guide: PermissionGuide(descriptor)) }
        }
        // Breathing room inside the form row.
        .padding(.vertical, 4)
    }
}

/// A colored state label for a permission.
struct PermissionBadge: View {
    /// The state to show.
    let state: PermissionState

    /// Icon plus word.
    var body: some View {
        // Pick wording, symbol and color per state.
        switch state {
        case .granted:
            // Allowed.
            Label {
                Text("Allowed", bundle: .module)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            // Green.
            .foregroundStyle(.green)
        case .denied:
            // Not allowed.
            Label {
                Text("Not allowed", bundle: .module)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            // Orange.
            .foregroundStyle(.orange)
        case .unknown:
            // Still checking.
            Label {
                Text("Checking…", bundle: .module)
            } icon: {
                Image(systemName: "clock")
            }
            // Dimmed.
            .foregroundStyle(.secondary)
        }
    }
}

/// The open-at-login switch, plus approval and error notes.
struct LoginItemRow: View {
    /// The login item.
    let loginItem: LoginItemController

    /// Toggle plus notes.
    var body: some View {
        // Read from macOS, write through SMAppService.
        Toggle(
            isOn: Binding(
                get: { loginItem.isEnabled || loginItem.needsApproval },
                set: { enabled in
                    // A closure, not a method reference: Swift 6.3 crashes on the latter here.
                    loginItem.setEnabled(enabled)
                })
        ) {
            // Label.
            Text("Open at login", bundle: .module)
            // Explanation or problem.
            if loginItem.needsApproval {
                // macOS is waiting for the user.
                Text("macOS needs your approval in System Settings → General → Login Items.", bundle: .module)
            } else if let error = loginItem.lastError {
                // Show the error.
                Text(error)
            }
        }
        // When approval is pending, offer the pane.
        if loginItem.needsApproval {
            // Deep link.
            Button {
                // Open Login Items.
                loginItem.openSystemSettings()
            } label: {
                // Label.
                Text("Open Login Items", bundle: .module)
            }
        }
    }
}
