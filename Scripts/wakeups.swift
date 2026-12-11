// Counts a process's wakeups with proc_pid_rusage, for Scripts/measure-idle.sh.
//
// `top`'s idle-wakeup column (and Activity Monitor's "Idle Wake Ups") counts only wakeups that
// bring the CPU out of package idle. On a Mac busy with other work that is almost never, so it
// reads 0 even for a process waking several times a second. The kernel's interrupt-wakeup count
// includes every timer and interrupt wakeup, busy Mac or not.
//
// Prints one line per sample: the running totals of interrupt wakeups and package-idle wakeups.
// The first sample is taken at once and the rest every <interval> seconds, matching `top -l`.
//
// Usage: wakeups <pid> <interval seconds> <samples>
// Built and run by Scripts/measure-idle.sh.

// Darwin provides proc_pid_rusage, mach_absolute_time and mach_wait_until.
import Darwin

/// The process ID, interval and sample count read from the command line.
struct Options {
    /// The process to sample.
    var pid: Int32
    /// Seconds between samples.
    var interval: Double
    /// How many samples to print.
    var samples: Int

    /// Reads the options from the arguments, or returns nil if any is missing or malformed.
    /// - Parameter arguments: The command line, starting with the tool's own path.
    init?(_ arguments: [String]) {
        // Exactly three arguments after the tool's path.
        guard arguments.count == 4 else { return nil }
        // A positive process ID.
        guard let pid = Int32(arguments[1]), pid > 0 else { return nil }
        // A positive interval.
        guard let interval = Double(arguments[2]), interval > 0 else { return nil }
        // At least one sample.
        guard let samples = Int(arguments[3]), samples > 0 else { return nil }
        // Keep the process ID.
        self.pid = pid
        // Keep the interval.
        self.interval = interval
        // Keep the sample count.
        self.samples = samples
    }
}

/// Reads the process's running wakeup totals, or returns nil if it's gone or can't be read.
/// - Parameter pid: The process to read.
/// - Returns: The interrupt wakeups and the package-idle wakeups since the process started.
func wakeups(of pid: Int32) -> (interrupt: UInt64, packageIdle: UInt64)? {
    // Version 2 of the usage record is the oldest one with both wakeup counts.
    var info = rusage_info_v2()
    // The call takes a pointer to the record typed as an opaque pointer, so rebind it.
    let result = withUnsafeMutablePointer(to: &info) { record in
        // View the record's address as the pointer the call expects.
        record.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { pointer in
            // Fill the record; returns 0 on success and -1 with errno set on failure.
            proc_pid_rusage(pid, RUSAGE_INFO_V2, pointer)
        }
    }
    // A failure means the process has gone or belongs to another user.
    guard result == 0 else { return nil }
    // Both running totals.
    return (info.ri_interrupt_wkups, info.ri_pkg_idle_wkups)
}

/// Converts seconds to mach absolute time units, which tick at a hardware-specific rate.
/// - Parameter seconds: The duration to convert.
/// - Returns: The same duration in mach ticks.
func machTicks(_ seconds: Double) -> UInt64 {
    // The ratio of nanoseconds to ticks for this Mac.
    var timebase = mach_timebase_info_data_t()
    // Fill in the ratio; it never fails.
    mach_timebase_info(&timebase)
    // Nanoseconds, then ticks: ns × denominator / numerator.
    return UInt64(seconds * 1_000_000_000 * Double(timebase.denom) / Double(timebase.numer))
}

// Read the options, or explain the usage and fail.
guard let options = Options(CommandLine.arguments) else {
    // The usage line goes to standard error.
    fputs("usage: wakeups <pid> <interval seconds> <samples>\n", stderr)
    // Exit code 2 for bad usage, like the script.
    exit(2)
}

// One interval in mach ticks.
let step = machTicks(options.interval)
// When the first sample is taken; later ones are due at fixed offsets from it, so they don't drift.
let start = mach_absolute_time()
// Take each sample.
for index in 0..<options.samples {
    // Every sample after the first waits for its slot.
    if index > 0 {
        // Sleep until this sample is due.
        mach_wait_until(start + UInt64(index) * step)
    }
    // Read the totals, or explain and fail if the process has gone or isn't ours.
    guard let totals = wakeups(of: options.pid) else {
        // The reason goes to standard error.
        fputs("error: can't read wakeups for pid \(options.pid); has it quit, or does another user own it?\n", stderr)
        // Exit code 2, like the script's other failures to measure.
        exit(2)
    }
    // One line: interrupt wakeups, then package-idle wakeups.
    print(totals.interrupt, totals.packageIdle)
    // Write it out now, so the script sees the lines even if this tool is stopped early.
    fflush(stdout)
}
