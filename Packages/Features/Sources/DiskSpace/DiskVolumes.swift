// Foundation provides the volume list.
import Foundation

/// One disk and how full it is.
struct DiskVolume: Equatable, Identifiable, Sendable {
    /// Where it's mounted.
    let path: String
    /// Its name.
    let name: String
    /// Its size in bytes.
    let total: UInt64
    /// What can still be written, counting what macOS clears by itself when it's needed.
    let free: UInt64
    /// Whether the Mac started from it.
    let isBoot: Bool
    /// Whether it can be ejected.
    let isEjectable: Bool

    /// The mount point is the key.
    var id: String { path }

    /// How full it is, 0…1.
    var usedShare: Double {
        // An unreadable disk counts as empty.
        total == 0 ? 0 : 1 - min(Double(free) / Double(total), 1)
    }
}

/// Lists disks and ejects them.
protocol VolumeReading: Sendable {
    /// The disks: the one the Mac started from, then externals by name.
    func volumes() async -> [DiskVolume]
    /// Ejects one.
    /// - Parameter volume: The disk.
    func eject(_ volume: DiskVolume) async throws
}

/// Reads the mounted disks through Foundation. Network volumes are left out: asking a server that
/// went away can hang for minutes.
actor SystemVolumes: VolumeReading {
    /// What's read about each disk.
    private static let keys: Set<URLResourceKey> = [
        .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey, .volumeIsEjectableKey,
        .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsReadOnlyKey,
    ]

    /// The disks: the one the Mac started from, then externals by name.
    func volumes() -> [DiskVolume] {
        // Everything Finder would show.
        let urls =
            FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: Array(Self.keys), options: .skipHiddenVolumes) ?? []
        // Each one described.
        return urls.compactMap(Self.describe).sorted { first, second in
            // The boot disk first, then by name.
            first.isBoot != second.isBoot
                ? first.isBoot : first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    /// Ejects a disk with everything on it.
    /// - Parameter volume: The disk.
    func eject(_ volume: DiskVolume) async throws {
        // macOS refuses while files on it are open, and says so.
        try await FileManager.default.unmountVolume(
            at: URL(fileURLWithPath: volume.path), options: [.allPartitionsAndEjectDisk, .withoutUI])
    }

    /// Describes a mounted disk, or nil for one that isn't a disk of this Mac.
    /// - Parameter url: Where it's mounted.
    private static func describe(_ url: URL) -> DiskVolume? {
        // Its properties.
        guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsLocal == true,
            let total = values.volumeTotalCapacity, total > 0
        else { return nil }
        // The room macOS would make; external disks often don't say, then what's free right now.
        let roomy = values.volumeAvailableCapacityForImportantUsage ?? 0
        // The larger of both.
        let free = max(roomy, Int64(values.volumeAvailableCapacity ?? 0))
        // The one at the root.
        let isBoot = url.path == "/"
        // Described.
        return DiskVolume(
            path: url.path, name: values.volumeName ?? url.lastPathComponent, total: UInt64(total),
            free: UInt64(max(free, 0)), isBoot: isBoot,
            isEjectable: !isBoot
                && (values.volumeIsEjectable == true || values.volumeIsRemovable == true
                    || values.volumeIsInternal == false)
        )
    }
}

/// Disks in memory, for tests.
actor MemoryVolumes: VolumeReading {
    /// The disks.
    private var current: [DiskVolume]

    /// Creates the list.
    /// - Parameter volumes: The disks.
    init(_ volumes: [DiskVolume]) {
        // Kept.
        current = volumes
    }

    /// The disks.
    func volumes() -> [DiskVolume] {
        // As they are.
        current
    }

    /// Takes a disk away.
    /// - Parameter volume: The disk.
    func eject(_ volume: DiskVolume) throws {
        // One that's busy stays.
        guard volume.isEjectable else { throw CocoaError(.fileWriteUnknown) }
        // Gone.
        current.removeAll { $0.id == volume.id }
    }
}
