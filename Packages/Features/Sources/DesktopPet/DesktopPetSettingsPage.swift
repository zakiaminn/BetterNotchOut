// NotchKit provides the settings rows.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

extension DesktopPetFeature {
    /// The feature's page in Settings.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "pawprint",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + petRows(context.settings) + lifeRows(context.settings) + dataRows())
    }

    /// Which pet it is, and where.
    /// - Parameter settings: The settings.
    private static func petRows(_ settings: SettingsStore) -> [SettingsRow] {
        // The section.
        let section = String(localized: "Your Pet", bundle: .texts)
        // Which one.
        let who = String(localized: "Pet", bundle: .texts)
        // Out or not.
        let out = String(localized: "Let it out on the screen", bundle: .texts)
        // How large.
        let size = String(localized: "Size", bundle: .texts)
        // How deep.
        let behind = String(localized: "Keep it behind windows", bundle: .texts)
        // All of them.
        return [
            // Kind, name and coat.
            SettingsRow(
                id: "pet", title: who, section: section,
                keywords: ["cat", "dog", "fox", "frog", "owl", "name", "coat", "color"]
            ) { PetSettingsRow() },
            // Out or at home.
            SettingsRow(id: "out", title: out, section: section, keywords: ["hide", "show"]) {
                // A switch.
                SettingToggleRow(
                    settings: settings, key: PetSettings.isOut, title: out,
                    detail: String(localized: "At home it's in its room, in the Pet tab.", bundle: .texts))
            },
            // How large.
            SettingsRow(id: "size", title: size, section: section, keywords: ["small", "large"]) {
                // Three choices.
                ChoicePickerRow(
                    settings: settings, key: PetSettings.size, title: size, detail: nil,
                    choices: [
                        SettingChoice(.small, String(localized: "Small", bundle: .texts)),
                        SettingChoice(.medium, String(localized: "Medium", bundle: .texts)),
                        SettingChoice(.large, String(localized: "Large", bundle: .texts)),
                    ], segmented: true)
            },
            // How deep.
            SettingsRow(id: "behind", title: behind, section: section, keywords: ["desktop", "front"], isMore: true) {
                // A switch.
                SettingToggleRow(
                    settings: settings, key: PetSettings.isBehind, title: behind,
                    detail: String(localized: "It then lives on the desktop, like the widgets.", bundle: .texts))
            },
        ]
    }

    /// What it does.
    /// - Parameter settings: The settings.
    private static func lifeRows(_ settings: SettingsStore) -> [SettingsRow] {
        // The section.
        let section = String(localized: "What It Does", bundle: .texts)
        // How often.
        let pace = String(localized: "Liveliness", bundle: .texts)
        // The switches: a title, a line below, the setting and other words for it.
        let switches: [(id: String, key: SettingKey<Bool>, title: String, detail: String?, keywords: [String])] = [
            (
                "pinned", PetSettings.isPinned, String(localized: "Stay in one place", bundle: .texts),
                String(localized: "Drag it wherever you like.", bundle: .texts), ["pin", "walk"]
            ),
            (
                "focus", PetSettings.quietInFocus, String(localized: "Quiet during a Focus", bundle: .texts),
                String(
                    localized: "It sleeps in a corner. Focus needs the Focus feature to be on.", bundle: .texts),
                ["do not disturb"]
            ),
            (
                "pomodoro", PetSettings.quietInPomodoro, String(localized: "Quiet during a Pomodoro", bundle: .texts),
                nil, ["timer", "work"]
            ),
            (
                "bedtime", PetSettings.bedtime, String(localized: "Sleep from 11 PM to 6 AM", bundle: .texts), nil,
                ["night"]
            ),
            (
                "rides", PetSettings.rides, String(localized: "Climb onto windows", bundle: .texts),
                String(localized: "Now and then it sits on the front window and rides along.", bundle: .texts),
                ["title bar", "ride"]
            ),
            (
                "visits", PetSettings.visits, String(localized: "Visit other displays", bundle: .texts), nil,
                ["monitor", "screen"]
            ),
        ]
        // How often comes first.
        let first = SettingsRow(id: "pace", title: pace, section: section, keywords: ["calm", "often", "speed"]) {
            // Three choices.
            ChoicePickerRow(
                settings: settings, key: PetSettings.pace, title: pace, detail: nil,
                choices: [
                    SettingChoice(.calm, String(localized: "Calm", bundle: .texts)),
                    SettingChoice(.normal, String(localized: "Normal", bundle: .texts)),
                    SettingChoice(.lively, String(localized: "Lively", bundle: .texts)),
                ], segmented: true)
        }
        // Then the switches.
        return [first]
            + switches.map { row in
                // One line each, under "More options".
                SettingsRow(id: row.id, title: row.title, section: section, keywords: row.keywords, isMore: true) {
                    // A switch.
                    SettingToggleRow(settings: settings, key: row.key, title: row.title, detail: row.detail)
                }
            }
    }

    /// The backup.
    private static func dataRows() -> [SettingsRow] {
        // The title.
        let backup = String(localized: "Backup", bundle: .texts)
        // One row.
        return [
            SettingsRow(
                id: "backup", title: backup, section: backup, keywords: ["save", "restore", "export", "import"],
                isMore: true
            ) { PetBackupRow() }
        ]
    }
}

/// Chooses the pet, its name and its coat.
private struct PetSettingsRow: View {
    /// The row.
    var body: some View {
        // Only while it runs.
        if let feature = DesktopPetFeature.running {
            // The pet.
            let pet = feature.model.book.pet
            // Side by side.
            HStack(spacing: 14) {
                // Its picture.
                PixelImage(image: PetSprite.image(of: pet, pose: .stand), scale: 3)
                // The choices.
                VStack(alignment: .leading, spacing: 8) {
                    // Its kind.
                    Picker(
                        String(localized: "Kind", bundle: .texts),
                        selection: Binding(get: { pet.species }, set: { feature.choose($0) })
                    ) {
                        // By name.
                        ForEach(PetSpecies.allCases) { Text(verbatim: $0.title).tag($0) }
                    }
                    // Its name. Another pet has another field.
                    PetNameField(feature: feature, name: pet.name).id(pet.species)
                    // Its coat.
                    PetSwatches(
                        title: String(localized: "Coat", bundle: .texts), colors: pet.species.coatColors,
                        selection: pet.coat
                    ) { index in feature.edit { $0.pet.coat = index } }
                }
            }
        } else {
            // It has to run to show something.
            Text("Turn on Desktop Pet to choose one.", bundle: .texts).foregroundStyle(.secondary)
        }
    }
}

/// The pet's name.
private struct PetNameField: View {
    /// The feature.
    let feature: DesktopPetFeature
    /// What's typed.
    @State var name: String
    /// Whether the user is typing.
    @FocusState private var isTyping: Bool

    /// A field.
    var body: some View {
        // Its name.
        TextField(String(localized: "Name", bundle: .texts), text: $name)
            // Followed.
            .focused($isTyping)
            // With Return.
            .onSubmit { rename() }
            // Or by going elsewhere.
            .onChange(of: isTyping) { if !isTyping { rename() } }
    }

    /// Gives the pet its name.
    private func rename() {
        // Never empty, never too long.
        feature.edit {
            // As typed.
            $0.pet.name = name
            // Repaired.
            $0.pet.repair()
        }
        // As it is now.
        name = feature.model.book.pet.name
    }
}

/// Saves the pets to a file, or brings them back.
private struct PetBackupRow: View {
    /// Two buttons.
    var body: some View {
        // Only while it runs.
        let feature = DesktopPetFeature.running
        // From the top.
        VStack(alignment: .leading, spacing: 6) {
            // Side by side.
            HStack {
                // Out.
                Button(String(localized: "Save Pets…", bundle: .texts)) { feature?.backUp() }
                // In.
                Button(String(localized: "Restore Pets…", bundle: .texts)) { feature?.restore() }
            }
            // Nothing without the feature.
            .disabled(feature == nil)
            // What's in it.
            Text("The file holds names, coats, hats, levels, the room and the field guide.", bundle: .texts)
                // Smaller.
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
