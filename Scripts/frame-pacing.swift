// Counts the frames the island misses, and how evenly it moves, as the display presents it.
//
// It records only the target app's windows in a strip at the top of the main display with
// ScreenCaptureKit, at the display's refresh rate, and toggles the island through the debug
// command channel. Each captured frame's summed alpha is the island's area. While the island
// moves fast (from its first change until 90 % of the way), every refresh should show a new area:
// a refresh with no new frame, or a frame with the same area, is a missed frame. Steps that zig-zag
// (bigger, smaller, bigger) instead of rising and falling smoothly are uneven frames: judder.
//
// Usage: frame-pacing <pid> [toggles] [gap seconds] [verbose]
// Built and run by Scripts/measure-frames.sh. Needs Screen Recording permission.

// AppKit provides NSScreen, for the refresh rate.
import AppKit
// CoreMedia provides CMSampleBuffer and CMTime.
import CoreMedia
// ScreenCaptureKit records the app's windows.
import ScreenCaptureKit

/// One captured frame: when it reached the screen and how much of the strip the island covered.
struct Sample {
    /// When the frame was displayed, in mach absolute time.
    var time: UInt64
    /// The summed alpha of the strip, in fully covered pixels.
    var area: Double
}

/// Receives captured frames and keeps their display time and area.
final class Collector: NSObject, SCStreamOutput, @unchecked Sendable {
    /// Guards `samples`, which the capture queue writes and the main task reads.
    private let lock = NSLock()
    /// Every complete frame so far.
    private var samples: [Sample] = []

    /// Called by ScreenCaptureKit for each captured frame.
    /// - Parameters:
    ///   - stream: The capture stream.
    ///   - buffer: The frame.
    ///   - type: Screen, audio or microphone.
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Only screen frames matter here.
        guard type == .screen,
            // The frame's attachments hold its status and display time.
            let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            // There's one dictionary per frame.
            let info = attachments.first,
            // The frame's status.
            let rawStatus = info[.status] as? Int,
            // Idle frames repeat an unchanged screen; only complete ones carry new content.
            SCFrameStatus(rawValue: rawStatus) == .complete,
            // When the frame reached the screen.
            let time = info[.displayTime] as? UInt64,
            // The pixels.
            let pixels = CMSampleBufferGetImageBuffer(buffer)
        else { return }
        // Map the pixels for reading.
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        // Unmap them when done.
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        // The first byte.
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        // Bytes per row, padding included.
        let rowBytes = CVPixelBufferGetBytesPerRow(pixels)
        // Width in pixels.
        let width = CVPixelBufferGetWidth(pixels)
        // Height in pixels.
        let height = CVPixelBufferGetHeight(pixels)
        // Read as bytes.
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        // The alpha total.
        var sum = 0
        // Every row.
        for y in 0..<height {
            // The row's first byte.
            let row = bytes + y * rowBytes
            // BGRA: alpha is the fourth byte of each pixel.
            var x = 3
            // Every pixel in the row.
            while x < width * 4 {
                // Add its alpha.
                sum += Int(row[x])
                // Next pixel.
                x += 4
            }
        }
        // Store the frame.
        lock.withLock { samples.append(Sample(time: time, area: Double(sum) / 255)) }
    }

    /// The frames so far, oldest first.
    func snapshot() -> [Sample] {
        // Copy under the lock and sort by display time.
        lock.withLock { samples.sorted { $0.time < $1.time } }
    }
}

/// What one transition looked like on screen.
struct TransitionResult {
    /// Opening (the area grew) or closing.
    var opens: Bool
    /// Milliseconds from the command to the first changed frame.
    var startLatency: Double
    /// Refreshes from the first change until 90 % of the way.
    var refreshes: Int
    /// Refreshes in that span that showed no new frame or an unchanged area.
    var missed: Int
    /// Frames in that span whose step zig-zags against its neighbours'.
    var uneven: Int
    /// The area steps, per refresh, for the verbose listing.
    var steps: [Double]
}

/// Measures one transition from the frames between its command and the next.
/// - Parameters:
///   - frames: The frames after the command, oldest first.
///   - before: The last frame before the command.
///   - command: When the command was posted, in nanoseconds.
///   - refresh: One refresh interval, in nanoseconds.
///   - nanoseconds: Converts mach time to nanoseconds.
func measure(
    frames: [Sample], before: Sample, command: Double, refresh: Double, nanoseconds: (UInt64) -> Double
) -> TransitionResult? {
    // The last frame shows where the island ended up.
    guard let last = frames.last else { return nil }
    // The total change in area.
    let total = last.area - before.area
    // Too small to be a transition.
    guard abs(total) > 100 else { return nil }
    // The first frame that moved noticeably.
    guard let first = frames.firstIndex(where: { abs($0.area - before.area) > 0.002 * abs(total) }),
        // The first frame 90 % of the way there.
        let end = frames.firstIndex(where: { ($0.area - before.area) / total >= 0.9 })
    else { return nil }
    // The frame before the first move, to measure its step from.
    var previous = first > 0 ? frames[first - 1] : before
    // Refreshes covered so far.
    var refreshes = 0
    // Missed refreshes so far.
    var missed = 0
    // Area change per refresh, one entry per frame.
    var steps: [Double] = []
    // Walk the fast phase.
    for index in first...end {
        // This frame.
        let frame = frames[index]
        // Refreshes since the previous frame: 1 when nothing was missed.
        let elapsed = max(1, Int(((nanoseconds(frame.time) - nanoseconds(previous.time)) / refresh).rounded()))
        // The first frame's own gap is start latency, not a miss.
        if index > first {
            // Refreshes with no new frame.
            missed += elapsed - 1
            // A new frame with an unchanged area missed its refresh too.
            if frame.area == previous.area { missed += 1 }
            // Count the refreshes.
            refreshes += elapsed
        } else {
            // The first frame is one refresh.
            refreshes += 1
        }
        // The step per refresh, signed so a close's steps are positive too.
        steps.append((frame.area - previous.area) / Double(elapsed) * (total > 0 ? 1 : -1))
        // Move on.
        previous = frame
    }
    // Zig-zag steps: the step changes direction twice in a row and sits far from its neighbours' mean.
    var uneven = 0
    // Interior steps only.
    if steps.count >= 3 {
        // Each interior step.
        for index in 1..<(steps.count - 1) {
            // The change into this step.
            let into = steps[index] - steps[index - 1]
            // The change out of it.
            let out = steps[index + 1] - steps[index]
            // How far it sits from a straight line between its neighbours.
            let swing = abs(steps[index] - (steps[index - 1] + steps[index + 1]) / 2)
            // A peak or dip bigger than a tenth of the step itself.
            if into * out < 0 && swing > 0.1 * abs(steps[index]) { uneven += 1 }
        }
    }
    // Milliseconds from the command to the first move.
    let latency = (nanoseconds(frames[first].time) - command) / 1e6
    // Report.
    return TransitionResult(
        opens: total > 0, startLatency: latency, refreshes: refreshes, missed: missed, uneven: uneven, steps: steps)
}

/// The median of some numbers, or 0 when there are none.
/// - Parameter values: The numbers.
func median(_ values: [Double]) -> Double {
    // Sorted copy.
    let sorted = values.sorted()
    // Nothing to report.
    guard !sorted.isEmpty else { return 0 }
    // The middle index.
    let middle = sorted.count / 2
    // Odd: the middle one; even: the mean of the middle two.
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}

/// The command-line arguments.
let arguments = CommandLine.arguments
// A process ID is required.
guard arguments.count > 1, let pid = Int32(arguments[1]) else {
    // Say how to call it.
    print("usage: frame-pacing <pid> [toggles] [gap seconds] [verbose]")
    // Fail.
    exit(2)
}
/// How many toggles to send.
let toggles = arguments.count > 2 ? Int(arguments[2]) ?? 10 : 10
/// Seconds between toggles.
let gap = arguments.count > 3 ? Double(arguments[3]) ?? 2.3 : 2.3
/// Whether to list every step.
let verbose = arguments.count > 4
/// Converts mach time to nanoseconds.
var timebase = mach_timebase_info_data_t()
// Read the conversion factors.
mach_timebase_info(&timebase)
/// Mach time in nanoseconds.
/// - Parameter time: Mach absolute time.
func nanoseconds(_ time: UInt64) -> Double {
    // Scale by the timebase.
    Double(time) * Double(timebase.numer) / Double(timebase.denom)
}
/// The main display's refresh rate, in frames per second.
let refreshRate = Double(NSScreen.screens.first?.maximumFramesPerSecond ?? 60)
/// One refresh, in nanoseconds.
let refresh = 1e9 / refreshRate
/// Signals the end of the run.
let done = DispatchSemaphore(value: 0)
/// The process's exit status: 1 when the median misses more than the budget allows.
nonisolated(unsafe) var status: Int32 = 0

// The capture and the commands run off the main thread, which waits below.
Task.detached {
    // Any failure is reported at the end.
    do {
        // What's on screen.
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // A freshly built app can take a few seconds to put its first window up: wait up to 10 s.
        for _ in 0..<20 where !content.applications.contains(where: { $0.processID == pid }) {
            // Half a second between looks.
            try await Task.sleep(for: .milliseconds(500))
            // Look again.
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
        // The main display, where the island under test lives.
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            // Nothing to record.
            throw CocoaError(.featureUnsupported)
        }
        // The app under test.
        guard let app = content.applications.first(where: { $0.processID == pid }) else {
            // Wrong process, or it never put a window on screen.
            throw CocoaError(.fileNoSuchFile)
        }
        // Only that app's windows, so other apps' changes don't count.
        let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        // The capture settings.
        let configuration = SCStreamConfiguration()
        // A strip wide and tall enough for the open panel.
        let stripWidth = 720.0
        // Its height.
        let stripHeight = 280.0
        // Centred at the top of the display, in points.
        configuration.sourceRect = CGRect(
            x: Double(display.width) / 2 - stripWidth / 2, y: 0, width: stripWidth, height: stripHeight)
        // One pixel per point keeps the sums fast.
        configuration.width = Int(stripWidth)
        // Same for the height.
        configuration.height = Int(stripHeight)
        // Ask for more than the display shows, so no refresh is skipped by the capture itself.
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(refreshRate * 2))
        // Room for frames while the collector sums one.
        configuration.queueDepth = 8
        // The pointer isn't part of the island.
        configuration.showsCursor = false
        // Alpha is the fourth byte.
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        // Collects the frames.
        let collector = Collector()
        // The stream.
        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        // Deliver frames on a queue of their own.
        try stream.addStreamOutput(collector, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
        // Start recording.
        try await stream.startCapture()
        // Let the capture settle.
        try await Task.sleep(for: .seconds(1))
        // When each command was posted.
        var commands: [UInt64] = []
        // Toggle the island repeatedly.
        for _ in 0..<toggles {
            // Note the time.
            commands.append(mach_absolute_time())
            // The same command Scripts/island-command.sh sends.
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("io.github.zakiaminn.betternotchout.debug"), object: "toggle", userInfo: nil,
                deliverImmediately: true)
            // Let it finish and rest.
            try await Task.sleep(for: .seconds(gap))
        }
        // Stop recording.
        try await stream.stopCapture()
        // Everything captured.
        let samples = collector.snapshot()
        // The results.
        var results: [TransitionResult] = []
        // The table's heading.
        print(String(format: "refresh rate %.0f Hz", refreshRate))
        // Column names.
        print(" #  kind   start ms  refreshes  missed  uneven")
        // Each command.
        for (index, command) in commands.enumerated() {
            // The next command, or the end of the recording.
            let next = index + 1 < commands.count ? commands[index + 1] : UInt64.max
            // The frame on screen when the command went out.
            guard let before = samples.last(where: { $0.time <= command }) else { continue }
            // The frames until the next command.
            let frames = samples.filter { $0.time > command && $0.time < next }
            // Measure, or say why not.
            guard
                let result = measure(
                    frames: frames, before: before, command: nanoseconds(command), refresh: refresh,
                    nanoseconds: nanoseconds)
            else {
                // Nothing visible moved.
                print(String(format: "%2d  no motion captured", index + 1))
                // Next.
                continue
            }
            // Keep it.
            results.append(result)
            // One row.
            print(
                String(
                    format: "%2d  %@  %8.1f  %9d  %6d  %6d", index + 1, result.opens ? "open " : "close",
                    result.startLatency, result.refreshes, result.missed, result.uneven))
            // The per-refresh steps, when asked.
            if verbose {
                // Rounded to whole pixels.
                print("    steps: " + result.steps.map { String(format: "%.0f", $0) }.joined(separator: " "))
            }
        }
        // Medians across all transitions.
        let missedMedian = median(results.map { Double($0.missed) })
        // The judder median.
        let unevenMedian = median(results.map { Double($0.uneven) })
        // The latency median.
        let latencyMedian = median(results.map(\.startLatency))
        // The summary.
        print(
            String(
                format: "median: %g missed, %g uneven, %.1f ms to start (%d transitions)", missedMedian, unevenMedian,
                latencyMedian, results.count))
        // The budget allows at most 2 dropped frames per transition.
        if missedMedian > 2 || results.isEmpty { status = 1 }
    } catch {
        // Report the failure.
        print("error: \(error)")
        // And fail.
        status = 2
    }
    // Let the main thread exit.
    done.signal()
}
// Wait for the task.
done.wait()
// Exit with the result.
exit(status)
