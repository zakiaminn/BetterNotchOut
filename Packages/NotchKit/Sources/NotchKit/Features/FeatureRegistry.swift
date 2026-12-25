// Foundation provides basic types.
import Foundation
// Observation provides the @Observable macro.
import Observation

/// Where a feature is in its lifecycle.
public enum FeatureStatus: Equatable, Sendable {
    /// Turned off (or never turned on); no instance exists.
    case off
    /// `start()` is running.
    case starting
    /// Running normally.
    case running
    /// `stop()` is running.
    case stopping
    /// Turned on but waiting for these permissions.
    case needsPermission([Permission])
    /// `start()` threw; the message is shown in Settings.
    case failed(String)
}

/// Starts and stops features as they're turned on and off, and checks they clean up.
///
/// Features are constructed only when enabled and released when disabled. After each
/// `stop()` the registry inspects the feature's ledger; anything left is logged as a leak and
/// released, so a buggy feature can't keep costing battery after it's off.
@MainActor
@Observable
public final class FeatureRegistry {
    /// Every feature compiled into the app, sorted by ID.
    @ObservationIgnored public let featureTypes: [any Feature.Type]
    /// Each feature's lifecycle status (absent means `.off`).
    public private(set) var statuses: [FeatureID: FeatureStatus] = [:]
    /// Resources left behind by a feature's last `stop()`, for diagnostics and tests.
    public private(set) var leaks: [FeatureID: [ResourceLedger.Kind: Int]] = [:]

    /// A running feature and the context it was given.
    private struct Active {
        /// The live instance.
        let feature: any Feature
        /// Its context, which owns its ledger.
        let context: FeatureContext
    }

    /// Running features by ID.
    @ObservationIgnored private var active: [FeatureID: Active] = [:]
    /// The shared settings store.
    @ObservationIgnored private let settings: SettingsStore
    /// The shared permissions center.
    @ObservationIgnored private let permissions: PermissionsCenter
    /// The shared tab registry.
    @ObservationIgnored private let tabs: TabRegistry
    /// The shared header-button registry.
    @ObservationIgnored private let buttons: HeaderButtonRegistry
    /// The shared status registry.
    @ObservationIgnored private let status: StatusRegistry
    /// The shared activity center.
    @ObservationIgnored private let activities: ActivityCenter
    /// The shared Home card registry.
    @ObservationIgnored private let homeCards: HomeCardRegistry
    /// The shared command registry.
    @ObservationIgnored private let commands: CommandRegistry
    /// The shared lock state.
    @ObservationIgnored private let screenLock: ScreenLock
    /// What features let the widgets show.
    @ObservationIgnored private let glances: GlanceCenter
    /// The reconcile pass in flight, so passes never interleave.
    @ObservationIgnored private var reconcileTask: Task<Void, Never>?
    /// Re-reconciles when permissions change.
    @ObservationIgnored private var permissionSubscription: ChangeSubscription?
    /// Re-reconciles when one feature is to run alone, or no longer is.
    @ObservationIgnored private var onlySubscription: ChangeSubscription?

    /// Creates a registry.
    /// - Parameters:
    ///   - featureTypes: The features to manage, usually from `FeatureDiscovery`.
    ///   - settings: The shared settings store (holds each feature's on/off switch).
    ///   - permissions: The shared permissions center.
    ///   - tabs: The shared tab registry handed to each feature's context.
    ///   - buttons: The shared header-button registry handed to each feature's context.
    ///   - status: The shared status registry handed to each feature's context.
    ///   - activities: The shared activity center handed to each feature's context.
    ///   - homeCards: The shared Home card registry handed to each feature's context.
    ///   - commands: The shared command registry handed to each feature's context.
    ///   - screenLock: The shared lock state handed to each feature's context.
    ///   - glances: What features let the widgets show, handed to each feature's context.
    public init(
        featureTypes: [any Feature.Type],
        settings: SettingsStore,
        permissions: PermissionsCenter,
        tabs: TabRegistry,
        buttons: HeaderButtonRegistry = HeaderButtonRegistry(),
        status: StatusRegistry = StatusRegistry(),
        activities: ActivityCenter = ActivityCenter(),
        homeCards: HomeCardRegistry = HomeCardRegistry(),
        commands: CommandRegistry = CommandRegistry(),
        screenLock: ScreenLock = .inert(),
        glances: GlanceCenter = GlanceCenter()
    ) {
        // Keep a stable order for Settings.
        self.featureTypes = featureTypes.sorted { $0.id < $1.id }
        // Keep the services.
        self.settings = settings
        // Keep the permissions center.
        self.permissions = permissions
        // Keep the tab registry.
        self.tabs = tabs
        // Keep the header-button registry.
        self.buttons = buttons
        // Keep the status registry.
        self.status = status
        // Keep the activity center.
        self.activities = activities
        // Keep the Home card registry.
        self.homeCards = homeCards
        // Store the commands.
        self.commands = commands
        // Share the lock state.
        self.screenLock = screenLock
        // Share what the widgets show.
        self.glances = glances
    }

    /// The on/off setting for a feature: `feature.<id>.enabled`.
    /// - Parameter type: The feature.
    public static func enabledKey(for type: any Feature.Type) -> SettingKey<Bool> {
        // One Bool per feature, defaulting to the feature's own preference.
        SettingKey("feature.\(type.id.rawValue).enabled", default: type.isEnabledByDefault)
    }

    /// Whether the user has a feature turned on.
    /// - Parameter type: The feature.
    public func isEnabled(_ type: any Feature.Type) -> Bool {
        // Read its switch.
        settings[Self.enabledKey(for: type)]
    }

    /// Whether a feature is ready and does nothing until somebody clicks its button, which is on the island.
    /// - Parameter type: The feature.
    func waitsForItsButton(_ type: any Feature.Type) -> Bool {
        // It has one, and it runs.
        guard let start = type.startButton, status(of: type.id) == .running else { return false }
        // On the list of the layout in use.
        return HeaderButtonChoices.current(in: settings).shown.contains(start.id)
    }

    /// A permission's name as System Settings has it.
    /// - Parameter permission: The permission.
    func name(of permission: Permission) -> String {
        // Its ID is better than nothing.
        permissions.descriptor(for: permission)?.title ?? permission.id
    }

    /// A feature's current status.
    /// - Parameter id: The feature's ID.
    public func status(of id: FeatureID) -> FeatureStatus {
        // Absent means off.
        statuses[id] ?? .off
    }

    /// The live instance of a running feature (for tests and diagnostics).
    /// - Parameter id: The feature's ID.
    public func instance(of id: FeatureID) -> (any Feature)? {
        // Look it up.
        active[id]?.feature
    }

    /// Turns a feature on or off and applies the change.
    /// - Parameters:
    ///   - enabled: The new switch position.
    ///   - type: The feature.
    public func setEnabled(_ enabled: Bool, for type: any Feature.Type) async {
        // Just turned on: its button has to be on the island, or nothing would show how to start it.
        if enabled, !isEnabled(type), let start = type.startButton {
            // Unless the user took it off before.
            HeaderButtonChoices.offer(start.id, in: settings)
        }
        // Persist the switch.
        settings[Self.enabledKey(for: type)] = enabled
        // Start or stop to match.
        await reconcile()
    }

    /// Tells the permissions center how to check what the features that are on can't run without, as far as it
    /// doesn't know that yet. Nobody is asked for anything. The app calls this before the first check, and every
    /// reconcile pass does, for features that are switched on later.
    /// - Returns: Whether something was added, which is still unchecked.
    @discardableResult
    public func registerPermissions() -> Bool {
        // What the features that are on bring along. The others change nothing.
        let added = featureTypes.filter { isEnabled($0) }.flatMap { $0.permissionDescriptors }
            // Known ones stay as they are.
            .filter { permissions.descriptor(for: $0.permission) == nil }
        // Each new one.
        for descriptor in added {
            // Checked with the others from now on.
            permissions.register(descriptor)
        }
        // Something to check, or not.
        return !added.isEmpty
    }

    /// Starts listening for permission changes and starts every enabled feature.
    public func start() async {
        // Re-check features whenever a permission changes (e.g. the user just granted one).
        if permissionSubscription == nil {
            // Subscribe once.
            permissionSubscription = permissions.onChange { [weak self] in
                // Reconcile in a task; the handler itself is synchronous.
                Task { await self?.reconcile() }
            }
        }
        // And whenever one feature is to run alone (FACE-03).
        if onlySubscription == nil {
            // Subscribe once.
            onlySubscription = settings.onChange(of: OnlyFeature.key) { [weak self] _ in
                // Reconcile in a task; the handler itself is synchronous.
                Task { await self?.reconcile() }
            }
        }
        // Bring running features in line with their switches.
        await reconcile()
    }

    /// Stops every feature for good and takes back everything any of them changed outside the app, also the
    /// ones that are off. Nothing starts again until the next launch.
    /// - Parameter places: Where things are.
    /// - Returns: What couldn't be taken back, in the user's words.
    public func withdraw(places: AppPlaces) async -> [String] {
        // As if every switch had been turned off.
        await stopAll(isQuitting: false)
        // What went wrong.
        var problems: [String] = []
        // Also the ones that weren't running.
        for type in featureTypes {
            // Most have nothing to do.
            problems += await type.undoOutsideChanges(places: places, settings: settings)
        }
        // For the user.
        return problems
    }

    /// Stops every running feature: on quit, and before the app's own data is replaced or deleted.
    /// - Parameter isQuitting: Whether they'll come back at the next launch. Otherwise they stop as if they
    ///   had been switched off, and take back what they changed.
    public func stopAll(isQuitting: Bool = true) async {
        // Stop listening for permission changes.
        permissionSubscription?.cancel()
        // Forget the subscription.
        permissionSubscription = nil
        // Nor for the only feature.
        onlySubscription?.cancel()
        // Forget the subscription.
        onlySubscription = nil
        // Wait for any reconcile in flight.
        await reconcileTask?.value
        // Stop each running feature.
        for id in active.keys.sorted() {
            // Just leaving, or switched off.
            active[id]?.context.isQuitting = isQuitting
            // Stop and check its ledger.
            await stopFeature(id)
        }
    }

    /// Starts enabled features whose permissions are granted and stops the rest.
    ///
    /// Passes are serialized: a call made while one is running waits for it, then runs its own.
    public func reconcile() async {
        // The pass currently running, if any.
        let previous = reconcileTask
        // Queue a new pass behind it.
        let pass = Task { @MainActor [weak self] in
            // Let the earlier pass finish first.
            await previous?.value
            // Run this pass.
            await self?.reconcilePass()
        }
        // Later calls wait for this one.
        reconcileTask = pass
        // Wait for this pass to finish.
        await pass.value
    }

    /// One reconcile pass over every feature.
    private func reconcilePass() async {
        // A permission nobody has checked counts as missing, so check the new ones before deciding.
        if registerPermissions() {
            // All of them, off the main thread.
            await permissions.refresh()
        }
        // The feature that runs alone, if any.
        let only = OnlyFeature.id(in: settings)
        // Visit each feature in ID order.
        for type in featureTypes {
            // The feature's ID.
            let id = type.id
            // Permissions it lacks right now.
            let missing = permissions.missing(from: type.requiredPermissions)
            // It should run when switched on and fully permitted, and when no other runs alone.
            let shouldRun = isEnabled(type) && missing.isEmpty && (only == nil || only == id)
            // Is it running now?
            let isRunning = active[id] != nil
            // Start, stop, or just update the status.
            if shouldRun && !isRunning {
                // Construct and start it.
                await startFeature(type)
            } else if !shouldRun && isRunning {
                // Stop it and check its ledger.
                await stopFeature(id)
            }
            // A switched-on feature waiting for permissions says so in Settings.
            if isEnabled(type) && !missing.isEmpty {
                // Record what it's waiting for.
                statuses[id] = .needsPermission(missing)
            }
        }
    }

    /// Constructs and starts one feature.
    /// - Parameter type: The feature to start.
    private func startFeature(_ type: any Feature.Type) async {
        // The feature's ID.
        let id = type.id
        // A fresh context with an empty ledger.
        let context = FeatureContext(
            featureID: id, settings: settings, permissions: permissions, tabs: tabs, buttons: buttons, status: status,
            activities: activities, homeCards: homeCards, commands: commands, screenLock: screenLock,
            glances: glances)
        // Construct the instance (cheap by contract).
        let feature = type.init(context: context)
        // Show progress in Settings.
        statuses[id] = .starting
        // Mark the start in Instruments.
        let signpost = Log.signposter.beginInterval("feature start", "\(id.rawValue, privacy: .public)")
        // End the interval however start goes.
        defer { Log.signposter.endInterval("feature start", signpost) }
        // Let the feature acquire its resources.
        do {
            // Start it.
            try await feature.start()
            // Remember it as running.
            active[id] = Active(feature: feature, context: context)
            // Report success.
            statuses[id] = .running
            // Log it.
            Log.features.info("started \(id.rawValue, privacy: .public)")
        } catch {
            // A failed start must not leave half its resources behind.
            await feature.stop()
            // Release whatever stop() missed.
            context.resources.releaseAll()
            // Show the error in Settings.
            statuses[id] = .failed(error.localizedDescription)
            // Log it.
            Log.features.error(
                "\(id.rawValue, privacy: .public) failed to start: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Stops one running feature and checks that it released everything.
    /// - Parameter id: The feature to stop.
    private func stopFeature(_ id: FeatureID) async {
        // Nothing to do if it isn't running.
        guard let running = active[id] else { return }
        // Show progress in Settings.
        statuses[id] = .stopping
        // Let the feature release its resources.
        await running.feature.stop()
        // Anything still in the ledger is a leak.
        let leftovers = running.context.resources.summary
        // Report and clean up leaks.
        if leftovers.isEmpty {
            // A clean stop clears any old leak report.
            leaks[id] = nil
        } else {
            // Keep the report for diagnostics and tests.
            leaks[id] = leftovers
            // Log it loudly; this is a bug in the feature.
            Log.features.fault(
                "\(id.rawValue, privacy: .public) leaked \(String(describing: leftovers), privacy: .public)")
            // Release them so the leak costs nothing.
            running.context.resources.releaseAll()
        }
        // Drop the instance so its memory goes too.
        active[id] = nil
        // Report it off.
        statuses[id] = .off
        // Log it.
        Log.features.info("stopped \(id.rawValue, privacy: .public)")
    }
}
