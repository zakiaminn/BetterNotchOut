// CoreGraphics provides rectangles.
import CoreGraphics
// CoreVideo provides camera frames.
import CoreVideo
// Foundation provides time.
import Foundation
// SystemBridge provides face prints.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import FaceUnlock

/// Makes up faces and frames. Nobody's real face is in these tests.
enum MadeUpFaces {
    /// The user's print: a direction in a space of 64 numbers.
    static let user = print(similarity: 1)

    /// A print that's as similar to the user's as asked.
    /// - Parameters:
    ///   - similarity: From 0 to 1.
    ///   - revision: How it was computed.
    static func print(similarity: Double, revision: Int = 1) -> FacePrint {
        // Along the user's direction, and the rest across it.
        var values = [Float](repeating: 0, count: 64)
        // The part they share.
        values[0] = Float(similarity)
        // The part they don't.
        values[1] = Float((1 - similarity * similarity).squareRoot())
        // Of length one.
        return FacePrint(revision: revision, values: values)
    }

    /// The user's stored face.
    static let template = FaceTemplate(prints: [user, user, user], created: .distantPast)

    /// One face.
    /// - Parameters:
    ///   - similarity: How similar to the user's.
    ///   - eyes: How open the eyes are.
    ///   - yaw: How far it's turned, in radians.
    ///   - pitch: How far it's tilted, in radians.
    ///   - nose: Where the nose is; nil for where a real one would be.
    ///   - x: Where the face is.
    static func face(
        similarity: Double = 0.98, eyes: Double? = 0.3, yaw: Double = 0, pitch: Double = 0, nose: Double? = nil,
        x: Double = 0.35
    ) -> FaceSample.Face {
        // A nose in front of the face moves with it.
        FaceSample.Face(
            box: CGRect(x: x, y: 0.3, width: 0.3, height: 0.4), print: print(similarity: similarity), yaw: yaw,
            pitch: pitch, eyesOpen: eyes, noseOffset: nose ?? yaw * 0.4, quality: 0.6)
    }

    /// Frames, 25 a second.
    /// - Parameters:
    ///   - faces: One for each frame; nil where nobody is.
    ///   - start: When the first one was taken.
    static func frames(_ faces: [FaceSample.Face?], from start: Double = 100) -> [FaceSample] {
        // One after another.
        faces.enumerated().map { index, face in
            // Bright enough.
            FaceSample(time: start + Double(index) * 0.04, brightness: 0.5, face: face)
        }
    }

    /// The user, who looks at the camera and blinks once.
    static var blinking: [FaceSample] {
        // Open, closed for five frames, open.
        frames(
            Array(repeating: face(), count: 12) + Array(repeating: face(similarity: 0.9, eyes: 0.08), count: 5)
                + Array(repeating: face(), count: 6))
    }
}

/// Matching, signs of life, the guided scan and the secret bytes, with made-up frames.
@Suite("Face scan")
struct FaceScanTests {
    /// Runs a scan over frames.
    /// - Parameters:
    ///   - frames: The frames.
    ///   - threshold: The similarity a frame needs.
    private func result(_ frames: [FaceSample], threshold: Double = 0.91) -> FaceScan.Step {
        // The user's face.
        var scan = FaceScan(template: MadeUpFaces.template, threshold: threshold)
        // Each frame.
        for frame in frames { scan.take(frame) }
        // No more frames.
        scan.end()
        // The result.
        return scan.step
    }

    /// The user blinks and passes; without a blink it isn't enough.
    @Test func blinkPasses() {
        // With a blink.
        #expect(result(MadeUpFaces.blinking) == .passed)
        // A photo: the same face, for as long as it takes.
        let photo = MadeUpFaces.frames(Array(repeating: MadeUpFaces.face(), count: 300))
        // It doesn't live.
        #expect(result(photo) == .failed(.lifeless))
    }

    /// Eyes that stay closed, or close and never open, are no blink.
    @Test func closedEyesAreNoBlink() {
        // Never open again.
        let closing =
            Array(repeating: MadeUpFaces.face(), count: 20)
            + Array(repeating: MadeUpFaces.face(similarity: 0.93, eyes: 0.05), count: 15)
        // Not enough.
        #expect(result(MadeUpFaces.frames(closing)) == .failed(.lifeless))
        // Closed for two seconds: asleep, or a second photo.
        let slow =
            Array(repeating: MadeUpFaces.face(), count: 60)
            + Array(repeating: MadeUpFaces.face(similarity: 0.93, eyes: 0.05), count: 50)
            + Array(repeating: MadeUpFaces.face(), count: 10)
        // Not a blink.
        #expect(result(MadeUpFaces.frames(slow)) == .failed(.lifeless))
    }

    /// A head that turns passes; a flat picture that's turned doesn't, because the nose stays.
    @Test func turnNeedsDepth() {
        // From straight ahead to about seventeen degrees.
        let angles = (0..<30).map { Double($0) * 0.01 }
        // A real head.
        #expect(result(MadeUpFaces.frames(angles.map { MadeUpFaces.face(yaw: $0) })) == .passed)
        // A photo.
        let flat = angles.map { MadeUpFaces.face(yaw: $0, nose: 0.01) }
        // It stays flat.
        #expect(result(MadeUpFaces.frames(flat)) == .failed(.lifeless))
        // One that's bent the other way.
        let bent = angles.map { MadeUpFaces.face(yaw: $0, nose: -$0 * 0.4) }
        // The nose has to go along.
        #expect(result(MadeUpFaces.frames(bent)) == .failed(.lifeless))
    }

    /// Somebody else never passes, however much they blink, and a few lucky frames don't help.
    @Test func strangersFail() {
        // Blinking.
        let stranger = MadeUpFaces.blinking.map { frame in
            // The same frame with another face.
            var frame = frame
            // Somebody who looks a little like the user.
            frame.face?.print = MadeUpFaces.print(similarity: 0.85)
            // Changed.
            return frame
        }
        // No.
        #expect(result(stranger) == .failed(.stranger))
        // Somebody similar, of whom every third frame would match.
        let lucky = (0..<200).map { index in
            // Now and then above the threshold, blinking all the time.
            MadeUpFaces.face(similarity: index % 3 == 0 ? 0.93 : 0.88, eyes: index % 20 < 3 ? 0.05 : 0.3)
        }
        // No.
        #expect(result(MadeUpFaces.frames(lucky)) == .failed(.stranger))
    }

    /// A sign of life counts only for the face that shows it: the user's photo and a stranger who blinks
    /// don't add up, whether they take turns or jump.
    @Test func lifeDoesNotCarryOver() {
        // A stranger blinks.
        let stranger =
            Array(repeating: MadeUpFaces.face(similarity: 0.5), count: 12)
            + Array(repeating: MadeUpFaces.face(similarity: 0.45, eyes: 0.05), count: 5)
            + Array(repeating: MadeUpFaces.face(similarity: 0.5), count: 6)
        // Then the photo is held up in the same place.
        let photo = Array(repeating: MadeUpFaces.face(), count: 150)
        // No.
        #expect(result(MadeUpFaces.frames(stranger + photo)) == .failed(.lifeless))
        // The photo with open eyes, a stranger's closed ones, and the photo again.
        let mixed =
            Array(repeating: MadeUpFaces.face(), count: 12)
            + Array(repeating: MadeUpFaces.face(similarity: 0.5, eyes: 0.05), count: 5)
            + Array(repeating: MadeUpFaces.face(), count: 150)
        // No.
        #expect(result(MadeUpFaces.frames(mixed)) == .failed(.lifeless))
        // A second photo with closed eyes, held up somewhere else.
        let jumping =
            Array(repeating: MadeUpFaces.face(), count: 12)
            + Array(repeating: MadeUpFaces.face(similarity: 0.95, eyes: 0.05, x: 0.68), count: 5)
            + Array(repeating: MadeUpFaces.face(), count: 150)
        // No.
        #expect(result(MadeUpFaces.frames(jumping)) == .failed(.lifeless))
    }

    /// A face inside a rectangle ends the scan, even if it matches and blinks.
    @Test func picturesFail() {
        // On a phone.
        let phone = MadeUpFaces.blinking.enumerated().map { index, frame in
            // The rectangle is seen in some frames.
            var frame = frame
            // Every second one.
            frame.isFramed = index % 2 == 0
            // Changed.
            return frame
        }
        // No.
        #expect(result(phone) == .failed(.picture))
    }

    /// Nobody, two people, and faces from another macOS.
    @Test func otherEndings() {
        // An empty chair.
        #expect(result(MadeUpFaces.frames(Array(repeating: nil, count: 200))) == .failed(.nobody))
        // A print that can't be compared.
        var frame = MadeUpFaces.frames([MadeUpFaces.face()])[0]
        // Another revision.
        frame.face?.print = MadeUpFaces.print(similarity: 1, revision: 2)
        // It has to be scanned again.
        #expect(result([frame]) == .failed(.outdated))
        // No frames at all.
        #expect(result([]) == .failed(.nobody))
    }

    /// A result never changes, whatever comes after it.
    @Test func resultsAreFinal() {
        // Passed.
        var scan = FaceScan(template: MadeUpFaces.template, threshold: 0.91)
        // With a blink.
        for frame in MadeUpFaces.blinking { scan.take(frame) }
        // Then nobody.
        scan.take(MadeUpFaces.frames([nil], from: 200)[0])
        // Still.
        #expect(scan.step == .passed)
    }

    /// The slider stays between its ends, and nonsense is strict.
    @Test func strictness() {
        // Both ends and beyond.
        #expect(FaceStrictness.threshold(0) == 0.88 && FaceStrictness.threshold(-5) == 0.88)
        // The other one.
        #expect(abs(FaceStrictness.threshold(1) - 0.95) < 1e-9 && abs(FaceStrictness.threshold(9) - 0.95) < 1e-9)
        // Broken.
        #expect(FaceStrictness.threshold(.nan) == 0.95)
    }

    /// Somebody follows the instructions and gets a face with every angle.
    @Test func enrollmentWorks() throws {
        // From nothing.
        var enrollment = FaceEnrollment()
        // The time.
        var time = 0.0
        // Holds a pose for two seconds.
        func hold(_ face: FaceSample.Face?, seconds: Double = 2) {
            // Frame by frame.
            for _ in 0..<Int(seconds / 0.05) {
                // One frame.
                enrollment.take(FaceSample(time: time, brightness: 0.5, face: face))
                // Later.
                time += 0.05
            }
        }
        // Nobody yet.
        hold(nil)
        // Said, and nothing happened.
        #expect(enrollment.hint == .noFace && enrollment.pose == .front && enrollment.prints.isEmpty)
        // The front. A laptop's camera looks up a little.
        hold(MadeUpFaces.face(pitch: 0.1))
        // Still the front: nothing new.
        #expect(enrollment.pose == .side && enrollment.hint == .pose)
        // A side.
        hold(MadeUpFaces.face(similarity: 0.9, yaw: 0.4, pitch: 0.1))
        // The same side again isn't the other one.
        #expect(enrollment.pose == .otherSide)
        // The other.
        hold(MadeUpFaces.face(similarity: 0.9, yaw: -0.4, pitch: 0.1))
        // The chin.
        hold(MadeUpFaces.face(similarity: 0.9, pitch: 0.35))
        // And back.
        hold(MadeUpFaces.face(similarity: 0.9, pitch: -0.15))
        // Only the blink is left.
        #expect(enrollment.pose == .blink && enrollment.template(at: .now) == nil)
        // Eyes open.
        hold(MadeUpFaces.face(similarity: 0.98), seconds: 0.6)
        // Closed.
        hold(MadeUpFaces.face(similarity: 0.95, eyes: 0.05), seconds: 0.2)
        // Open.
        hold(MadeUpFaces.face(similarity: 0.98), seconds: 0.3)
        // Done.
        #expect(enrollment.sawBlink && enrollment.progress == 1)
        // Three prints for each of five poses.
        #expect(try #require(enrollment.template(at: .now)).prints.count == 15)
    }

    /// Another face can't take over halfway, a phone isn't scanned, and nobody has to blink.
    @Test func enrollmentRefuses() {
        // From nothing.
        var enrollment = FaceEnrollment()
        // The front.
        for index in 0..<30 {
            // A second and a half.
            enrollment.take(
                FaceSample(time: Double(index) * 0.05, brightness: 0.5, face: MadeUpFaces.face()))
        }
        // The next pose, by somebody else.
        enrollment.take(FaceSample(time: 2, brightness: 0.5, face: MadeUpFaces.face(similarity: 0.6, yaw: 0.4)))
        // No.
        #expect(enrollment.hint == .otherFace && enrollment.prints.count == 3)
        // On a phone.
        enrollment.take(
            FaceSample(time: 2.1, brightness: 0.5, face: MadeUpFaces.face(yaw: 0.4), isFramed: true))
        // No.
        #expect(enrollment.hint == .picture)
        // Two people.
        enrollment.take(FaceSample(time: 2.2, brightness: 0.5, face: nil, hasSeveral: true))
        // No.
        #expect(enrollment.hint == .several && enrollment.pose == .side)
    }

    /// Eyes and noses are measured from their outlines.
    @Test func measurements() throws {
        // An eye that's three times as wide as high, a little tilted.
        let eye = [CGPoint(x: 0, y: 0), CGPoint(x: 1.5, y: 0.6), CGPoint(x: 3, y: 0.2), CGPoint(x: 1.5, y: -0.4)]
        // About a third.
        #expect(abs(try #require(FaceAnalyzer.opening(of: eye)) - 1.0 / 3) < 0.01)
        // An outline that can't be an eye.
        #expect(FaceAnalyzer.opening(of: eye.map { CGPoint(x: $0.x, y: $0.y * 9) }) == nil)
        // A nose a quarter of the way to the right.
        let nose = FaceAnalyzer.noseOffset(
            left: [CGPoint(x: 0, y: 0)], right: [CGPoint(x: 4, y: 0)], nose: [CGPoint(x: 3, y: -2)])
        // A quarter.
        #expect(nose == 0.25)
        // A face on a phone.
        let face = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        // The phone's edge around it.
        #expect(FaceAnalyzer.frames(CGRect(x: 0.35, y: 0.2, width: 0.3, height: 0.6), face))
        // The outline of the head itself, a door behind it, and the edge of the picture aren't.
        #expect(!FaceAnalyzer.frames(face.insetBy(dx: -0.03, dy: -0.03), face))
        // The door.
        #expect(!FaceAnalyzer.frames(CGRect(x: 0.03, y: 0.03, width: 0.9, height: 0.9), face))
        // The edge.
        #expect(!FaceAnalyzer.frames(CGRect(x: 0, y: 0.2, width: 0.6, height: 0.6), face))
    }

    /// The brightness comes from the frame's own plane.
    @Test func brightness() throws {
        // A frame like the camera's.
        var frame: CVPixelBuffer?
        // Small.
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &frame)
        // Made.
        let buffer = try #require(frame)
        // Written.
        CVPixelBufferLockBaseAddress(buffer, [])
        // A dark gray.
        memset(
            try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)), 51,
            CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * 64)
        // Done.
        CVPixelBufferUnlockBaseAddress(buffer, [])
        // A fifth.
        #expect(abs(FaceAnalyzer.brightness(of: buffer) - 0.2) < 0.01)
    }

    /// The password comes back in pieces that never cut a character in half, and is gone after wiping.
    @Test func secretBytes() {
        // Made up, with characters of one to four bytes.
        let text = "correct-hôrse-🐴-battery-staple-ßÄ"
        // Kept.
        let secret = SecretBytes(typed: text)
        // The pieces.
        var pieces: [[UInt16]] = []
        // Collected.
        let isWhole = secret.forEachPiece(limit: 7) { piece in
            // A copy, for the test.
            pieces.append(Array(piece))
            // Go on.
            return true
        }
        // All of it, in small pieces.
        #expect(isWhole && pieces.allSatisfy { $0.count <= 7 && !$0.isEmpty })
        // Each piece is text by itself.
        #expect(pieces.map { String(decoding: $0, as: UTF16.self) }.joined() == text)
        // The same as bytes.
        #expect(secret.withBytes { Array($0) } == Array(text.utf8))
        // Stopped in the middle.
        #expect(!secret.forEachPiece(limit: 7) { _ in false })
        // Wiped.
        secret.wipe()
        // Nothing left.
        #expect(secret.isEmpty && !secret.forEachPiece(limit: 7) { _ in true } && secret.withBytes { $0.isEmpty })
    }

    /// The window closes by itself, and no setting makes it longer than two weeks.
    @Test func authorizationWindow() {
        // Closed at first.
        var window = AuthorizationWindow()
        // The time.
        let now = ContinuousClock.now
        // Closed.
        #expect(!window.isOpen(at: now))
        // For a day.
        window.open(days: 1, at: now)
        // Open, until the end.
        #expect(window.isOpen(at: now + .seconds(86_399)) && !window.isOpen(at: now + .seconds(86_400)))
        // A setting that somebody changed by hand.
        window.open(days: 100_000, at: now)
        // Two weeks at most.
        #expect(!window.isOpen(at: now + .seconds(14 * 86_400)))
        // Closed.
        window.close()
        // At once.
        #expect(!window.isOpen(at: now))
    }

    /// One key and a pause ask for a scan; more keys are somebody typing.
    @Test func keyPresses() {
        // From nothing.
        var rule = KeyPressRule()
        // The first look only learns the counts.
        #expect(rule.look(keys: 1000, modifiers: 50, at: 0) == .nothing)
        // One key.
        #expect(rule.look(keys: 1001, modifiers: 50, at: 0.2) == .nothing)
        // Maybe more follow.
        #expect(rule.look(keys: 1001, modifiers: 50, at: 0.4) == .nothing)
        // None did.
        #expect(rule.look(keys: 1001, modifiers: 50, at: 0.6) == .scan)
        // Only once.
        #expect(rule.look(keys: 1001, modifiers: 50, at: 0.8) == .nothing)
        // Shift alone works too.
        #expect(rule.look(keys: 1001, modifiers: 52, at: 5) == .nothing)
        // After the pause.
        #expect(rule.look(keys: 1001, modifiers: 52, at: 5.4) == .scan)
        // Three keys at once.
        #expect(rule.look(keys: 1004, modifiers: 52, at: 10) == .typing)
        // Still typing a moment later, also slowly.
        #expect(rule.look(keys: 1005, modifiers: 52, at: 12) == .typing)
        // Even with Shift.
        #expect(rule.look(keys: 1005, modifiers: 54, at: 13) == .typing)
        // Long after.
        #expect(rule.look(keys: 1005, modifiers: 54, at: 20) == .nothing)
        // The counters start again at zero.
        #expect(rule.look(keys: .max, modifiers: 54, at: 21) == .typing)
        // One more than the largest number.
        #expect(rule.look(keys: 0, modifiers: 54, at: 40) == .nothing)
        // One key.
        #expect(rule.look(keys: 0, modifiers: 54, at: 40.5) == .scan)
    }
}
