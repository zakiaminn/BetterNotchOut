// Darwin provides processes and their sockets.
import Darwin
// Foundation provides paths.
import Foundation

/// A program waiting for connections on a TCP port.
public struct ListeningPort: Equatable, Hashable, Sendable, Identifiable {
    /// The port.
    public let port: Int
    /// The program's process ID.
    public let processID: pid_t
    /// The program's name.
    public let name: String
    /// Where the program is, or "" when unknown.
    public let path: String
    /// Whether other machines can reach it; false when it only listens on this Mac.
    public let isExposed: Bool

    /// Describes a listener.
    /// - Parameters:
    ///   - port: The port.
    ///   - processID: The program's process ID.
    ///   - name: Its name.
    ///   - path: Where it is.
    ///   - isExposed: Whether other machines can reach it.
    public init(port: Int, processID: pid_t, name: String, path: String = "", isExposed: Bool = false) {
        // Kept.
        self.port = port
        // Kept.
        self.processID = processID
        // Kept.
        self.name = name
        // Kept.
        self.path = path
        // Kept.
        self.isExposed = isExposed
    }

    /// One program can listen on several ports, and one port can have several programs.
    public var id: String {
        // Both.
        "\(processID):\(port)"
    }

    /// Joins the entries of one program on one port (IPv4 and IPv6 are separate sockets).
    /// - Parameter entries: Every socket.
    /// - Returns: One entry each, by port.
    public static func merged(_ entries: [ListeningPort]) -> [ListeningPort] {
        // By program and port.
        Dictionary(grouping: entries, by: \.id).values.compactMap { group in
            // Any of them.
            group.first.map { first in
                // Reachable if one of its sockets is.
                ListeningPort(
                    port: first.port, processID: first.processID, name: first.name, path: first.path,
                    isExposed: group.contains(where: \.isExposed))
            }
        }
        // In order.
        .sorted { ($0.port, $0.processID) < ($1.port, $1.processID) }
    }
}

/// Lists listening ports and stops their owners.
public protocol ListeningPortReading: Sendable {
    /// Every TCP listener of the user's own programs, by port.
    func listeners() async -> [ListeningPort]
    /// Asks a program to quit, or ends it at once.
    /// - Parameters:
    ///   - listener: The listener; nothing happens if its program is gone.
    ///   - force: End it at once instead of asking.
    /// - Returns: Whether macOS passed it on.
    func stop(_ listener: ListeningPort, force: Bool) async -> Bool
}

/// Listening ports through libproc. Public API; macOS only describes the user's own programs.
public actor ListeningPortsBridge: ListeningPortReading {
    /// Creates a reader.
    public init() {}

    /// Every TCP listener of the user's own programs, by port.
    public func listeners() -> [ListeningPort] {
        // How many programs there are, with room for new ones.
        let count = Int(proc_listallpids(nil, 0)) + 64
        // Nothing to list.
        guard count > 64 else { return [] }
        // Room for them.
        var identifiers = [pid_t](repeating: 0, count: count)
        // Listed.
        let listed = proc_listallpids(&identifiers, Int32(count * MemoryLayout<pid_t>.stride))
        // Each one's listeners.
        return ListeningPort.merged(identifiers.prefix(Int(max(listed, 0))).filter { $0 > 0 }.flatMap(Self.listeners))
    }

    /// Asks a program to quit, or ends it at once.
    /// - Parameters:
    ///   - listener: The listener.
    ///   - force: End it at once.
    public func stop(_ listener: ListeningPort, force: Bool) -> Bool {
        // Still the same program: process IDs are used again.
        guard listener.processID > 1, Self.path(of: listener.processID) == listener.path else { return false }
        // Passed on.
        return kill(listener.processID, force ? SIGKILL : SIGTERM) == 0
    }

    /// One program's listeners.
    /// - Parameter identifier: Its process ID.
    private static func listeners(of identifier: pid_t) -> [ListeningPort] {
        // How much room its open files need.
        let size = proc_pidinfo(identifier, PROC_PIDLISTFDS, 0, nil, 0)
        // Another user's, or none open.
        guard size > 0 else { return [] }
        // Room for them.
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
        // Listed.
        let used = proc_pidinfo(identifier, PROC_PIDLISTFDS, 0, &files, size)
        // The listening ones.
        let ports = files.prefix(Int(max(used, 0)) / MemoryLayout<proc_fdinfo>.stride).compactMap { file in
            // Only sockets.
            file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) ? port(of: file.proc_fd, in: identifier) : nil
        }
        // Most programs have none, so their names aren't looked up.
        guard !ports.isEmpty else { return [] }
        // Where it is.
        let path = path(of: identifier)
        // Its file's name.
        let name = (path as NSString).lastPathComponent
        // Together.
        return ports.map {
            ListeningPort(port: $0.port, processID: identifier, name: name, path: path, isExposed: $0.isExposed)
        }
    }

    /// The port a socket listens on, or nil when it doesn't.
    /// - Parameters:
    ///   - descriptor: The socket's number in its program.
    ///   - identifier: The program.
    private static func port(of descriptor: Int32, in identifier: pid_t) -> (port: Int, isExposed: Bool)? {
        // The socket.
        var info = socket_fdinfo()
        // Its size.
        let size = Int32(MemoryLayout<socket_fdinfo>.stride)
        // Asked.
        guard proc_pidfdinfo(identifier, descriptor, PROC_PIDFDSOCKETINFO, &info, size) == size else { return nil }
        // TCP, and waiting for connections.
        guard info.psi.soi_kind == Int32(SOCKINFO_TCP), info.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
        else { return nil }
        // Its address.
        let address = info.psi.soi_proto.pri_tcp.tcpsi_ini
        // The port, which the network writes high byte first.
        let port = Int(UInt16(truncatingIfNeeded: address.insi_lport).byteSwapped)
        // Where it listens.
        let isLocal: Bool
        // IPv6.
        if Int32(address.insi_vflag) & INI_IPV6 != 0 {
            // The address's 16 bytes.
            let bytes = withUnsafeBytes(of: address.insi_laddr.ina_6) { Array($0) }
            // "::1": all zero, then one.
            isLocal = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
        } else {
            // The address's first byte; 127 is this Mac.
            let bytes = withUnsafeBytes(of: address.insi_laddr.ina_46.i46a_addr4) { Array($0) }
            // This Mac only.
            isLocal = bytes.first == 127
        }
        // Found.
        return (port, !isLocal)
    }

    /// Where a program is, or "".
    /// - Parameter identifier: Its process ID.
    private static func path(of identifier: pid_t) -> String {
        // Room for the longest.
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        // Asked.
        let length = proc_pidpath(identifier, &buffer, UInt32(buffer.count))
        // As text.
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : ""
    }
}

/// Listening ports held in memory, for tests.
public actor MemoryListeningPorts: ListeningPortReading {
    /// The listeners.
    public private(set) var current: [ListeningPort]
    /// Every stop, in order.
    public private(set) var stops: [Stop] = []
    /// Programs that ignore being asked to quit.
    private let stubborn: Set<pid_t>

    /// One stop.
    public struct Stop: Equatable, Sendable {
        /// The program.
        public let processID: pid_t
        /// Whether it was ended at once.
        public let force: Bool

        /// Describes a stop.
        /// - Parameters:
        ///   - processID: The program.
        ///   - force: Whether it was ended at once.
        public init(processID: pid_t, force: Bool) {
            // Kept.
            self.processID = processID
            // Kept.
            self.force = force
        }
    }

    /// Creates listeners.
    /// - Parameters:
    ///   - listeners: The listeners.
    ///   - stubborn: Programs that ignore being asked to quit.
    public init(_ listeners: [ListeningPort], stubborn: Set<pid_t> = []) {
        // Kept.
        current = listeners
        // Kept.
        self.stubborn = stubborn
    }

    /// The listeners.
    public func listeners() -> [ListeningPort] {
        // As given.
        current
    }

    /// Remembers a stop and takes the program's listeners away unless it's stubborn.
    /// - Parameters:
    ///   - listener: The listener.
    ///   - force: End it at once.
    public func stop(_ listener: ListeningPort, force: Bool) -> Bool {
        // Remembered.
        stops.append(Stop(processID: listener.processID, force: force))
        // Gone, unless it only listens to force.
        if force || !stubborn.contains(listener.processID) {
            // Every port it had.
            current.removeAll { $0.processID == listener.processID }
        }
        // Passed on.
        return true
    }
}
