// DiskArbitration reports disks appearing, changing and going away.
import DiskArbitration
// Foundation provides URL and resource values.
import Foundation

/// A mounted volume as the island shows it.
struct DriveInfo: Equatable, Sendable {
    /// The BSD name ("disk4s1"), the disk's stable key while attached.
    let bsdName: String
    /// The volume's name.
    var name: String
    /// Where it's mounted, if it is.
    var volumePath: URL?
    /// Whether it's a disk image.
    var isDiskImage: Bool
    /// Whether it's built into the Mac.
    var isInternal: Bool
    /// Whether it can be ejected or removed.
    var isRemovable: Bool
    /// Whether it's a network volume.
    var isNetwork: Bool
    /// Bytes free, when known.
    var freeBytes: Int64?
    /// Bytes in all, when known.
    var totalBytes: Int64?

    /// Reads a DiskArbitration description.
    /// - Parameters:
    ///   - bsdName: The disk's BSD name.
    ///   - description: Its description, keyed by the `kDADiskDescription…` names.
    init(bsdName: String, description: [String: Any]) {
        // The key.
        self.bsdName = bsdName
        // The volume's name, or the BSD name.
        name = description[kDADiskDescriptionVolumeNameKey as String] as? String ?? bsdName
        // The mount point.
        volumePath = description[kDADiskDescriptionVolumePathKey as String] as? URL
        // The model or protocol says "Disk Image" for mounted images.
        isDiskImage =
            (description[kDADiskDescriptionDeviceModelKey as String] as? String)?.contains("Disk Image") == true
            || (description[kDADiskDescriptionDeviceProtocolKey as String] as? String) == "Disk Image"
        // Built in.
        isInternal = description[kDADiskDescriptionDeviceInternalKey as String] as? Bool ?? false
        // Ejectable or removable media.
        isRemovable =
            description[kDADiskDescriptionMediaEjectableKey as String] as? Bool == true
            || description[kDADiskDescriptionMediaRemovableKey as String] as? Bool == true
        // Network.
        isNetwork = description[kDADiskDescriptionVolumeNetworkKey as String] as? Bool ?? false
        // The size of the media.
        totalBytes = (description[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value
        // Free space is read separately.
        freeBytes = nil
    }

    /// Whether the island shows it: a mounted volume under /Volumes that is a disk image or a drive
    /// that isn't built in, and not on the network.
    var isUserDrive: Bool {
        // Mounted.
        guard let volumePath else { return false }
        // User volumes mount under /Volumes.
        guard volumePath.path.hasPrefix("/Volumes/") else { return false }
        // Not network shares.
        guard !isNetwork else { return false }
        // Disk images, and drives that aren't built in.
        return isDiskImage || !isInternal
    }

    /// The SF Symbol for its kind.
    var systemImage: String {
        // Images, removable media, other external drives.
        isDiskImage ? "opticaldiscdrive" : isRemovable ? "externaldrive.fill" : "externaldrive"
    }
}

/// What the monitor reports.
enum DriveEvent: Sendable {
    /// A volume was mounted (or was mounted when watching began, with `existing` set).
    case mounted(DriveInfo, existing: Bool)
    /// A volume went away; `wasMounted` says whether it left without being ejected first.
    case removed(bsdName: String, name: String, wasMounted: Bool)
    /// A volume was unmounted but the disk is still attached.
    case unmounted(bsdName: String, name: String)
}

/// Watches disks with DiskArbitration on its own queue, never polling.
final class DriveMonitor: @unchecked Sendable {
    /// The queue DiskArbitration calls back on.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.drives")
    /// Receives events on the queue.
    private let handler: @Sendable (DriveEvent) -> Void
    /// The session, while watching.
    private var session: DASession?
    /// The context handed to the C callbacks (retained while watching).
    private var context: Unmanaged<DriveMonitor>?
    /// Mount points present when watching began (their appearances aren't new).
    private var existingPaths: Set<String> = []
    /// Volumes seen mounted, by BSD name (only touched on `queue`).
    private var mounted: [String: DriveInfo] = [:]

    /// Creates a monitor; nothing happens until `start()`.
    /// - Parameter handler: Receives events on the monitor's queue.
    init(handler: @escaping @Sendable (DriveEvent) -> Void) {
        // Keep it.
        self.handler = handler
    }

    /// Starts watching.
    func start() {
        // Already on.
        guard session == nil, let session = DASessionCreate(kCFAllocatorDefault) else { return }
        // Volumes mounted now aren't announced as new.
        existingPaths = Set(
            (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []).map(
                \.path))
        // Keep it.
        self.session = session
        // Retain ourselves for the callbacks until stop.
        let context = Unmanaged.passRetained(self)
        // Keep it.
        self.context = context
        // The raw pointer.
        let pointer = context.toOpaque()
        // Appeared.
        DARegisterDiskAppearedCallback(session, nil, Self.appeared, pointer)
        // Changed: mounting and unmounting change the volume path.
        DARegisterDiskDescriptionChangedCallback(
            session, nil, [kDADiskDescriptionVolumePathKey] as CFArray, Self.changed, pointer)
        // Gone.
        DARegisterDiskDisappearedCallback(session, nil, Self.disappeared, pointer)
        // Callbacks on our queue.
        DASessionSetDispatchQueue(session, queue)
    }

    /// Stops watching; callbacks already queued finish first.
    func stop() {
        // Not on.
        guard let session, let context else { return }
        // The raw pointer.
        let pointer = context.toOpaque()
        // Unregister each callback.
        DAUnregisterCallback(session, unsafeBitCast(Self.appeared, to: UnsafeMutableRawPointer.self), pointer)
        // Changed.
        DAUnregisterCallback(session, unsafeBitCast(Self.changed, to: UnsafeMutableRawPointer.self), pointer)
        // Gone.
        DAUnregisterCallback(session, unsafeBitCast(Self.disappeared, to: UnsafeMutableRawPointer.self), pointer)
        // No more callbacks.
        DASessionSetDispatchQueue(session, nil)
        // Forget the session.
        self.session = nil
        // Forget the context.
        self.context = nil
        // Release ourselves after anything already queued.
        queue.async {
            // Balance passRetained.
            context.release()
        }
    }

    /// Reads a disk's info, with free space when mounted.
    /// - Parameter disk: The disk.
    private static func info(for disk: DADisk) -> DriveInfo? {
        // Its BSD name.
        guard let cName = DADiskGetBSDName(disk) else { return nil }
        // Its description.
        let description = DADiskCopyDescription(disk) as? [String: Any] ?? [:]
        // Parsed.
        var info = DriveInfo(bsdName: String(cString: cName), description: description)
        // Free space for mounted volumes.
        if let path = info.volumePath,
            let values = try? path.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        {
            // Free.
            info.freeBytes = values.volumeAvailableCapacity.map(Int64.init)
            // Total.
            info.totalBytes = values.volumeTotalCapacity.map(Int64.init) ?? info.totalBytes
        }
        // Done.
        return info
    }

    /// Handles a disk that appeared or changed (on `queue`).
    /// - Parameter disk: The disk.
    private func update(_ disk: DADisk) {
        // Its info.
        guard let info = Self.info(for: disk) else { return }
        // Mounted and shown.
        if info.isUserDrive, let path = info.volumePath?.path {
            // Already known.
            guard mounted[info.bsdName] == nil else { return }
            // Remember it.
            mounted[info.bsdName] = info
            // Mounted before we started.
            let existing = existingPaths.remove(path) != nil
            // Report.
            handler(.mounted(info, existing: existing))
        } else if let old = mounted.removeValue(forKey: info.bsdName) {
            // Unmounted, disk still attached.
            handler(.unmounted(bsdName: info.bsdName, name: old.name))
        }
    }

    /// Handles a disk that went away (on `queue`).
    /// - Parameter disk: The disk.
    private func remove(_ disk: DADisk) {
        // Its BSD name.
        guard let cName = DADiskGetBSDName(disk) else { return }
        // As a string.
        let bsdName = String(cString: cName)
        // Only volumes we showed.
        guard let old = mounted.removeValue(forKey: bsdName) else { return }
        // Removed while mounted.
        handler(.removed(bsdName: bsdName, name: old.name, wasMounted: true))
    }

    /// The appeared callback.
    private static let appeared: DADiskAppearedCallback = { disk, context in
        // Our monitor.
        guard let context else { return }
        // Handle.
        Unmanaged<DriveMonitor>.fromOpaque(context).takeUnretainedValue().update(disk)
    }

    /// The description-changed callback.
    private static let changed: DADiskDescriptionChangedCallback = { disk, _, context in
        // Our monitor.
        guard let context else { return }
        // Handle.
        Unmanaged<DriveMonitor>.fromOpaque(context).takeUnretainedValue().update(disk)
    }

    /// The disappeared callback.
    private static let disappeared: DADiskDisappearedCallback = { disk, context in
        // Our monitor.
        guard let context else { return }
        // Handle.
        Unmanaged<DriveMonitor>.fromOpaque(context).takeUnretainedValue().remove(disk)
    }
}

/// Finds and installs apps from mounted disk images (FILE-12).
enum DiskImageInstaller {
    /// Apps at the top of a volume (not inside folders, not hidden).
    /// - Parameter volume: The mount point.
    static func installableApps(in volume: URL) -> [URL] {
        // The top level.
        let contents =
            (try? FileManager.default.contentsOfDirectory(
                at: volume, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        // .app bundles that aren't links, by name.
        return contents.filter { url in
            // An app.
            guard url.pathExtension.lowercased() == "app" else { return false }
            // Not a symlink (the /Applications shortcut images carry is a folder link anyway).
            return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        }
        // Sorted.
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Errors from installing.
    enum InstallError: Error, Equatable {
        /// An app with that name is already installed and running.
        case running
        /// The copy failed.
        case copyFailed
    }

    /// Copies an app into a folder (Applications), replacing an older copy that isn't running.
    /// - Parameters:
    ///   - app: The app on the image.
    ///   - folder: The destination folder.
    ///   - isRunning: Whether an app at a path is running (checked before replacing).
    static func install(_ app: URL, into folder: URL, isRunning: (URL) -> Bool) throws -> URL {
        // Where it goes.
        let destination = folder.appending(path: app.lastPathComponent)
        // Already there.
        if FileManager.default.fileExists(atPath: destination.path) {
            // Never replace a running app.
            guard !isRunning(destination) else { throw InstallError.running }
            // Move the old one to the Trash (recoverable).
            try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
        }
        // Copy, keeping signatures and attributes.
        do {
            // Copy.
            try FileManager.default.copyItem(at: app, to: destination)
        } catch {
            // Explain.
            throw InstallError.copyFailed
        }
        // Done.
        return destination
    }
}
