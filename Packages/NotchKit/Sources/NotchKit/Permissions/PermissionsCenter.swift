// AppKit provides NSWorkspace (to open System Settings) and NSApplication notifications.
import AppKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the off-main Accessibility wrapper.
import SystemBridge

/// The one place that knows every permission's state (APP-02).
///
/// It checks permissions off the main thread, explains why each is needed, deep-links to the
/// right System Settings pane and tells the feature registry when something changes. It holds no
/// timers: it re-checks when macOS announces an Accessibility change and when the app comes to
/// the front (the user usually returns from System Settings by clicking one of our windows).
@MainActor
@Observable
public final class PermissionsCenter {
    /// Every registered permission, in registration order.
    public private(set) var descriptors: [PermissionDescriptor] = []
    /// The last known state of each permission.
    public private(set) var states: [Permission: PermissionState] = [:]

    /// Handlers to run after any state changes.
    @ObservationIgnored private var handlers: [UUID: @MainActor () -> Void] = [:]
    /// Notification observers, each with the center it was added to, present between start and stop.
    @ObservationIgnored private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// A pending delayed re-check, so bursts of notifications collapse into one check.
    @ObservationIgnored private var pendingRecheck: Task<Void, Never>?

    /// The distributed notification macOS posts when any app's Accessibility access changes.
    static let accessibilityChangedNotification = Notification.Name("com.apple.accessibility.api")

    /// Creates an empty center; call `registerCoreDescriptors()` to add Accessibility.
    public init() {}

    /// Adds (or replaces) a permission's descriptor.
    /// - Parameter descriptor: The permission to manage.
    public func register(_ descriptor: PermissionDescriptor) {
        // Replace an existing descriptor for the same permission, keeping its position.
        if let index = descriptors.firstIndex(where: { $0.permission == descriptor.permission }) {
            // Overwrite in place.
            descriptors[index] = descriptor
        } else {
            // Append new permissions at the end.
            descriptors.append(descriptor)
        }
        // Unchecked until the next refresh.
        if states[descriptor.permission] == nil {
            // Mark it unknown.
            states[descriptor.permission] = .unknown
        }
    }

    /// Registers the permissions the core knows about. M0: Accessibility; M4: Input Monitoring
    /// and Full Disk Access (asked for only when a feature needing them is turned on).
    public func registerCoreDescriptors() {
        // Accessibility is the only permission asked for at first launch.
        register(Self.accessibilityDescriptor)
        // Typing sounds and activity counts.
        register(Self.inputMonitoringDescriptor)
        // The Focus mode list.
        register(Self.fullDiskAccessDescriptor)
    }

    /// The descriptor for a permission, if registered.
    /// - Parameter permission: The permission to look up.
    public func descriptor(for permission: Permission) -> PermissionDescriptor? {
        // Linear search; there are only a dozen permissions.
        descriptors.first { $0.permission == permission }
    }

    /// The last known state of a permission (`.unknown` if never checked or not registered).
    /// - Parameter permission: The permission to look up.
    public func state(of permission: Permission) -> PermissionState {
        // Fall back to unknown.
        states[permission] ?? .unknown
    }

    /// The permissions in `required` that aren't granted yet, sorted.
    /// - Parameter required: What a feature needs.
    public func missing(from required: Set<Permission>) -> [Permission] {
        // Anything not known to be granted counts as missing.
        required.filter { state(of: $0) != .granted }.sorted()
    }

    /// Re-checks every registered permission off the main thread and notifies on changes.
    public func refresh() async {
        // Snapshot the descriptors so registration during the await can't confuse the loop.
        let snapshot = descriptors
        // Track whether anything changed.
        var changed = false
        // Check each permission.
        for descriptor in snapshot {
            // The check runs on the bridge's own executor, never blocking the main thread.
            let latest = await descriptor.check()
            // Compare with what we knew.
            if states[descriptor.permission] != latest {
                // Store the new state.
                states[descriptor.permission] = latest
                // Remember to notify.
                changed = true
                // Log the change (permission names aren't user data).
                Log.permissions.info(
                    "\(descriptor.permission.id, privacy: .public) is now \(latest.rawValue, privacy: .public)")
            }
        }
        // Tell subscribers once, after every check finished.
        if changed {
            // Run each handler.
            for handler in handlers.values {
                // Handlers re-read whatever they need.
                handler()
            }
        }
    }

    /// Shows macOS's prompt for a permission, then re-checks it.
    /// - Parameter permission: The permission to request.
    public func request(_ permission: Permission) async {
        // Unknown permissions can't be requested.
        guard let descriptor = descriptor(for: permission) else { return }
        // Show the system prompt.
        await descriptor.request()
        // Pick up an immediate answer.
        await refresh()
    }

    /// Opens the System Settings pane where the user grants a permission.
    /// - Parameter permission: The permission whose pane to open.
    public func openSystemSettings(for permission: Permission) {
        // Unknown permissions have no pane.
        guard let descriptor = descriptor(for: permission) else { return }
        // Hand the deep link to System Settings.
        NSWorkspace.shared.open(descriptor.settingsURL)
    }

    /// Calls `handler` after any permission's state changes.
    /// - Parameter handler: Runs on the main actor.
    /// - Returns: A subscription to cancel when no longer interested.
    public func onChange(_ handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // A unique ID for this handler.
        let id = UUID()
        // Store it.
        handlers[id] = handler
        // Cancelling removes exactly this handler.
        return ChangeSubscription { [weak self] in
            // Remove it if the center is still alive.
            self?.handlers[id] = nil
        }
    }

    /// Starts listening for permission changes and runs a first check. Safe to call twice.
    public func start() {
        // Already listening.
        guard observers.isEmpty else { return }
        // macOS posts this distributed notification when the Accessibility list changes.
        let distributed = DistributedNotificationCenter.default()
        // Re-check shortly after it arrives (the TCC database updates a moment later).
        let axToken = distributed.addObserver(
            forName: Self.accessibilityChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue.
            MainActor.assumeIsolated {
                // Schedule a re-check.
                self?.scheduleRecheck()
            }
        }
        // Remember it with its center.
        observers.append((center: distributed, token: axToken))
        // Re-check whenever the app becomes active.
        let activeToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue.
            MainActor.assumeIsolated {
                // Schedule a re-check.
                self?.scheduleRecheck()
            }
        }
        // Remember it with its center.
        observers.append((center: NotificationCenter.default, token: activeToken))
        // Run the first check now.
        scheduleRecheck(after: .zero)
    }

    /// Stops listening and cancels any pending check.
    public func stop() {
        // Remove each observer from the center it was added to.
        for observer in observers {
            // Remove by token.
            observer.center.removeObserver(observer.token)
        }
        // Forget them.
        observers.removeAll()
        // Cancel a pending check.
        pendingRecheck?.cancel()
        // Forget it.
        pendingRecheck = nil
    }

    /// Runs `refresh()` after a short delay, replacing any check already waiting.
    /// - Parameter delay: How long to wait; macOS writes TCC changes slightly after notifying.
    private func scheduleRecheck(after delay: Duration = .milliseconds(400)) {
        // Collapse bursts: cancel the previous pending check.
        pendingRecheck?.cancel()
        // Start a one-shot task (not a repeating timer).
        pendingRecheck = Task { [weak self] in
            // Wait, with generous leeway so macOS can batch the wakeup.
            try? await Task.sleep(for: delay, tolerance: .milliseconds(100))
            // A newer check replaced this one.
            guard !Task.isCancelled else { return }
            // Check everything.
            await self?.refresh()
        }
    }

    /// The Accessibility descriptor.
    static let accessibilityDescriptor = PermissionDescriptor(
        permission: .accessibility,
        title: String(localized: "Accessibility", bundle: .module),
        reason: String(
            localized:
                "Lets BetterNotchOut work with other apps' windows: snapping windows, showing and moving notification banners, answering calls and pasting from clipboard history. The island itself works without it.",
            bundle: .module),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            ?? URL(fileURLWithPath: "/System/Applications/System Settings.app"),
        suggestsRestartAfterGrant: true,
        check: {
            // Ask the off-main bridge.
            await AccessibilityBridge.shared.isProcessTrusted() ? .granted : .denied
        },
        request: {
            // Show macOS's own prompt; its answer arrives later via the distributed notification.
            _ = await AccessibilityBridge.shared.requestTrust()
        }
    )
}
