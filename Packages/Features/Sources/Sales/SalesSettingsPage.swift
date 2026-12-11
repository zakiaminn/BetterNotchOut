// NotchKit provides the settings page and row types and the Keychain store.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Sales page in Settings.
extension SalesFeature {
    /// The page: the switch, a key for each store, the daily goal and new-order popups.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The stores heading.
        let stores = String(localized: "Stores", bundle: .module)
        // The card heading.
        let card = String(localized: "Card", bundle: .module)
        // The switch first.
        var rows = [context.enabledRow()]
        // Then one key row per store.
        rows += SalesStore.allCases.map { store in
            // The store's row.
            SettingsRow(
                id: "key.\(store.rawValue)", title: store.displayName, section: stores,
                keywords: ["api", "key", "token", "store", store.rawValue]
            ) {
                // Save or remove the key.
                SalesKeyRow(settings: settings, store: store, secrets: KeychainStore())
            }
        }
        // Then the card's options.
        rows += [
            // The goal.
            SettingsRow(
                id: "dailyGoal", title: String(localized: "Daily goal", bundle: .module), section: card,
                keywords: ["goal", "target", "ring", "revenue"]
            ) {
                // A number field.
                SalesGoalRow(settings: settings)
            },
            // Popups.
            SettingsRow(
                id: "announceOrders", title: String(localized: "Announce new orders", bundle: .module),
                section: card, keywords: ["popup", "notification", "order", "sale", "island"]
            ) {
                // Toggle with explanation.
                SettingToggleRow(
                    settings: settings, key: SalesSettings.announceOrders,
                    title: String(localized: "Announce new orders", bundle: .module),
                    detail: String(
                        localized:
                            "When a refresh finds orders it hasn't seen, a short popup shows the amount over the island.",
                        bundle: .module))
            },
            // What leaves the Mac, and when.
            SettingsRow(
                id: "privacy", title: String(localized: "When sales are checked", bundle: .module), section: card,
                keywords: ["privacy", "network", "refresh", "keychain"]
            ) {
                // A plain explanation.
                Text(
                    "Sales are checked when the Sales card comes on screen and every 5 minutes while it stays there, never in the background. Each key is kept in your Keychain and sent only to its own store.",
                    bundle: .module
                )
                // Small.
                .font(.callout)
                // Dimmed.
                .foregroundStyle(.secondary)
                // Wrap freely.
                .fixedSize(horizontal: false, vertical: true)
            },
        ]
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "chart.line.uptrend.xyaxis",
            order: FeatureSettingsPages.order,
            rows: rows)
    }
}

/// One store's API key: a secure field and Save while there's none, Remove once one is saved.
/// The key goes straight to the Keychain; settings only remember that the store has one.
struct SalesKeyRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The store.
    let store: SalesStore
    /// Where the key is saved.
    let secrets: any SecretStore

    /// What the user is typing; cleared once saved.
    @State private var draft = ""
    /// A problem with what was typed, or nil.
    @State private var problem: String?

    /// Label, field or status, and buttons.
    var body: some View {
        // Whether this store has a key.
        let isSaved = settings[SalesSettings.stores].contains(store.rawValue)
        // Stacked.
        VStack(alignment: .leading, spacing: 4) {
            // Name beside the control.
            LabeledContent {
                // Saved: say so, with a way out.
                if isSaved {
                    // In a row.
                    HStack {
                        // Never shows the key itself.
                        Text("Saved in your Keychain", bundle: .module)
                            // Dimmed.
                            .foregroundStyle(.secondary)
                        // Deletes it.
                        Button(String(localized: "Remove", bundle: .module)) { remove() }
                    }
                } else {
                    // Typing a new key.
                    HStack {
                        // Hidden as it's typed.
                        SecureField(text: $draft, prompt: Text("API key", bundle: .module)) {
                            // The label, for VoiceOver.
                            Text("API key", bundle: .module)
                        }
                        // Bordered, with the hint inside rather than as a form label.
                        .textFieldStyle(.roundedBorder)
                        // The hint says what the field is.
                        .labelsHidden()
                        // A steady width.
                        .frame(width: 220)
                        // Saves it.
                        Button(String(localized: "Save", bundle: .module)) { save() }
                            // Only with something typed.
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } label: {
                // The store's name.
                Text(store.displayName)
                // Where to get a key.
                Text(Self.hint(for: store))
            }
            // What's wrong with the typed key.
            if let problem {
                // In orange.
                Text(problem)
                    // Small.
                    .font(.callout)
                    // Orange.
                    .foregroundStyle(.orange)
            }
        }
    }

    /// Where to find a key for a store, and what it needs to read.
    /// - Parameter store: The store.
    static func hint(for store: SalesStore) -> String {
        // One hint per store.
        switch store {
        // Restricted keys are enough.
        case .stripe:
            String(
                localized: "A restricted key that can read balance transactions is enough (Developers → API keys).",
                bundle: .module)
        // From the API settings.
        case .lemonSqueezy:
            String(localized: "Create an API key in Lemon Squeezy's Settings → API.", bundle: .module)
        // From an application.
        case .gumroad:
            String(
                localized: "Create an application in Gumroad's Settings → Advanced and generate an access token.",
                bundle: .module)
        }
    }

    /// Checks a typed key; nil when it looks usable.
    /// - Parameters:
    ///   - key: The trimmed key.
    ///   - store: The store it's for.
    static func problem(with key: String, for store: SalesStore) -> String? {
        // Nothing typed.
        guard !key.isEmpty else { return String(localized: "Type or paste a key first.", bundle: .module) }
        // Spaces inside mean two things were pasted.
        guard !key.contains(where: \.isWhitespace) else {
            // Say so.
            return String(localized: "A key has no spaces in it.", bundle: .module)
        }
        // Stripe's publishable keys can't read anything.
        if store == .stripe && key.hasPrefix("pk_") {
            // Ask for the other kind.
            return String(
                localized: "That's a publishable key. Use a secret or restricted key (sk_ or rk_).", bundle: .module)
        }
        // Looks fine.
        return nil
    }

    /// Saves the typed key to the Keychain and notes that the store has one.
    private func save() {
        // Without stray spaces or newlines from pasting.
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Check it first.
        if let issue = Self.problem(with: key, for: store) {
            // Show the problem.
            problem = issue
            // Keep what was typed.
            return
        }
        // Into the Keychain.
        secrets.setSecret(key, for: store.keychainAccount)
        // Forget the typed copy.
        draft = ""
        // No problem.
        problem = nil
        // The stores with keys, this one added.
        var stores = settings[SalesSettings.stores]
        // Once.
        if !stores.contains(store.rawValue) { stores.append(store.rawValue) }
        // Save the list; the running card refreshes.
        settings[SalesSettings.stores] = stores
    }

    /// Deletes the key from the Keychain and notes that the store has none.
    private func remove() {
        // Out of the Keychain.
        secrets.setSecret(nil, for: store.keychainAccount)
        // The list without this store; the running card refreshes.
        settings[SalesSettings.stores] = settings[SalesSettings.stores].filter { $0 != store.rawValue }
    }
}

/// The daily goal, typed as a number in the store's currency.
struct SalesGoalRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Label, explanation and number field.
    var body: some View {
        // Field beside the label.
        LabeledContent {
            // A number, saved as typed.
            TextField(
                value: settings.binding(SalesSettings.dailyGoal), format: .number, prompt: Text("Goal", bundle: .module)
            ) {
                // The label, for VoiceOver.
                Text("Goal", bundle: .module)
            }
            // Bordered, with the hint inside rather than as a form label.
            .textFieldStyle(.roundedBorder)
            // The hint says what the field is.
            .labelsHidden()
            // A steady width.
            .frame(width: 100)
            // Numbers line up on the right.
            .multilineTextAlignment(.trailing)
        } label: {
            // The label.
            Text("Daily goal", bundle: .module)
            // The explanation.
            Text("In your store's currency. Set 0 for no goal.", bundle: .module)
        }
    }
}
