// Observation provides the @Observable macro.
import Observation

/// IDs of the header buttons the core itself provides (CORE-08).
public enum HeaderButtonID {
    /// Keep the panel open (BEH-08).
    public static let pin = "pin"
    /// Open Settings.
    public static let settings = "settings"
    /// Hide the island until shown again (BEH-06).
    public static let hide = "hide"
}

/// The header button a feature is started with, for features that show nothing until somebody clicks it.
///
/// Turning such a feature on puts the button on the island, and the feature's page in Settings can click it too.
/// A feature with a tab doesn't need this: its tab shows that it's there.
public struct StartButton: Equatable, Sendable {
    /// The button's ID.
    public let id: String
    /// Whether a click turns something on until the next one turns it off. Otherwise each click does one thing.
    public let staysOn: Bool

    /// A button that turns the feature on and off.
    /// - Parameter id: The button's ID.
    public static func onOff(_ id: String) -> StartButton {
        // Until the next click.
        StartButton(id: id, staysOn: true)
    }

    /// A button that does one thing per click.
    /// - Parameter id: The button's ID.
    public static func once(_ id: String) -> StartButton {
        // Done.
        StartButton(id: id, staysOn: false)
    }
}

/// What a header button's action can reach.
@MainActor
public struct IslandButtonContext {
    /// The island the button was clicked in, or nil when it was clicked on the feature's page in Settings.
    public let island: IslandController?
    /// App-level actions.
    public let actions: IslandActions

    /// Bundles the context.
    /// - Parameters:
    ///   - island: The island the button belongs to, or nil in Settings.
    ///   - actions: App-level actions.
    public init(island: IslandController?, actions: IslandActions) {
        // Store the island.
        self.island = island
        // Store the actions.
        self.actions = actions
    }
}

/// One button in the open island's header (CORE-08).
///
/// The core provides Pin, Settings and Hide; each feature adds its own button through
/// `FeatureContext.addHeaderButton` when it lands (ports, battery, Pomodoro…). The user picks which
/// ones show, and in what order, in Settings → Tabs. Those that a feature is started with (`Feature.startButton`)
/// show as soon as the feature is turned on.
public struct IslandHeaderButton: Identifiable {
    /// Stable key, unique across features.
    public let id: String
    /// The name shown in Settings and as the hover label.
    public let title: String
    /// SF Symbol name.
    public let systemImage: String
    /// SF Symbol name while active (e.g. a filled pin); nil uses `systemImage`.
    public let activeSystemImage: String?
    /// Whether the button shows as active (highlighted) in an island.
    public let isActive: @MainActor (IslandButtonContext) -> Bool
    /// What a click does.
    public let action: @MainActor (IslandButtonContext) -> Void
    /// What holding the button down does (e.g. Keep Awake shows its durations), or nil.
    public let holdAction: (@MainActor (IslandButtonContext) -> Void)?

    /// Creates a button.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: Name and hover label.
    ///   - systemImage: SF Symbol name.
    ///   - activeSystemImage: SF Symbol name while active.
    ///   - isActive: Whether it shows as active.
    ///   - action: What a click does.
    ///   - holdAction: What holding the button down does, or nil.
    public init(
        id: String,
        title: String,
        systemImage: String,
        activeSystemImage: String? = nil,
        isActive: @escaping @MainActor (IslandButtonContext) -> Bool = { _ in false },
        holdAction: (@MainActor (IslandButtonContext) -> Void)? = nil,
        action: @escaping @MainActor (IslandButtonContext) -> Void
    ) {
        // Store the key.
        self.id = id
        // Store the name.
        self.title = title
        // Store the icon.
        self.systemImage = systemImage
        // Store the active icon.
        self.activeSystemImage = activeSystemImage
        // Store the active check.
        self.isActive = isActive
        // Store the action.
        self.action = action
        // Store the hold action.
        self.holdAction = holdAction
    }
}

/// Every header button currently available, shared by every display.
@MainActor
@Observable
public final class HeaderButtonRegistry {
    /// Available buttons, in registration order.
    public private(set) var buttons: [IslandHeaderButton] = []

    /// Creates an empty registry.
    public init() {}

    /// Adds a button, replacing any button with the same ID.
    /// - Parameter button: The button to add.
    public func add(_ button: IslandHeaderButton) {
        // Replace in place to keep its position.
        if let index = buttons.firstIndex(where: { $0.id == button.id }) {
            // Overwrite.
            buttons[index] = button
        } else {
            // Append new buttons.
            buttons.append(button)
        }
    }

    /// Removes a button by ID; unknown IDs are ignored.
    /// - Parameter id: The button to remove.
    public func remove(id: String) {
        // Filter it out.
        buttons.removeAll { $0.id == id }
    }

    /// A button by its ID, or nil while its feature is off.
    /// - Parameter id: The button's key.
    func button(id: String) -> IslandHeaderButton? {
        // There are a few at most.
        buttons.first { $0.id == id }
    }

    /// The buttons to show, in the user's order, keeping only ones that exist.
    /// - Parameter chosenIDs: The IDs picked in Settings, in order.
    public func visible(_ chosenIDs: [String]) -> [IslandHeaderButton] {
        // Look each chosen ID up, skipping ones whose feature is off.
        chosenIDs.compactMap { button(id: $0) }
    }
}
