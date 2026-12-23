// CoreGraphics provides rectangles.
import CoreGraphics
// Foundation provides dates and time.
import Foundation
// SystemBridge provides the numbers that describe a face.
import SystemBridge

/// What one camera frame says. Only these numbers leave the camera's queue; the picture itself is gone
/// once they are taken.
struct FaceSample: Sendable, Equatable {
    /// One face.
    struct Face: Sendable, Equatable {
        /// Where it is, as shares of the frame.
        var box: CGRect
        /// The numbers that describe it; nil when they couldn't be computed.
        var print: FacePrint?
        /// How far the head is turned to a side, in radians.
        var yaw: Double
        /// How far it's tilted up or down, in radians.
        var pitch: Double
        /// How open the eyes are: their height divided by their width, averaged. Nil when they weren't
        /// found.
        var eyesOpen: Double?
        /// How far the nose is from the middle between the eyes, measured in distances between the eyes.
        /// It moves when a real head turns, and stays when a flat picture does. Nil when it wasn't found.
        var noseOffset: Double?
        /// How sharp and well lit the face is, from 0 to 1; nil when nobody asked.
        var quality: Double?
    }

    /// When it was taken, in seconds.
    var time: TimeInterval
    /// How bright the picture is, from 0 to 1.
    var brightness: Double
    /// The face that's clearly the nearest; nil when there's none, or when two are equally near.
    var face: Face?
    /// Whether several faces are equally near.
    var hasSeveral = false
    /// Whether the face is inside a rectangle, like one on a phone, a tablet or a print.
    var isFramed = false
}

/// Which camera it is, in a way that stays the same when it's plugged in again.
struct FaceCameraID: Codable, Sendable, Equatable {
    /// The one device.
    let device: String
    /// Its kind.
    let model: String
    /// Whether it's built into this Mac. Nobody can unplug that one and put something else there, so
    /// another camera that claims its number isn't the same.
    let isOwn: Bool
}

/// A face as it was scanned at setup, and with which camera. It's kept in the Keychain, and it's of no use
/// on another Mac.
struct FaceTemplate: Codable, Sendable, Equatable {
    /// How many of the closest prints count for a comparison.
    private static let counted = 2

    /// Several prints, from different angles.
    let prints: [FacePrint]
    /// When it was scanned.
    let created: Date
    /// The camera it was scanned with. Scans at the lock screen use this one or the Mac's own.
    let camera: FaceCameraID

    /// Whether it's what a finished setup leaves: every pose, computed in one way. Anything else is refused,
    /// so a file with a single print that fits everybody is no face.
    var isComplete: Bool {
        // As many as the setup takes.
        guard prints.count == FaceEnrollment.printsNeeded, let first = prints.first else { return false }
        // All of one kind, and made of real numbers.
        return prints.allSatisfy { print in
            // The same version and length, comparable with itself.
            print.revision == first.revision && print.values.count == first.values.count
                && print.similarity(to: print) != nil
        }
    }

    /// How similar a face is, from -1 to 1: the average of the closest prints, so one lucky one isn't
    /// enough.
    /// - Parameter print: The face to compare.
    /// - Returns: Nil when macOS computes faces in another way since the setup.
    func similarity(to print: FacePrint) -> Double? {
        // To its own prints.
        Self.similarity(of: print, to: prints)
    }

    /// How similar a face is to some prints.
    /// - Parameters:
    ///   - print: The face to compare.
    ///   - prints: What to compare it with.
    /// - Returns: Nil when they were all computed in another way.
    static func similarity(of print: FacePrint, to prints: [FacePrint]) -> Double? {
        // Every comparison that's possible, the closest first.
        let all = prints.compactMap { $0.similarity(to: print) }.sorted(by: >).prefix(counted)
        // None: another revision.
        guard !all.isEmpty else { return nil }
        // Their average.
        return Double(all.reduce(0, +)) / Double(all.count)
    }
}

/// How sure a match has to be.
enum FaceStrictness {
    /// The similarity the loosest setting asks for. Well above what two strangers reach.
    static let loosest = 0.88
    /// The similarity the strictest setting asks for.
    static let strictest = 0.95

    /// The similarity a position of the slider asks for.
    /// - Parameter position: From 0 (loosest) to 1 (strictest). Anything else counts as the nearer end.
    static func threshold(_ position: Double) -> Double {
        // A broken number is as strict as it gets.
        guard position.isFinite else { return strictest }
        // In between.
        return loosest + (strictest - loosest) * min(max(position, 0), 1)
    }
}
