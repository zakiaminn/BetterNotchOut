// NotchKit provides the settings rows.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

extension FaceUnlockFeature {
    /// The feature's page in Settings.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // The way onto the lock screen.
        let screenLock = context.island.screenLock
        // The page's sections.
        let setup = String(localized: "Your face", bundle: .module)
        // How it looks.
        let looking = String(localized: "Recognizing you", bundle: .module)
        // Everything else off.
        let only = String(localized: "Saving power", bundle: .module)
        // The rows' titles.
        let strictness = String(localized: "Strictness", bundle: .module)
        // Which one.
        let camera = String(localized: "Camera", bundle: .module)
        // When the display wakes.
        let wake = String(localized: "Look when the display wakes up", bundle: .module)
        // After a key.
        let key = String(localized: "Look after a single key press", bundle: .module)
        // How often.
        let days = String(localized: "Ask for Touch ID", bundle: .module)
        // In the dark.
        let light = String(localized: "Light up my face in the dark", bundle: .module)
        // Nothing else.
        let onlyThis = String(localized: "Face Unlock only", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "person.fill.viewfinder",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // The limit, always there.
                SettingsRow(id: "warning", title: displayName, section: nil, keywords: ["security", "photo"]) {
                    // In words.
                    Label {
                        // The same as at setup.
                        Text(
                            "A convenience, not security. Your Mac's camera can't see depth, so a good photo or video of you might pass, and a close relative might too. macOS still asks for your password after a restart.",
                            bundle: .module)
                    } icon: {
                        // A warning.
                        Image(systemName: "exclamationmark.shield").foregroundStyle(.orange)
                    }
                },
                // Whether this macOS lets us.
                SettingsRow(id: "space", title: displayName, section: nil, keywords: ["macOS"]) {
                    // The island on the lock screen.
                    LockSpaceStatusRow(screenLock: screenLock)
                },
                // Setting it up, and removing it.
                SettingsRow(
                    id: "setup", title: setup, section: setup,
                    keywords: ["set up", "scan", "password", "remove", "touch id"]
                ) { FaceUnlockSetupRow() },
                // How often Touch ID.
                SettingsRow(id: "days", title: days, section: setup, keywords: ["touch id", "days"]) {
                    // A few choices.
                    ChoicePickerRow(
                        settings: settings, key: FaceUnlockSettings.authorizationDays, title: days,
                        detail: String(
                            localized:
                                "And after each start of BetterNotchOut. Without it, Face Unlock doesn't unlock anything.",
                            bundle: .module),
                        choices: AuthorizationWindow.choices.map { days in
                            // One day, or several.
                            SettingChoice(
                                days,
                                days == 1
                                    ? String(localized: "Every day", bundle: .module)
                                    : String(localized: "Every \(days) days", bundle: .module))
                        })
                },
                // How sure.
                SettingsRow(id: "strictness", title: strictness, section: looking, keywords: ["match", "sure"]) {
                    // From loose to strict.
                    NumberSliderRow(
                        settings: settings, key: FaceUnlockSettings.strictness, title: strictness, range: 0...1,
                        step: 0.1
                    ) { $0.formatted(.percent.precision(.fractionLength(0))) }
                },
                // Which camera.
                SettingsRow(id: "camera", title: camera, section: looking, keywords: ["usb", "webcam"]) {
                    // The ones there are.
                    FaceCameraRow(settings: settings, title: camera)
                },
                // On wake.
                SettingsRow(id: "wake", title: wake, section: looking, keywords: ["display", "lid"]) {
                    // A switch.
                    SettingToggleRow(settings: settings, key: FaceUnlockSettings.scansOnWake, title: wake)
                },
                // After a key.
                SettingsRow(id: "key", title: key, section: looking, keywords: ["space", "shift", "key"]) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: FaceUnlockSettings.scansOnKey, title: key,
                        detail: String(
                            localized:
                                "Press Space or Shift once on the lock screen. If you go on typing, Face Unlock stays out of the way.",
                            bundle: .module))
                },
                // In the dark.
                SettingsRow(id: "light", title: light, section: looking, keywords: ["dark", "screen"]) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: FaceUnlockSettings.screenLight, title: light,
                        detail: String(
                            localized: "The edges of the screen turn bright while the camera looks.", bundle: .module))
                },
                // Everything else off.
                SettingsRow(id: "only", title: onlyThis, section: only, keywords: ["battery", "power"]) {
                    // A switch of its own: it stores this feature's name.
                    OnlyFaceUnlockRow(settings: settings, title: onlyThis)
                },
            ] + context.permissionRows([.camera, .accessibility], section: setup))
    }
}

/// What Face Unlock can do right now, with the buttons that go with it.
private struct FaceUnlockSetupRow: View {
    /// Whether the next click on Remove removes.
    @State private var isRemoving = false

    /// The state and the buttons.
    var body: some View {
        // Only while it runs.
        if let feature = FaceUnlockFeature.running {
            // What it can do.
            let state = feature.model.state
            // The buttons next to the words.
            LabeledContent {
                // What's missing comes first.
                switch state {
                // Everything.
                case .notSetUp: Button(String(localized: "Set Up…", bundle: .module)) { feature.openSetup(.everything) }
                // Touch ID.
                case .needsConfirmation:
                    // Asks.
                    Button(String(localized: "Confirm…", bundle: .module)) { Task { await feature.confirm() } }
                // The password.
                case .needsPassword:
                    // The setup, only for this.
                    Button(String(localized: "New Password…", bundle: .module)) { feature.openSetup(.password) }
                // The face.
                case .needsFace:
                    // The setup, only for this.
                    Button(String(localized: "Scan Again…", bundle: .module)) { feature.openSetup(.face) }
                // Nothing, or something the rows below ask for.
                case .needsPermission, .ready: EmptyView()
                }
                // Changing it.
                if state != .notSetUp, state != .needsFace {
                    // Another scan.
                    Button(String(localized: "Scan Again…", bundle: .module)) { feature.openSetup(.face) }
                }
                // Something is stored.
                if state != .notSetUp || feature.model.hasLeftovers {
                    // Away with it.
                    Button(
                        isRemoving
                            ? String(localized: "Click again to remove", bundle: .module)
                            : String(localized: "Remove…", bundle: .module), role: .destructive
                    ) {
                        // The second click.
                        if isRemoving { Task { await feature.remove() } }
                        // The first one only arms it.
                        isRemoving.toggle()
                    }
                }
            } label: {
                // In a few words.
                Text(verbatim: Self.title(for: state))
                // In more.
                Text(verbatim: Self.detail(for: state))
            }
            // What was granted or closed meanwhile.
            .task {
                // The state.
                feature.updateState()
                // And what an earlier setup may have left.
                await feature.lookForLeftovers()
            }
        } else {
            // It has to run to be set up.
            Text("Turn on Face Unlock to set it up.", bundle: .module).foregroundStyle(.secondary)
        }
    }

    /// The state in a few words.
    /// - Parameter state: The state.
    static func title(for state: FaceUnlockState) -> String {
        // One each.
        switch state {
        // Nothing stored.
        case .notSetUp: String(localized: "Not set up", bundle: .module)
        // Touch ID.
        case .needsConfirmation: String(localized: "Waiting for Touch ID", bundle: .module)
        // The password.
        case .needsPassword: String(localized: "Your password seems to have changed", bundle: .module)
        // The face.
        case .needsFace: String(localized: "Your face has to be scanned again", bundle: .module)
        // Permissions.
        case .needsPermission: String(localized: "Waiting for a permission", bundle: .module)
        // Fine.
        case .ready: String(localized: "Ready", bundle: .module)
        }
    }

    /// The state in more words.
    /// - Parameter state: The state.
    static func detail(for state: FaceUnlockState) -> String {
        // One each.
        switch state {
        // Nothing stored.
        case .notSetUp:
            String(localized: "You'll need your Mac's password, a camera and a minute.", bundle: .module)
        // Touch ID.
        case .needsConfirmation:
            String(localized: "Confirm that it's you, and Face Unlock works at the next lock.", bundle: .module)
        // The password.
        case .needsPassword:
            String(
                localized: "The stored one didn't unlock your Mac, so it isn't typed any more.", bundle: .module)
        // The face.
        case .needsFace:
            String(localized: "The stored one is gone or doesn't fit this version of macOS.", bundle: .module)
        // Permissions.
        case .needsPermission:
            String(localized: "Face Unlock needs the camera and Accessibility.", bundle: .module)
        // Fine.
        case .ready:
            String(localized: "Your password and your face are in the Keychain of this Mac.", bundle: .module)
        }
    }
}

/// The camera to use, out of the ones there are.
private struct FaceCameraRow: View {
    /// The settings.
    let settings: SettingsStore
    /// The row's title.
    let title: String
    /// The cameras, once they're known.
    @State private var choices: [FaceCameraChoice] = []

    /// A menu.
    var body: some View {
        // The best one, then each.
        ChoicePickerRow(
            settings: settings, key: FaceUnlockSettings.camera, title: title,
            detail: String(
                localized: "Automatic uses the Mac's own camera, or a USB camera while the lid is closed.",
                bundle: .module),
            choices: [SettingChoice("", String(localized: "Automatic", bundle: .module))]
                + choices.map { SettingChoice($0.id, $0.name) } + missing
        )
        // Looked up when somebody looks. This doesn't turn a camera on.
        .onAppear { choices = SystemFaceCamera().choices() }
    }

    /// The chosen camera while it isn't plugged in, so the menu isn't empty.
    private var missing: [SettingChoice<String>] {
        // What's stored.
        let id = settings[FaceUnlockSettings.camera]
        // It's there, or none was chosen.
        guard !id.isEmpty, !choices.contains(where: { $0.id == id }) else { return [] }
        // By no name.
        return [SettingChoice(id, String(localized: "A camera that isn't connected", bundle: .module))]
    }
}

/// Turns every other feature off, or back on.
private struct OnlyFaceUnlockRow: View {
    /// The settings.
    let settings: SettingsStore
    /// The row's title.
    let title: String

    /// A switch.
    var body: some View {
        // It stores which feature is the only one.
        Toggle(
            isOn: Binding(
                get: { OnlyFeature.id(in: settings) == FaceUnlockFeature.id },
                set: { isOn in
                    // This one, or none.
                    if isOn {
                        // Everything else stops.
                        settings[OnlyFeature.key] = FaceUnlockFeature.id.rawValue
                    } else {
                        // Everything comes back.
                        settings.reset(OnlyFeature.key)
                    }
                })
        ) {
            // What it does.
            Text(verbatim: title)
            // In more words.
            Text(
                "Hides the island and stops every other feature until you turn this off. Their settings stay.",
                bundle: .module)
        }
        // It has to be on itself.
        .disabled(!settings[SettingKey<Bool>("feature.\(FaceUnlockFeature.id.rawValue).enabled", default: false)])
    }
}
