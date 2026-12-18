// ApplicationServices provides AXObserver.
import ApplicationServices
// Foundation provides the main queue.
import Foundation

/// Tells when one app's windows open, move, change size or get the focus.
public protocol WindowChangeWatching: Sendable {
    /// Watches an app instead of the one watched before.
    /// - Parameters:
    ///   - processID: The app; nil stops watching.
    ///   - onChange: Called after each change.
    /// - Returns: Whether the app can be watched; a starting app may need a moment.
    @discardableResult
    func watch(_ processID: pid_t?, onChange: @escaping @MainActor @Sendable () -> Void) async -> Bool
}

/// Window changes from the Accessibility API. macOS calls when something happens, so watching costs
/// nothing while nobody touches a window.
public actor WindowChangeBridge: WindowChangeWatching {
    /// The shared instance.
    public static let shared = WindowChangeBridge()

    /// What's watched.
    private static let notifications = [
        // Opened.
        "AXWindowCreated",
        // Another window in front.
        "AXFocusedWindowChanged",
        // Moved.
        "AXWindowMoved",
        // Resized.
        "AXWindowResized",
        // Out of the Dock.
        "AXWindowDeminiaturized",
    ]

    /// What a change calls. An object, because the C callback carries only a pointer.
    private final class Handler: Sendable {
        /// The caller's closure.
        let onChange: @MainActor @Sendable () -> Void

        /// Wraps a closure.
        /// - Parameter onChange: The closure.
        init(_ onChange: @escaping @MainActor @Sendable () -> Void) {
            // Kept.
            self.onChange = onChange
        }
    }

    /// The observer and its handler, while an app is watched.
    private var watching: (observer: AXObserver, handler: Handler)?

    /// Creates the bridge.
    public init() {}

    /// Watches an app instead of the one watched before.
    /// - Parameters:
    ///   - processID: The app; nil stops watching.
    ///   - onChange: Called after each change.
    /// - Returns: Whether the app can be watched.
    @discardableResult
    public func watch(_ processID: pid_t?, onChange: @escaping @MainActor @Sendable () -> Void) -> Bool {
        // The previous app's news no longer matter.
        stop()
        // Nobody to watch, or not allowed. Watching ourselves would make us wait for our own answer.
        guard let processID, processID != getpid(), AXIsProcessTrusted() else { return false }
        // The observer.
        var created: AXObserver?
        // It runs on the main run loop, where the source is added below.
        let status = AXObserverCreate(
            processID,
            { _, _, _, context in
                // Our handler.
                guard let context else { return }
                // Borrowed; the bridge holds it.
                let handler = Unmanaged<Handler>.fromOpaque(context).takeUnretainedValue()
                // The main run loop is the main actor's thread.
                MainActor.assumeIsolated { handler.onChange() }
            }, &created)
        // The app is gone.
        guard status == .success, let observer = created else { return false }
        // What it calls.
        let handler = Handler(onChange)
        // The app.
        let app = AXUIElementCreateApplication(processID)
        // A slow app can't hold us up for long.
        AXUIElementSetMessagingTimeout(app, AccessibilityBridge.messagingTimeout)
        // A pointer to the handler.
        let context = Unmanaged.passUnretained(handler).toOpaque()
        // How many the app accepted.
        var accepted = 0
        // One by one; some apps don't know them all.
        for name in Self.notifications
        where AXObserverAddNotification(observer, app, name as CFString, context) == .success {
            // Counted.
            accepted += 1
        }
        // Not ready, or not an app with windows.
        guard accepted > 0 else { return false }
        // Delivered on the main thread.
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        // Kept until the next app.
        watching = (observer, handler)
        // Watching.
        return true
    }

    /// Stops watching.
    private func stop() {
        // Something to stop.
        guard let watching else { return }
        // No more news.
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(watching.observer), .commonModes)
        // Gone.
        self.watching = nil
        // The handler outlives a callback that is running right now.
        DispatchQueue.main.async { [handler = watching.handler] in withExtendedLifetime(handler) {} }
    }
}

/// Window changes a test makes.
public actor MemoryWindowChanges: WindowChangeWatching {
    /// The app being watched.
    public private(set) var watched: pid_t?
    /// How many times watching is refused first, as a starting app does.
    private var refusals: Int
    /// What a change calls.
    private var onChange: (@MainActor @Sendable () -> Void)?

    /// Creates the double.
    /// - Parameter refusals: How many times watching is refused first.
    public init(refusals: Int = 0) {
        // Kept.
        self.refusals = refusals
    }

    /// Watches an app.
    /// - Parameters:
    ///   - processID: The app.
    ///   - onChange: What a change calls.
    @discardableResult
    public func watch(_ processID: pid_t?, onChange: @escaping @MainActor @Sendable () -> Void) -> Bool {
        // Nobody.
        watched = nil
        // Nothing to call.
        self.onChange = nil
        // Nobody to watch.
        guard let processID else { return false }
        // Not ready yet.
        if refusals > 0 {
            // One less.
            refusals -= 1
            // Refused.
            return false
        }
        // Kept.
        watched = processID
        // Kept.
        self.onChange = onChange
        // Watching.
        return true
    }

    /// Pretends a window of the watched app changed.
    public func change() async {
        // Told.
        await onChange?()
    }
}
