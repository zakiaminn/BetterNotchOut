// CoreGraphics provides rectangles.
import CoreGraphics
// Foundation provides dates and time.
import Foundation
// SystemBridge provides the numbers that describe a face.
import SystemBridge

/// The guided scan at setup: the face from the front, from both sides, with the chin up and down, and at
/// the end a blink. Pure, like the scan itself.
struct FaceEnrollment {
    /// What the user is asked to do.
    enum Pose: Int, CaseIterable, Sendable {
        /// Look at the camera.
        case front
        /// Turn the head to a side, whichever.
        case side
        /// To the other one.
        case otherSide
        /// Lift or lower the chin.
        case chin
        /// The other way.
        case otherChin
        /// Look at the camera and blink.
        case blink
    }

    /// Why the last frame wasn't used.
    enum Hint: Equatable, Sendable {
        /// There's no face.
        case noFace
        /// There are two.
        case several
        /// The face is too small.
        case tooFar
        /// It's too dark.
        case tooDark
        /// The picture is blurred.
        case blurry
        /// The face isn't the one from the beginning.
        case otherFace
        /// The face is on a screen or a print.
        case picture
        /// It's fine, but not in the pose that's asked for.
        case pose
    }

    /// How many prints each pose gives.
    static let printsPerPose = 3
    /// How many there are in the end: every pose but the blink.
    static let printsNeeded = printsPerPose * (Pose.allCases.count - 1)
    /// The narrowest face, as a share of the picture's width.
    static let narrowest = 0.13
    /// The darkest picture.
    static let darkest = 0.1
    /// The worst quality.
    static let worst = 0.25
    /// How similar a face from the side has to be to the one from the front.
    static let sameFace = 0.75
    /// How far the head may be turned or tilted when looking at the camera, in radians.
    static let straight = 0.2
    /// How far a turn has to go, in radians: about fourteen degrees.
    static let turned = 0.24
    /// How far a tilt has to go, in radians: about nine degrees.
    static let tilted = 0.16
    /// The time between two prints of the same pose, so they aren't all the same, in seconds.
    static let pause: TimeInterval = 0.25
    /// How long to wait for a blink. Without one the setup goes on: turning the head works as well.
    static let blinkLength: TimeInterval = 12

    /// What's asked for; nil once everything is done.
    private(set) var pose: Pose? = .front
    /// Why the last frame wasn't used; nil when it was.
    private(set) var hint: Hint?
    /// The prints so far.
    private(set) var prints: [FacePrint] = []
    /// Whether a blink was seen.
    private(set) var sawBlink = false
    /// How many prints the current pose has.
    private var taken = 0
    /// When the last print was taken.
    private var lastPrint: TimeInterval = 0
    /// The head's usual angles, from the front.
    private var usual = (yaw: 0.0, pitch: 0.0)
    /// Which side was first: 1 or -1.
    private var firstSide = 0.0
    /// Which way the chin went first: 1 or -1.
    private var firstTilt = 0.0
    /// The face during the last step.
    private var track = FaceTrack()
    /// When the last step began.
    private var blinkStarted: TimeInterval?

    /// How far the scan is, from 0 to 1.
    var progress: Double {
        // Everything.
        guard let pose else { return 1 }
        // The finished poses and a part of this one.
        return (Double(pose.rawValue) + Double(taken) / Double(Self.printsPerPose)) / Double(Pose.allCases.count)
    }

    /// The finished template; nil until everything is done.
    /// - Parameters:
    ///   - date: The time.
    ///   - camera: The camera it was scanned with.
    func template(at date: Date, camera: FaceCameraID) -> FaceTemplate? {
        // All poses.
        guard pose == nil else { return nil }
        // The template.
        let template = FaceTemplate(prints: prints, created: date, camera: camera)
        // All computed in the same way.
        return template.isComplete ? template : nil
    }

    /// Looks at one frame.
    /// - Parameter sample: The frame.
    mutating func take(_ sample: FaceSample) {
        // It's done.
        guard let pose else { return }
        // Not usable.
        if let problem = problem(with: sample) {
            // Said.
            hint = problem
            // The blink needs a face that stays.
            track.add(nil, at: sample.time, similarity: 0)
            // Even so, the last step doesn't last forever.
            if pose == .blink { waitForBlink(at: sample.time) }
            // Next frame.
            return
        }
        // There's a face with a print, or there would be a problem.
        guard let face = sample.face, let print = face.print else { return }
        // The last step looks for something else.
        if pose == .blink {
            // How similar it is to the face so far.
            let similarity = FaceTemplate.similarity(of: print, to: prints) ?? 0
            // Followed.
            track.add(face, at: sample.time, similarity: similarity)
            // Seen.
            sawBlink = FaceLiveness.hasBlink(track, threshold: FaceStrictness.loosest)
            // Fine so far.
            hint = nil
            // Done, or go on.
            if sawBlink { self.pose = nil } else { waitForBlink(at: sample.time) }
            // Next frame.
            return
        }
        // Not in the pose yet.
        guard isInPose(face, pose) else {
            // Said.
            hint = .pose
            // Next frame.
            return
        }
        // Fine.
        hint = nil
        // Not twice the same picture.
        guard taken == 0 || sample.time - lastPrint >= Self.pause else { return }
        // Kept.
        prints.append(print)
        // Counted.
        taken += 1
        // Remembered.
        lastPrint = sample.time
        // What's usual for this head and this camera.
        if pose == .front {
            // The average so far.
            let count = Double(taken)
            // Turned.
            usual.yaw += (face.yaw - usual.yaw) / count
            // Tilted.
            usual.pitch += (face.pitch - usual.pitch) / count
        }
        // Which side it was.
        if pose == .side { firstSide = face.yaw > usual.yaw ? 1 : -1 }
        // Which way it went.
        if pose == .chin { firstTilt = face.pitch > usual.pitch ? 1 : -1 }
        // Enough of this one.
        if taken >= Self.printsPerPose {
            // The next.
            self.pose = Pose(rawValue: pose.rawValue + 1)
            // From nothing.
            taken = 0
        }
    }

    /// What's wrong with a frame.
    /// - Parameter sample: The frame.
    private func problem(with sample: FaceSample) -> Hint? {
        // Two people.
        if sample.hasSeveral { return .several }
        // A phone or a photo.
        if sample.isFramed { return .picture }
        // Nobody.
        guard let face = sample.face, let print = face.print else {
            // Too dark to see, or really nobody.
            return sample.brightness < Self.darkest ? .tooDark : .noFace
        }
        // Too far away for a good print.
        if face.box.width < Self.narrowest { return .tooFar }
        // Too dark for one.
        if sample.brightness < Self.darkest { return .tooDark }
        // Moved, or out of focus.
        if let quality = face.quality, quality < Self.worst { return .blurry }
        // Somebody else took over.
        if let first = prints.first, Double(first.similarity(to: print) ?? 0) < Self.sameFace { return .otherFace }
        // Nothing.
        return nil
    }

    /// Whether a head is where it's asked to be.
    /// - Parameters:
    ///   - face: The face.
    ///   - pose: What's asked for.
    private func isInPose(_ face: FaceSample.Face, _ pose: Pose) -> Bool {
        // How far from the usual.
        let (yaw, pitch) = (face.yaw - usual.yaw, face.pitch - usual.pitch)
        // Each of them.
        switch pose {
        // Straight at the camera. A laptop's camera looks up, so tilts are allowed more.
        case .front: return abs(face.yaw) <= Self.straight && abs(face.pitch) <= Self.straight * 2
        // Either side, and the same one for all prints.
        case .side: return abs(yaw) >= Self.turned && (taken == 0 || yaw * firstSide > 0)
        // The other one.
        case .otherSide: return -yaw * firstSide >= Self.turned
        // Either way, and the same one for all prints.
        case .chin: return abs(pitch) >= Self.tilted && (taken == 0 || pitch * firstTilt > 0)
        // The other way.
        case .otherChin: return -pitch * firstTilt >= Self.tilted
        // Checked elsewhere.
        case .blink: return true
        }
    }

    /// Ends the last step when nobody blinks.
    /// - Parameter time: When.
    private mutating func waitForBlink(at time: TimeInterval) {
        // From the first frame.
        let start = blinkStarted ?? time
        // Remembered.
        blinkStarted = start
        // Long enough.
        if time - start >= Self.blinkLength { pose = nil }
    }
}
