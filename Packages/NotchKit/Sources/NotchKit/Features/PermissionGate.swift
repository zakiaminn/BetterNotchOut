extension FeatureContext {
    /// Runs something only while a set of permissions is granted, until the feature stops.
    ///
    /// The shared event tap is one tap: a subscriber whose permission is missing would stop it for
    /// everyone. So a feature that filters events or reads keys subscribes inside this, and its
    /// subscriptions go away again when a permission is taken back.
    /// - Parameters:
    ///   - needed: The permissions.
    ///   - begin: Acquires resources once all are granted, and returns their tokens.
    ///   - end: Runs after those are released because a permission went away.
    /// - Returns: The gate, which knows whether it's open; the ledger keeps it until the feature stops.
    @discardableResult
    public func whileGranted(
        _ needed: Set<Permission>, begin: @escaping @MainActor () -> [ResourceLedger.Token],
        end: @escaping @MainActor () -> Void = {}
    ) -> PermissionGate {
        // The gate.
        let gate = PermissionGate(needed: needed, context: self, begin: begin, end: end)
        // Follow every permission change, keeping the gate alive meanwhile.
        resources.own(permissions.onChange { gate.update() })
        // Apply how things stand now.
        gate.update()
        // For the feature to ask.
        return gate
    }
}

/// Opens while its permissions are granted and closes when one isn't (see `FeatureContext.whileGranted`).
@MainActor
public final class PermissionGate {
    /// The permissions it needs.
    private let needed: Set<Permission>
    /// The feature's services; weak, because the feature owns its context.
    private weak var context: FeatureContext?
    /// Acquires the resources.
    private let begin: @MainActor () -> [ResourceLedger.Token]
    /// Runs after they're released early.
    private let end: @MainActor () -> Void
    /// What's held while open; nil while closed.
    private var held: [ResourceLedger.Token]?

    /// Creates a closed gate.
    /// - Parameters:
    ///   - needed: The permissions.
    ///   - context: The feature's services.
    ///   - begin: Acquires the resources.
    ///   - end: Runs after they're released early.
    init(
        needed: Set<Permission>, context: FeatureContext, begin: @escaping @MainActor () -> [ResourceLedger.Token],
        end: @escaping @MainActor () -> Void
    ) {
        // The permissions.
        self.needed = needed
        // The services.
        self.context = context
        // Opening.
        self.begin = begin
        // Closing.
        self.end = end
    }

    /// Whether every permission is granted and the resources are held.
    public var isOpen: Bool {
        // Held means open.
        held != nil
    }

    /// Opens or closes to match the permissions now.
    func update() {
        // Gone with the feature.
        guard let context else { return }
        // Whether everything is granted.
        let allowed = context.permissions.missing(from: needed).isEmpty
        // Newly allowed.
        if allowed, held == nil {
            // Acquire.
            held = begin()
        } else if !allowed, let tokens = held {
            // Taken away: release each one.
            for token in tokens { context.resources.release(token) }
            // Closed.
            held = nil
            // Let the feature tidy up.
            end()
        }
    }
}
