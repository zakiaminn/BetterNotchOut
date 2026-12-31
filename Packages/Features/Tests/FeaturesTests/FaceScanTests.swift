// CoreGraphics provides rectangles.
import CoreGraphics
// CoreVideo provides camera frames.
import CoreVideo
// CryptoKit provides keys for the tests.
import CryptoKit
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

    /// The camera at the setup.
    static let camera = FaceCameraID(device: "made-up", model: "Camera 1", isOwn: true)

    /// The user's stored face.
    static let template = template()

    /// A whole face.
    /// - Parameters:
    ///   - revision: How it was computed.
    ///   - created: When it was scanned.
    static func template(revision: Int = 1, created: Date = .distantPast) -> FaceTemplate {
        // As many prints as the setup takes.
        FaceTemplate(
            prints: Array(repeating: print(similarity: 1, revision: revision), count: FaceEnrollment.printsNeeded),
            created: created, camera: camera)
    }

    /// One face.
    /// - Parameters:
    ///   - similarity: How similar to the user's.
    ///   - eyes: How open the eyes are.
    ///   - yaw: How far it's turned, in radians.
    ///   - pitch: How far it's tilted, in radians.
    ///   - nose: Where the nose is; nil for where a real one would be.
    ///   - x: Where the face is.
    ///   - width: How wide it is.
    static func face(
        similarity: Double = 0.98, eyes: Double? = 0.3, yaw: Double = 0, pitch: Double = 0, nose: Double? = nil,
        x: Double = 0.35, width: Double = 0.3
    ) -> FaceSample.Face {
        // A nose in front of the face moves with it.
        FaceSample.Face(
            box: CGRect(x: x, y: 0.3, width: width, height: 0.4), print: print(similarity: similarity), yaw: yaw,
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

/// Keys that aren't in any chip, for tests. Test machines may have none.
struct MadeUpKeys: FaceKeyMaking {
    /// One key.
    private struct Key: FaceKey {
        /// All of it.
        let key: P256.KeyAgreement.PrivateKey
        /// Kept as it is.
        var stored: Data { key.rawRepresentation }
        /// The half that seals.
        var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }

        /// Worked out.
        func shared(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
            // In memory.
            try key.sharedSecretFromKeyAgreement(with: other)
        }
    }

    /// Always.
    var isSupported: Bool { true }

    /// A new one.
    func make() throws -> any FaceKey { Key(key: P256.KeyAgreement.PrivateKey()) }

    /// A known one.
    func load(_ stored: Data) throws -> any FaceKey { Key(key: try .init(rawRepresentation: stored)) }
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

    /// A single frame with closed eyes is no blink, and neither are closed eyes on a head that moved.
    @Test func blinkNeedsMoreThanOneFrame() {
        // Open, closed as often as asked, open.
        func blink(closed: Int, yaw: Double = 0) -> [FaceSample] {
            // A second in all.
            MadeUpFaces.frames(
                Array(repeating: MadeUpFaces.face(), count: 12)
                    + Array(repeating: MadeUpFaces.face(similarity: 0.93, eyes: 0.05, yaw: yaw), count: closed)
                    + Array(repeating: MadeUpFaces.face(), count: 12))
        }
        // One frame is a wrong measurement.
        #expect(result(blink(closed: 1)) == .failed(.lifeless))
        // Two are a blink.
        #expect(result(blink(closed: 2)) == .passed)
        // Another picture, held a little differently.
        #expect(result(blink(closed: 4, yaw: 0.2)) == .failed(.lifeless))
    }

    /// Two photos from different sides that take turns are no turning head: it has to be seen halfway.
    @Test func twoPhotosAreNoTurn() {
        // One from the front, one from the side.
        let (front, side) = (MadeUpFaces.face(), MadeUpFaces.face(yaw: 0.3))
        // Swapped every half second.
        let swapped = (0..<8).flatMap { Array(repeating: $0.isMultiple(of: 2) ? front : side, count: 12) }
        // No.
        #expect(result(MadeUpFaces.frames(swapped)) == .failed(.lifeless))
        // A head that turns in three steps, small enough each, but is hardly seen in between.
        let steps = [0.0, 0.0, 0.0, 0.0, 0.11, 0.22, 0.22, 0.22, 0.22].map { MadeUpFaces.face(yaw: $0) }
        // Not enough either.
        #expect(result(MadeUpFaces.frames(steps)) == .failed(.lifeless))
    }

    /// Photos of a turning head, shown one after another, are no turn, even if they're tilted so that the
    /// head doesn't seem to jump.
    @Test func severalPhotosAreNoTurn() {
        // Three photos, each a small step further, and each shown for a while.
        let three = [0.0, 0.11, 0.22].flatMap { Array(repeating: MadeUpFaces.face(yaw: $0), count: 10) }
        // The steps are too large for such a small turn.
        #expect(result(MadeUpFaces.frames(three)) == .failed(.lifeless))
        // A photo from the front that's slowly turned to the side: its nose stays.
        let front = (0..<15).map { MadeUpFaces.face(yaw: Double($0) * 0.01, nose: 0) }
        // One from the side that's slowly turned back to where the other one begins, and then away.
        let side = (0..<15).map { MadeUpFaces.face(yaw: 0.15 + Double($0) * 0.01, nose: 0.12) }
        // The head seems to turn, but the nose jumps.
        #expect(result(MadeUpFaces.frames(front + side)) == .failed(.lifeless))
        // A real head that turns quickly, in a third of a second, and is measured a little wrong each time.
        let quick = [0, 0, 0, 0.02, 0.07, 0.14, 0.21, 0.27, 0.31, 0.32, 0.32, 0.32].enumerated().map { index, yaw in
            // The nose is off by a little, now to one side and now to the other.
            MadeUpFaces.face(yaw: yaw, nose: yaw * 0.4 + (index.isMultiple(of: 2) ? 0.008 : -0.008))
        }
        // Passes.
        #expect(result(MadeUpFaces.frames(quick)) == .passed)
    }

    /// Looking away doesn't make the scan forget who was there before, and a face that's far away isn't
    /// compared at all.
    @Test func wholeScanCounts() {
        // Somebody similar for two seconds, then nobody, then a lucky second.
        let stranger =
            Array(repeating: MadeUpFaces.face(similarity: 0.88), count: 50) + [nil]
            + MadeUpFaces.blinking.map(\.face)
        // The lucky second alone would pass.
        #expect(result(MadeUpFaces.frames(stranger)) == .failed(.stranger))
        // The same for the user who came from far away.
        let arriving =
            Array(repeating: MadeUpFaces.face(similarity: 0.5, x: 0.45, width: 0.08), count: 50)
            + MadeUpFaces.blinking.map(\.face)
        // Passes.
        #expect(result(MadeUpFaces.frames(arriving)) == .passed)
        // Only far away.
        let far = Array(repeating: MadeUpFaces.face(x: 0.45, width: 0.08), count: 50)
        // As good as nobody.
        #expect(result(MadeUpFaces.frames(far)) == .failed(.nobody))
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
        #expect(enrollment.pose == .blink && enrollment.template(at: .now, camera: MadeUpFaces.camera) == nil)
        // Eyes open.
        hold(MadeUpFaces.face(similarity: 0.98), seconds: 0.6)
        // Closed.
        hold(MadeUpFaces.face(similarity: 0.95, eyes: 0.05), seconds: 0.2)
        // Open.
        hold(MadeUpFaces.face(similarity: 0.98), seconds: 0.3)
        // Done.
        #expect(enrollment.sawBlink && enrollment.progress == 1)
        // Three prints for each of five poses.
        let template = try #require(enrollment.template(at: .now, camera: MadeUpFaces.camera))
        // All there.
        #expect(template.prints.count == 15 && template.isComplete)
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

    /// The password only opens with the face it was sealed with, and nothing in between can be changed.
    @Test func sealedTogether() throws {
        // The keys.
        let keys = MadeUpKeys()
        // Made up.
        let password = SecretBytes(typed: "correct-hôrse")
        // Both sealed.
        let sealed = try SealedFace(password: password, template: MadeUpFaces.template, keys: keys)
        // The face comes back.
        #expect(try sealed.openFace(with: keys) == MadeUpFaces.template)
        // So does the password.
        #expect(try sealed.openPassword(with: keys).withBytes { Array($0) } == Array("correct-hôrse".utf8))
        // As it's stored.
        let stored = try PropertyListEncoder().encode(sealed)
        // Nothing of the password is in it.
        #expect(stored.range(of: Data("correct".utf8)) == nil)
        // Its parts.
        var parts = try #require(
            try PropertyListSerialization.propertyList(from: stored, format: nil) as? [String: Data])
        // The same password with another face.
        let other = try SealedFace(password: password, template: MadeUpFaces.template(revision: 2), keys: keys)
        // Its parts.
        let others = try #require(
            try PropertyListSerialization.propertyList(from: PropertyListEncoder().encode(other), format: nil)
                as? [String: Data])
        // Swapped.
        parts["face"] = others["face"]
        // Put together again.
        let swapped = try PropertyListDecoder().decode(
            SealedFace.self, from: PropertyListSerialization.data(fromPropertyList: parts, format: .binary, options: 0))
        // Neither opens.
        #expect(throws: (any Error).self) { try swapped.openFace(with: keys) }
        // The password doesn't either.
        #expect(throws: (any Error).self) { try swapped.openPassword(with: keys) }
        // A face with a single print isn't one, and an empty password isn't one either.
        let small = FaceTemplate(prints: [MadeUpFaces.user], created: .now, camera: MadeUpFaces.camera)
        // Refused.
        #expect(throws: FaceSealError.self) { try SealedFace(password: password, template: small, keys: keys) }
        // Refused.
        #expect(throws: FaceSealError.self) {
            // Nothing.
            try SealedFace(password: SecretBytes([]), template: MadeUpFaces.template, keys: keys)
        }
    }

    /// The lock screen uses the camera from the setup or the Mac's own, and neither phones nor cameras made
    /// of software are used at all.
    @Test func cameras() {
        // The Mac's own.
        let own = FaceCameraChoice(id: FaceCameraID(device: "own", model: "Own", isOwn: true), name: "Own")
        // One on the desk.
        let desk = FaceCameraChoice(id: FaceCameraID(device: "desk", model: "USB", isOwn: false), name: "Desk")
        // One that somebody plugged in.
        let strange = FaceCameraChoice(id: FaceCameraID(device: "strange", model: "USB", isOwn: false), name: "New")
        // The one from the setup.
        #expect(FaceCameraWish.scan(desk.id).pick(from: [strange, own, desk]) == desk)
        // Or the Mac's own.
        #expect(FaceCameraWish.scan(desk.id).pick(from: [strange, own]) == own)
        // Never another one, not even with the same number and another kind.
        let other = FaceCameraID(device: "strange", model: "Other", isOwn: false)
        // None.
        #expect(FaceCameraWish.scan(other).pick(from: [strange]) == nil)
        // One that claims to be the Mac's own, by number and kind, but isn't built in.
        let fake = FaceCameraChoice(id: FaceCameraID(device: "own", model: "Own", isOwn: false), name: "Own")
        // It isn't taken for it, wherever it is in the list.
        #expect(FaceCameraWish.scan(own.id).pick(from: [fake, own]) == own)
        // Nor when the lid is closed.
        #expect(FaceCameraWish.scan(own.id).pick(from: [fake]) == nil)
        // The setup doesn't mix them up either.
        #expect(FaceCameraWish.setup("own").pick(from: [fake, own]) == own)
        // The setup takes the chosen one, the Mac's own, or any.
        #expect(FaceCameraWish.setup("desk").pick(from: [own, desk]) == desk)
        // None chosen.
        #expect(FaceCameraWish.setup("").pick(from: [desk, own]) == own)
        // The lid is closed.
        #expect(FaceCameraWish.setup("").pick(from: [desk]) == desk)
        // Built in and plugged in are fine.
        #expect(["bltn", "usb "].allSatisfy { FaceCameraChoice.isTrusted(transport: Self.code($0), isPhone: false) })
        // Software and wireless ones aren't.
        #expect(
            !["virt", "ccwl", "blue"].contains { FaceCameraChoice.isTrusted(transport: Self.code($0), isPhone: false) })
        // A phone that says it's built in isn't either.
        #expect(!FaceCameraChoice.isTrusted(transport: Self.code("bltn"), isPhone: true))
    }

    /// Four letters as a number, the way the system names things.
    /// - Parameter letters: The letters.
    private static func code(_ letters: String) -> UInt32 {
        // One byte each.
        letters.utf8.reduce(0) { $0 << 8 | UInt32($1) }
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
        // A shorter choice counts from when it was opened.
        window.limit(to: 2)
        // Two days.
        #expect(window.isOpen(at: now + .seconds(86_400)) && !window.isOpen(at: now + .seconds(2 * 86_400)))
        // A longer one doesn't.
        window.limit(to: 7)
        // Still two.
        #expect(!window.isOpen(at: now + .seconds(2 * 86_400)))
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

    /// Right after a lock one key is kept until somebody may look, and asks once.
    @Test func keyPressIsKept() {
        // From nothing.
        var rule = KeyPressRule()
        // The first look only learns the counts.
        #expect(rule.look(keys: 10, modifiers: 4, at: 0.2, isQuiet: true) == .nothing)
        // One key.
        #expect(rule.look(keys: 11, modifiers: 4, at: 0.4, isQuiet: true) == .nothing)
        // None followed.
        #expect(rule.look(keys: 11, modifiers: 4, at: 0.8, isQuiet: true) == .later)
        // Said once.
        #expect(rule.look(keys: 11, modifiers: 4, at: 1, isQuiet: true) == .nothing)
        // Another one, just before the end.
        #expect(rule.look(keys: 12, modifiers: 4, at: 2.8, isQuiet: true) == .nothing)
        // Maybe more follow, so the first one waits as well.
        #expect(rule.look(keys: 12, modifiers: 4, at: 3) == .nothing)
        // None did.
        #expect(rule.look(keys: 12, modifiers: 4, at: 3.2) == .scan)
        // Both are used up.
        #expect(rule.look(keys: 12, modifiers: 4, at: 3.4) == .nothing)
    }

    /// A key that's kept is forgotten when somebody types, lets go of a modifier, or looks for another reason.
    @Test func keptKeyIsForgotten() {
        // A rule that keeps a key.
        func keeping() -> KeyPressRule {
            // From nothing.
            var rule = KeyPressRule()
            // The counts.
            _ = rule.look(keys: 10, modifiers: 4, at: 0.2, isQuiet: true)
            // One key.
            _ = rule.look(keys: 11, modifiers: 4, at: 0.4, isQuiet: true)
            // Kept.
            #expect(rule.look(keys: 11, modifiers: 4, at: 0.8, isQuiet: true) == .later)
            // For the test.
            return rule
        }
        // It would ask.
        var rule = keeping()
        // Now.
        #expect(rule.look(keys: 11, modifiers: 4, at: 3) == .scan)
        // Two keys at once.
        rule = keeping()
        // Somebody types.
        #expect(rule.look(keys: 13, modifiers: 4, at: 2.8, isQuiet: true) == .typing)
        // Still.
        #expect(rule.look(keys: 13, modifiers: 4, at: 3) == .typing)
        // Long after.
        #expect(rule.look(keys: 13, modifiers: 4, at: 20) == .nothing)
        // A modifier.
        rule = keeping()
        // It asks for nothing.
        #expect(rule.look(keys: 11, modifiers: 5, at: 1, isQuiet: true) == .nothing)
        // Nor does the key any more.
        #expect(rule.look(keys: 11, modifiers: 5, at: 3) == .nothing)
        // Somebody looks already.
        rule = keeping()
        // So it isn't needed.
        rule.dropKept()
        // Nothing.
        #expect(rule.look(keys: 11, modifiers: 4, at: 3) == .nothing)
        // Shift works again as soon as somebody may look.
        #expect(rule.look(keys: 11, modifiers: 6, at: 3.2) == .nothing)
        // After the pause.
        #expect(rule.look(keys: 11, modifiers: 6, at: 3.6) == .scan)
    }
}
