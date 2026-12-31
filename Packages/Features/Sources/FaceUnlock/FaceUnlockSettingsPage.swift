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
        let setup = String(localized: "Your face", bundle: .texts)
        // How it looks.
        let looking = String(localized: "Recognizing you", bundle: .texts)
        // Everything else off.
        let only = String(localized: "Saving power", bundle: .texts)
        // The rows' titles.
        let strictness = String(localized: "Strictness", bundle: .texts)
        // Which one.
        let camera = String(localized: "Camera", bundle: .texts)
        // When the display wakes.
        let wake = String(localized: "Look when the display wakes up", bundle: .texts)
        // After a key.
        let key = String(localized: "Look after a single key press", bundle: .texts)
        // How often.
        let days = String(localized: "Ask for Touch ID", bundle: .texts)
        // In the dark.
        let light = String(localized: "Light up my face in the dark", bundle: .texts)
        // Nothing else.
        let onlyThis = String(localized: "Face Unlock only", bundle: .texts)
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
                            bundle: .texts)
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
                ) { FaceUnlockSetupRow(context: context) },
                // How often Touch ID.
                SettingsRow(id: "days", title: days, section: setup, keywords: ["touch id", "days"]) {
                    // A few choices.
                    ChoicePickerRow(
                        settings: settings, key: FaceUnlockSettings.authorizationDays, title: days,
                        detail: String(
                            localized:
                                "And after each start of BetterNotchOut. Without it, Face Unlock doesn't unlock anything.",
                            bundle: .texts),
                        choices: AuthorizationWindow.choices.map { days in
                            // One day, or several.
                            SettingChoice(
                                days,
                                days == 1
                                    ? String(localized: "Every day", bundle: .texts)
                                    : String(localized: "Every \(days) days", bundle: .texts))
                        })
                },
            ]
                // What it has to be allowed, under the same heading.
                + context.permissionRows([.camera, .accessibility], section: setup) + [
                    // How sure.
                    SettingsRow(id: "strictness", title: strictness, section: looking, keywords: ["match", "sure"]) {
                        // From loose to strict.
                        NumberSliderRow(
                            settings: settings, key: FaceUnlockSettings.strictness, title: strictness, range: 0...1,
                            step: 0.1
                        ) { $0.formatted(.percent.precision(.fractionLength(0))) }
                    },
                    // Which camera.
                    SettingsRow(
                        id: "camera", title: camera, section: looking, keywords: ["usb", "webcam"], isMore: true
                    ) {
                        // The ones there are.
                        FaceCameraRow(settings: settings, title: camera)
                    },
                    // On wake.
                    SettingsRow(id: "wake", title: wake, section: looking, keywords: ["display", "lid"], isMore: true) {
                        // A switch.
                        SettingToggleRow(settings: settings, key: FaceUnlockSettings.scansOnWake, title: wake)
                    },
                    // After a key.
                    SettingsRow(
                        id: "key", title: key, section: looking, keywords: ["space", "shift", "key"], isMore: true
                    ) {
                        // A switch.
                        SettingToggleRow(
                            settings: settings, key: FaceUnlockSettings.scansOnKey, title: key,
                            detail: String(
                                localized:
                                    "Press Space or Shift once on the lock screen. If you go on typing, Face Unlock stays out of the way.",
                                bundle: .texts))
                    },
                    // In the dark.
                    SettingsRow(
                        id: "light", title: light, section: looking, keywords: ["dark", "screen"], isMore: true
                    ) {
                        // A switch.
                        SettingToggleRow(
                            settings: settings, key: FaceUnlockSettings.screenLight, title: light,
                            detail: String(
                                localized: "The edges of the screen turn bright while the camera looks.",
                                bundle: .texts))
                    },
                    // Everything else off.
                    SettingsRow(
                        id: "only", title: onlyThis, section: only, keywords: ["battery", "power"], isMore: true
                    ) {
                        // A switch of its own: it stores this feature's name.
                        OnlyFaceUnlockRow(settings: settings, title: onlyThis)
                    },
                ])
    }
}

/// What Face Unlock can do right now, with the buttons that go with it.
private struct FaceUnlockSetupRow: View {
    /// Knows whether the feature runs, and the settings.
    let context: FeatureSettingsContext

    /// The state and the buttons.
    var body: some View {
        // Only while it runs. It starts by itself once both permissions are there, even with this page open.
        if let feature = context.running as? FaceUnlockFeature {
            // What it can do.
            let state = feature.model.state
            // The buttons next to the words.
            LabeledContent {
                // In one line.
                HStack {
                    // What's missing comes first.
                    switch state {
                    // Everything.
                    case .notSetUp, .needsSetup:
                        // The whole setup, where it's possible.
                        Button(String(localized: "Set Up…", bundle: .texts)) { feature.openSetup(.everything) }
                            .disabled(!feature.model.isSupported)
                    // Touch ID.
                    case .needsConfirmation:
                        // Asks.
                        Button(String(localized: "Confirm…", bundle: .texts)) { Task { await feature.confirm() } }
                        // Changing it.
                        scanAgain(feature)
                    // The password.
                    case .needsPassword:
                        // The setup, without the beginning.
                        Button(String(localized: "New Password…", bundle: .texts)) { feature.openSetup(.password) }
                        // Changing the face.
                        scanAgain(feature)
                    // The face, or whoever wants to change it.
                    case .needsFace, .needsPermission, .ready: scanAgain(feature)
                    // Nothing helps.
                    case .unsupported: EmptyView()
                    }
                    // Something is stored.
                    if state != .notSetUp || feature.model.hasLeftovers {
                        // Away with it.
                        RemoveFaceButton { await feature.remove() }
                    }
                }
                // Never cut off; the words wrap instead.
                .fixedSize()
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
            // It has to run to be set up, but not to be removed.
            FaceUnlockStoredRow(settings: context.settings)
        }
    }

    /// Opens the setup for a new scan.
    /// - Parameter feature: The feature.
    private func scanAgain(_ feature: FaceUnlockFeature) -> some View {
        // Only the face.
        Button(String(localized: "Scan Again…", bundle: .texts)) { feature.openSetup(.face) }
    }

    /// The state in a few words.
    /// - Parameter state: The state.
    static func title(for state: FaceUnlockState) -> String {
        // One each.
        switch state {
        // Nothing stored.
        case .notSetUp: String(localized: "Not set up", bundle: .texts)
        // Touch ID.
        case .needsConfirmation: String(localized: "Waiting for Touch ID", bundle: .texts)
        // The chip or Vision.
        case .unsupported: String(localized: "Not possible on this Mac", bundle: .texts)
        // Everything.
        case .needsSetup: String(localized: "It has to be set up again", bundle: .texts)
        // The password.
        case .needsPassword: String(localized: "Your password has to be checked again", bundle: .texts)
        // The face.
        case .needsFace: String(localized: "Your face has to be scanned again", bundle: .texts)
        // Permissions.
        case .needsPermission: String(localized: "Waiting for a permission", bundle: .texts)
        // Fine.
        case .ready: String(localized: "Ready", bundle: .texts)
        }
    }

    /// The state in more words.
    /// - Parameter state: The state.
    static func detail(for state: FaceUnlockState) -> String {
        // One each.
        switch state {
        // Nothing stored.
        case .notSetUp:
            String(localized: "You'll need your Mac's password, a camera and a minute.", bundle: .texts)
        // Touch ID.
        case .needsConfirmation:
            String(localized: "Confirm that it's you, and Face Unlock works at the next lock.", bundle: .texts)
        // The chip or Vision.
        case .unsupported:
            String(
                localized: "Face Unlock needs a Mac with a Secure Enclave and a macOS that can tell faces apart.",
                bundle: .texts)
        // Everything.
        case .needsSetup:
            String(localized: "What's stored in the Keychain can't be read, or something changed it.", bundle: .texts)
        // The password.
        case .needsPassword:
            String(
                localized:
                    "Face Unlock couldn't tell whether the stored one still works, so it isn't typed any more. Your face is scanned again as well.",
                bundle: .texts)
        // The face.
        case .needsFace:
            String(localized: "This version of macOS describes faces in another way.", bundle: .texts)
        // Permissions.
        case .needsPermission:
            String(localized: "Face Unlock needs the camera and Accessibility.", bundle: .texts)
        // Fine.
        case .ready:
            String(
                localized: "Your password and your face are in the Keychain, and only this Mac can read them.",
                bundle: .texts)
        }
    }
}

/// Removes what's stored, after a second click.
private struct RemoveFaceButton: View {
    /// Removes it.
    let remove: @MainActor () async -> Void
    /// Whether the next click removes.
    @State private var isRemoving = false

    /// A button that asks by changing its title.
    var body: some View {
        // Red.
        Button(
            isRemoving
                ? String(localized: "Click again to remove", bundle: .texts)
                : String(localized: "Remove…", bundle: .texts), role: .destructive
        ) {
            // The second click.
            if isRemoving { Task { await remove() } }
            // The first one only arms it.
            isRemoving.toggle()
        }
    }
}

/// What's shown while Face Unlock is off, or while a permission is missing: whether the password and the face
/// are still stored, and a way to get rid of them.
private struct FaceUnlockStoredRow: View {
    /// The settings.
    let settings: SettingsStore
    /// Whether something is stored.
    @State private var hasItems = false

    /// The words, and a button if there's something to remove.
    var body: some View {
        // The button next to the words.
        LabeledContent {
            // Only for something.
            if hasItems {
                // Away with it.
                RemoveFaceButton {
                    // The same place as always.
                    let isGone = await FaceUnlockFeature.removeStored(from: KeychainVault(), settings: settings)
                    // Nothing there, or still something.
                    hasItems = !isGone
                }
            }
        } label: {
            // How to go on.
            Text("Turn on Face Unlock and allow both permissions to use it.", bundle: .texts)
            // What's still there.
            if hasItems {
                // Said plainly.
                Text("Your password and your face are still stored in the Keychain.", bundle: .texts)
            }
        }
        // Looked up when somebody looks. Nothing is read.
        .task { hasItems = await Task.detached { KeychainVault().hasItems() }.value }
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
                localized:
                    "For scanning your face. The lock screen uses the same one, or the Mac's own. To use another USB camera there, scan your face again with it.",
                bundle: .texts),
            choices: [SettingChoice("", String(localized: "Automatic", bundle: .texts))]
                + choices.map { SettingChoice($0.id.device, $0.name) } + missing
        )
        // Looked up when somebody looks. This doesn't turn a camera on.
        .onAppear { choices = SystemFaceCamera().choices() }
    }

    /// The chosen camera while it isn't plugged in, so the menu isn't empty.
    private var missing: [SettingChoice<String>] {
        // What's stored.
        let id = settings[FaceUnlockSettings.camera]
        // It's there, or none was chosen.
        guard !id.isEmpty, !choices.contains(where: { $0.id.device == id }) else { return [] }
        // By no name.
        return [SettingChoice(id, String(localized: "A camera that isn't connected", bundle: .texts))]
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
                bundle: .texts)
        }
        // It has to be on itself.
        .disabled(!settings[SettingKey<Bool>("feature.\(FaceUnlockFeature.id.rawValue).enabled", default: false)])
    }
}
