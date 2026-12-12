// Foundation provides the main queue.
import Foundation
// IOKit knows whether the lid is closed.
import IOKit

/// Reads whether the Mac's lid is closed.
public protocol LidReading: Sendable {
    /// Whether it's closed; nil on Macs without one.
    func isClosed() async -> Bool?
    /// Something each time the lid may have moved, until the stream is dropped.
    func changes() -> AsyncStream<Void>
}

/// The lid through IOKit's power management. Public API; no permission, no polling.
public actor LidBridge: LidReading {
    /// The shared instance.
    public static let shared = LidBridge()

    /// Creates a reader.
    public init() {}

    /// Whether it's closed; nil on Macs without a lid.
    public func isClosed() -> Bool? {
        // The power manager.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        // Always there, but macOS says when it isn't.
        guard service != 0 else { return nil }
        // Released on return.
        defer { IOObjectRelease(service) }
        // Only Macs with a lid have this.
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        // Closed or open.
        return value?.takeRetainedValue() as? Bool
    }

    /// Something for every message from the power manager, the lid's among them.
    public nonisolated func changes() -> AsyncStream<Void> {
        // Only the latest matters.
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Watches until the stream is dropped.
        let watcher = LidWatcher { continuation.yield() }
        // Stopped with it.
        continuation.onTermination = { _ in watcher.stop() }
        // Ready.
        return stream
    }
}

/// Holds one registration with the power manager. Its messages arrive on the main queue.
final class LidWatcher: @unchecked Sendable {
    /// What to run; the registration keeps a pointer to the watcher.
    private let run: @Sendable () -> Void
    /// Where messages arrive. Set once in `init`.
    private let port: IONotificationPortRef?
    /// The registration. Set once in `init`.
    private var registration: io_object_t = 0

    /// Starts watching.
    /// - Parameter onChange: Runs on the main thread after each message.
    init(onChange: @escaping @Sendable () -> Void) {
        // Kept.
        run = onChange
        // A place for messages.
        port = IONotificationPortCreate(kIOMainPortDefault)
        // The power manager.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        // Either missing means silence.
        guard let port, service != 0 else { return }
        // Released on return.
        defer { IOObjectRelease(service) }
        // Delivered on the main queue.
        IONotificationPortSetDispatchQueue(port, .main)
        // Anything it says; the lid is read afterwards.
        IOServiceAddInterestNotification(
            port, service, kIOGeneralInterest,
            { context, _, _, _ in
                // The watcher behind the pointer.
                guard let context else { return }
                // Run it.
                Unmanaged<LidWatcher>.fromOpaque(context).takeUnretainedValue().run()
            }, Unmanaged.passUnretained(self).toOpaque(), &registration)
    }

    /// Stops watching.
    func stop() {
        // On the queue messages arrive on, so none is being delivered; the watcher lives until then.
        DispatchQueue.main.async { [self] in
            // No more messages.
            if registration != 0 { IOObjectRelease(registration) }
            // Forgotten.
            registration = 0
            // Nor a place for them.
            if let port { IONotificationPortDestroy(port) }
        }
    }
}

/// A lid held in memory, for tests.
public actor MemoryLid: LidReading {
    /// Whether it's closed.
    public private(set) var current: Bool?
    /// Where changes are announced.
    private let announcements: AsyncStream<Void>.Continuation
    /// What listeners read.
    private nonisolated let stream: AsyncStream<Void>

    /// Creates a lid.
    /// - Parameter isClosed: Whether it's closed; nil for a Mac without one.
    public init(isClosed: Bool? = false) {
        // Kept.
        current = isClosed
        // One listener is enough for a test.
        (stream, announcements) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Moves the lid and announces it.
    /// - Parameter isClosed: Whether it's closed.
    public func set(isClosed: Bool) {
        // Kept.
        current = isClosed
        // Announced.
        announcements.yield()
    }

    /// Whether it's closed.
    public func isClosed() -> Bool? {
        // As given.
        current
    }

    /// The announcements.
    public nonisolated func changes() -> AsyncStream<Void> {
        // The one stream.
        stream
    }
}
