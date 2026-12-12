// Foundation provides numbers.
import Foundation
// Observation redraws the island.
import Observation

/// What the island shows while dictating.
@MainActor
@Observable
final class DictationModel {
    /// Where a dictation is.
    enum Phase: Equatable {
        /// None is going on.
        case idle
        /// Asking for permissions.
        case preparing
        /// The microphone is on.
        case listening
        /// The last words are being worked out.
        case finishing
    }

    /// Where it is now.
    var phase = Phase.idle
    /// What was understood so far.
    var text = ""
    /// How loud it is, from 0 to 1.
    var level = 0.0
}
