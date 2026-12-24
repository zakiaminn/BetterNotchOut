// Foundation provides TimeInterval.
import Foundation
// NotchKit knows what the user is doing.
import NotchKit

/// The real idle and quiet checks.
@MainActor
struct SystemBreakConditions: BreakConditions {
    /// Asks macOS.
    private let moment = SystemMoment()

    /// Seconds since the last keyboard or mouse input.
    var idleSeconds: TimeInterval {
        // As macOS counts them.
        moment.idleSeconds
    }

    /// Whether a break would come at a bad time.
    func isQuietTime() async -> Bool {
        // A call, something in full screen or a slideshow.
        await moment.isQuietTime()
    }
}
