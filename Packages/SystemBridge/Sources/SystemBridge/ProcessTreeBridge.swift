// Darwin provides libproc and the names of terminals.
import Darwin
// Foundation provides strings from C.
import Foundation

/// What macOS knows about a running process: who started it, which terminal it's in and which folder.
/// Public calls only; most of them answer only for the user's own processes.
public enum ProcessTreeBridge {
    /// The basics of a process.
    /// - Parameter process: The process.
    private static func info(_ process: pid_t) -> proc_bsdinfo? {
        // Empty.
        var info = proc_bsdinfo()
        // Its size.
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        // Filled in completely, or the process is gone or someone else's.
        return proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    /// What anyone may know about a process, also about someone else's. Terminal starts its shells through
    /// "login", which belongs to the system; without this the way up would end there.
    /// - Parameter process: The process.
    private static func publicInfo(_ process: pid_t) -> proc_bsdshortinfo? {
        // Empty.
        var info = proc_bsdshortinfo()
        // Its size.
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        // Filled in completely, or the process is gone.
        return proc_pidinfo(process, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? info : nil
    }

    /// The process that started another one.
    /// - Parameter process: The process.
    public static func parent(of process: pid_t) -> pid_t? {
        // 0 and 1 are macOS itself.
        publicInfo(process).map { pid_t(bitPattern: $0.pbsi_ppid) }.flatMap { $0 > 1 ? $0 : nil }
    }

    /// A process and everyone above it, nearest first.
    /// - Parameter process: The process.
    public static func lineage(of process: pid_t) -> [pid_t] {
        // Itself first.
        var line = [process]
        // Up to the top; a loop can't happen, but a limit costs nothing.
        while line.count < 64, let last = line.last, let next = parent(of: last), !line.contains(next) {
            // One up.
            line.append(next)
        }
        // Everyone.
        return line
    }

    /// The terminal a process is in, like "/dev/ttys003".
    /// - Parameter process: The process.
    public static func terminal(of process: pid_t) -> String? {
        // Its number; all ones means none.
        guard let device = info(process)?.e_tdev, device != UInt32.max, device != 0 else { return nil }
        // Its name.
        guard let name = devname(dev_t(bitPattern: device), S_IFCHR) else { return nil }
        // As a path; unknown ones are called "??".
        let text = String(cString: name)
        // The path.
        return text.hasPrefix("tty") ? "/dev/" + text : nil
    }

    /// The folder a process works in.
    /// - Parameter process: The process.
    public static func workingDirectory(of process: pid_t) -> String? {
        // Empty.
        var info = proc_vnodepathinfo()
        // Its size.
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        // Filled in completely.
        guard proc_pidinfo(process, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        // The path, up to its zero.
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            // As text.
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        // None for a process without one.
        return path.isEmpty ? nil : path
    }

    /// Whether a process still runs.
    /// - Parameter process: The process.
    public static func isRunning(_ process: pid_t) -> Bool {
        // It's known.
        publicInfo(process) != nil
    }
}
