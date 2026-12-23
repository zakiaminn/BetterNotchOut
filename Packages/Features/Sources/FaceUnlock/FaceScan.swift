// CoreGraphics provides rectangles.
import CoreGraphics
// Foundation provides time.
import Foundation

/// Follows one face from frame to frame, so that nothing seen of one face counts for another.
struct FaceTrack {
    /// The longest gap between two frames, in seconds.
    static let longestGap: TimeInterval = 0.4
    /// How much of two boxes has to overlap to be the same face.
    static let overlap = 0.35
    /// How far back the track goes, in seconds.
    static let length: TimeInterval = 4

    /// One frame of the track.
    struct Entry {
        /// When.
        let time: TimeInterval
        /// The face.
        let face: FaceSample.Face
        /// How similar it is to the user's.
        let similarity: Double
    }

    /// The frames, oldest first.
    private(set) var entries: [Entry] = []

    /// Adds a frame. If the face jumped or was gone, the track starts anew with it.
    /// - Parameters:
    ///   - face: The face; nil when there's none.
    ///   - time: When.
    ///   - similarity: How similar it is to the user's.
    mutating func add(_ face: FaceSample.Face?, at time: TimeInterval, similarity: Double) {
        // Nobody there: whoever comes next starts from nothing.
        guard let face else {
            // Empty.
            entries = []
            // Done.
            return
        }
        // Not the same face, as far as can be told.
        if let last = entries.last, !Self.continues(last, to: face, at: time) { entries = [] }
        // Added.
        entries.append(Entry(time: time, face: face, similarity: similarity))
        // Old ones don't matter any more.
        entries.removeAll { $0.time < time - Self.length }
    }

    /// How open the eyes usually are: the middle of all values. Nil until there are enough.
    var usualOpening: Double? {
        // All values, in order.
        let values = entries.compactMap(\.face.eyesOpen).sorted()
        // Enough to know what's usual, and eyes that are open at all.
        guard values.count >= 5, values[values.count / 2] > 0 else { return nil }
        // The middle one.
        return values[values.count / 2]
    }

    /// Whether a face is the next frame of the same one.
    /// - Parameters:
    ///   - last: The frame before.
    ///   - face: The face now.
    ///   - time: When.
    private static func continues(_ last: Entry, to face: FaceSample.Face, at time: TimeInterval) -> Bool {
        // Soon after, and not before.
        guard time > last.time, time - last.time <= longestGap else { return false }
        // What the boxes share.
        let shared = last.face.box.intersection(face.box)
        // Nothing.
        guard !shared.isNull else { return false }
        // Compared to both together.
        let common = shared.width * shared.height
        // All of it.
        let all = last.face.box.width * last.face.box.height + face.box.width * face.box.height - common
        // Enough.
        return all > 0 && common / all >= overlap
    }
}

/// Looks for signs of life in a track: a blink, or a head that turns the way only a solid one can.
///
/// A webcam sees no depth, so this stops a photo and not a film of the user. Both checks only count frames
/// that belong to the user's face.
enum FaceLiveness {
    /// A closed eye is at most this open, next to the usual.
    static let closed = 0.6
    /// An open one is at least this open.
    static let open = 0.8
    /// The shortest and longest a blink takes, from open to open, in seconds.
    static let blink = 0.06...0.8
    /// How many frames in a row have to show closed eyes. A single one can be a wrong measurement.
    static let closedNeeded = 2
    /// How far the head may move during a blink, in radians. A photo that's bent moves more.
    static let steady = 0.14
    /// How far a head has to turn, in radians: about twelve degrees.
    static let turn = 0.21
    /// How far the nose has to move with it and in the same direction, in distances between the eyes, for
    /// each radian. In stock pictures it's about 0.4; in a flat picture that's turned it's about 0.
    static let parallax = 0.25
    /// How far a head can turn from one frame to the next, in radians. Two photos that take turns jump
    /// further.
    static let turnStep = 0.12
    /// The largest part of a turn that may happen between two frames. A few photos of a turning head, shown
    /// one after another, take larger steps.
    static let largestShare = 0.35
    /// The same for the nose. It's measured less exactly than the head, so it may jump a little more, but
    /// two photos that are tilted toward each other move it all at once.
    static let largestNoseShare = 0.45
    /// How many frames have to show the head halfway.
    static let halfwayNeeded = 2
    /// How much less similar a face with closed eyes may be.
    static let blinkTolerance = 0.12

    /// Whether a track shows a living face.
    /// - Parameters:
    ///   - track: The track.
    ///   - threshold: The similarity a frame needs to count.
    static func isAlive(_ track: FaceTrack, threshold: Double) -> Bool {
        // Either is enough.
        hasBlink(track, threshold: threshold) || hasTurn(track.entries, threshold: threshold)
    }

    /// Whether the eyes closed and opened again while the head stayed still the whole time.
    /// - Parameters:
    ///   - track: The frames.
    ///   - threshold: The similarity a frame needs to count.
    static func hasBlink(_ track: FaceTrack, threshold: Double) -> Bool {
        // How open the eyes are, usually.
        guard let usual = track.usualOpening else { return false }
        // The last frame with open eyes, and whether they closed since.
        var before: FaceTrack.Entry?
        // How often they were closed.
        var closedFrames = 0
        // From the oldest.
        for entry in track.entries {
            // Eyes that weren't found prove nothing, and neither does what came before.
            guard let eyes = entry.face.eyesOpen else {
                // Start over.
                (before, closedFrames) = (nil, 0)
                // Next.
                continue
            }
            // Open, and the user's.
            if eyes >= usual * open, entry.similarity >= threshold {
                // They were closed in between.
                if closedFrames >= closedNeeded, let before, blink.contains(entry.time - before.time),
                    isSteady(before, entry)
                {
                    // A blink.
                    return true
                }
                // This is the new beginning.
                (before, closedFrames) = (entry, 0)
            } else if eyes <= usual * closed, entry.similarity >= threshold - blinkTolerance {
                // Closed, and still the user's. A head that isn't where it was starts over.
                if let before, isSteady(before, entry) { closedFrames += 1 } else { (before, closedFrames) = (nil, 0) }
            } else if entry.similarity < threshold - blinkTolerance {
                // Somebody else's.
                (before, closedFrames) = (nil, 0)
            }
        }
        // None.
        return false
    }

    /// Whether the head turned without a jump, with the nose moving in front of the eyes.
    /// - Parameters:
    ///   - entries: The frames.
    ///   - threshold: The similarity a frame needs to count.
    static func hasTurn(_ entries: [FaceTrack.Entry], threshold: Double) -> Bool {
        // The frames since the last jump.
        var run: [(yaw: Double, nose: Double)] = []
        // The last of them.
        var last: FaceTrack.Entry?
        // From the oldest, only those that show the user, with a nose.
        for entry in entries where entry.similarity >= threshold {
            // Where the nose is.
            guard let nose = entry.face.noseOffset else { continue }
            // A jump, or a while without the user: what came before is a turn of its own, or none.
            if let last, abs(entry.face.yaw - last.face.yaw) > turnStep || entry.time - last.time > FaceTrack.longestGap
            {
                // A turn already.
                if isTurn(run) { return true }
                // Start over.
                run = []
            }
            // Kept.
            run.append((entry.face.yaw, nose))
            // For the next one.
            last = entry
        }
        // The frames up to now.
        return isTurn(run)
    }

    /// Whether frames without a jump show a solid head turning.
    /// - Parameter seen: Where the head and the nose were.
    private static func isTurn(_ seen: [(yaw: Double, nose: Double)]) -> Bool {
        // Several frames near each end, so one wrong measurement isn't enough.
        guard seen.count >= 6 else { return false }
        // From one side to the other.
        let sorted = seen.sorted { $0.yaw < $1.yaw }
        // The average of the three at each end.
        let (first, last) = (average(sorted.prefix(3)), average(sorted.suffix(3)))
        // How far it turned.
        let angle = last.yaw - first.yaw
        // Far enough, and the nose went along.
        guard angle >= turn, last.nose - first.nose >= parallax * angle else { return false }
        // From each frame to the next.
        for (before, after) in zip(seen, seen.dropFirst()) {
            // Only a small part of the way.
            guard abs(after.yaw - before.yaw) <= largestShare * angle,
                abs(after.nose - before.nose) <= largestNoseShare * (last.nose - first.nose)
            else { return false }
        }
        // The head halfway.
        let halfway = sorted.filter { $0.yaw > first.yaw + angle / 3 && $0.yaw < last.yaw - angle / 3 }
        // Seen there too.
        guard halfway.count >= halfwayNeeded else { return false }
        // The nose was on its way as well.
        let middle = average(halfway[...]).nose
        // Between the ends.
        return middle > first.nose && middle < last.nose
    }

    /// Whether the head stayed where it was.
    /// - Parameters:
    ///   - first: Before.
    ///   - second: After.
    private static func isSteady(_ first: FaceTrack.Entry, _ second: FaceTrack.Entry) -> Bool {
        // Neither turned nor tilted.
        abs(first.face.yaw - second.face.yaw) <= steady && abs(first.face.pitch - second.face.pitch) <= steady
            // Nor moved by more than a sixth of itself.
            && abs(first.face.box.midX - second.face.box.midX) <= first.face.box.width / 6
            // Neither up nor down.
            && abs(first.face.box.midY - second.face.box.midY) <= first.face.box.height / 6
    }

    /// The average of a few measurements.
    /// - Parameter values: The measurements.
    private static func average(_ values: ArraySlice<(yaw: Double, nose: Double)>) -> (yaw: Double, nose: Double) {
        // How many.
        let count = Double(max(values.count, 1))
        // Both sums.
        let sum = values.reduce((yaw: 0.0, nose: 0.0)) { ($0.yaw + $1.yaw, $0.nose + $1.nose) }
        // Divided.
        return (sum.yaw / count, sum.nose / count)
    }
}

/// One try to recognize the user: takes frames until it's sure, or until the time is up. It has no camera,
/// no clock and no password, so every case can be tested with made-up frames.
struct FaceScan {
    /// Where the scan is.
    enum Step: Equatable, Sendable {
        /// Nobody that counts so far.
        case looking
        /// It's the user; a sign of life is missing.
        case matched
        /// It's the user, alive.
        case passed
        /// It's over without a match.
        case failed(Failure)
    }

    /// Why a scan ended without a match.
    enum Failure: Equatable, Sendable {
        /// Nobody was there.
        case nobody
        /// Somebody else was.
        case stranger
        /// It looked like the user, without a sign of life.
        case lifeless
        /// The face was on a screen or a print.
        case picture
        /// macOS computes faces in another way since the setup.
        case outdated
    }

    /// How long a scan takes at most, in seconds.
    static let length: TimeInterval = 7
    /// How many matching frames it takes.
    static let matchesNeeded = 5
    /// How many of the frames with open eyes have to match.
    static let shareNeeded = 0.75
    /// How many frames with a rectangle around the face end the scan.
    static let framesOfPicture = 3

    /// The user's face.
    let template: FaceTemplate
    /// The similarity a frame needs.
    let threshold: Double
    /// The face that's followed.
    private var track = FaceTrack()
    /// When the first frame came.
    private var started: TimeInterval?
    /// How often the face was in a rectangle.
    private var framed = 0
    /// How many frames with open eyes were judged since the beginning, whoever was in them.
    private var judgedInAll = 0
    /// How many of those matched.
    private var goodInAll = 0
    /// Whether any face was compared at all.
    private(set) var sawFace = false
    /// Whether a face matched well enough at some point.
    private var sawMatch = false
    /// The result, once there is one. Nothing changes it.
    private(set) var step = Step.looking

    /// Starts a scan.
    /// - Parameters:
    ///   - template: The user's face.
    ///   - threshold: The similarity a frame needs.
    init(template: FaceTemplate, threshold: Double) {
        // Whom to look for.
        self.template = template
        // How sure to be.
        self.threshold = threshold
    }

    /// Looks at one frame.
    /// - Parameter sample: The frame.
    /// - Returns: Where the scan is now.
    @discardableResult
    mutating func take(_ sample: FaceSample) -> Step {
        // It's over.
        switch step {
        // Nothing changes a result.
        case .passed, .failed: return step
        // Go on.
        case .looking, .matched: break
        }
        // The first frame starts the clock.
        let start = started ?? sample.time
        // Remembered.
        started = start
        // A face on a screen or a print.
        if sample.isFramed {
            // Counted, and nothing about it counts as a match.
            framed += 1
            // Gone from the track.
            track.add(nil, at: sample.time, similarity: 0)
            // Sure enough.
            if framed >= Self.framesOfPicture { return finish(.failed(.picture)) }
        } else {
            // Compared.
            let isComparable = compare(sample)
            // Not possible any more.
            guard isComparable else { return finish(.failed(.outdated)) }
        }
        // Whether the frames so far are enough.
        let isMatch = matches()
        // Remembered for the reason at the end.
        if isMatch { sawMatch = true }
        // The user, alive, and in this very frame.
        if isMatch, let last = track.entries.last, last.time == sample.time, last.similarity >= threshold,
            FaceLiveness.isAlive(track, threshold: threshold)
        {
            // Sure.
            return finish(.passed)
        }
        // Time's up.
        if sample.time - start >= Self.length {
            // Why.
            return finish(.failed(sawMatch ? .lifeless : sawFace ? .stranger : .nobody))
        }
        // Not yet.
        step = isMatch ? .matched : .looking
        // Where it is.
        return step
    }

    /// Ends the scan when no more frames come.
    mutating func end() {
        // Only once.
        guard step == .looking || step == .matched else { return }
        // Why.
        _ = finish(.failed(sawMatch ? .lifeless : sawFace ? .stranger : .nobody))
    }

    /// Compares a frame with the user's face and adds it to the track.
    /// - Parameter sample: The frame.
    /// - Returns: False when the faces can't be compared at all.
    private mutating func compare(_ sample: FaceSample) -> Bool {
        // No face, one that's far away, or none that could be described: whoever is next starts from nothing.
        guard let face = sample.face, face.box.width >= FaceEnrollment.narrowest, let print = face.print else {
            // The track ends.
            track.add(nil, at: sample.time, similarity: 0)
            // That's no reason to stop.
            return true
        }
        // How similar.
        guard let similarity = template.similarity(to: print) else { return false }
        // Somebody was there.
        sawFace = true
        // Followed.
        track.add(face, at: sample.time, similarity: similarity)
        // Judged once and for all, unless the eyes are closed.
        if Self.isJudged(face, usual: track.usualOpening) {
            // One more.
            judgedInAll += 1
            // One that matches.
            if similarity >= threshold { goodInAll += 1 }
        }
        // Possible.
        return true
    }

    /// Whether enough frames show the user, in the track and in the whole scan.
    ///
    /// Every frame with open eyes is judged, so somebody who looks a little like the user can't wait for
    /// a few lucky ones, nor start over by looking away. Closed eyes make a face less similar, so those
    /// frames aren't.
    private func matches() -> Bool {
        // How open the eyes usually are.
        let usual = track.usualOpening
        // All but the frames of a blink.
        let judged = track.entries.filter { Self.isJudged($0.face, usual: usual) }
        // The ones that match.
        let good = judged.count { $0.similarity >= threshold }
        // Enough, nearly all of the track, and nearly all since the beginning.
        return good >= Self.matchesNeeded && Double(good) >= Double(judged.count) * Self.shareNeeded
            && Double(goodInAll) >= Double(judgedInAll) * Self.shareNeeded
    }

    /// Whether a frame has to match: always, except while the eyes are closed.
    /// - Parameters:
    ///   - face: The face.
    ///   - usual: How open the eyes usually are; nil while that isn't known.
    private static func isJudged(_ face: FaceSample.Face, usual: Double?) -> Bool {
        // Eyes that weren't found count as open.
        guard let usual, let eyes = face.eyesOpen else { return true }
        // Open enough.
        return eyes >= usual * FaceLiveness.open
    }

    /// Ends the scan.
    /// - Parameter result: How.
    private mutating func finish(_ result: Step) -> Step {
        // For good.
        step = result
        // The result.
        return result
    }
}
