// CoreVideo provides the camera's frames.
import CoreVideo
// Foundation provides time.
import Foundation
// SystemBridge computes the numbers that describe a face.
import SystemBridge
// Vision finds faces.
import Vision

/// Turns a picture into a `FaceSample`. Used by one queue at a time.
struct FaceAnalyzer {
    /// How much larger the nearest face has to be than the next one to be the one that counts.
    static let clearlyNearer: CGFloat = 1.5
    /// How large a rectangle around a face may be, next to the face, to be a phone or a photo.
    static let frameSize: CGFloat = 14

    /// The most open an eye can be. Stock pictures of open eyes are around 0.3.
    static let widest = 0.8

    /// Whether to rate how sharp the face is. Only the setup needs it.
    let ratesQuality: Bool
    /// Whether to look for a rectangle in this frame. It's done in every second one.
    private var looksForFrame = false

    /// Creates it.
    /// - Parameter ratesQuality: Whether to rate how sharp the face is.
    init(ratesQuality: Bool) {
        // Kept.
        self.ratesQuality = ratesQuality
    }

    /// Looks at one frame.
    /// - Parameters:
    ///   - frame: The picture.
    ///   - time: When it was taken, in seconds.
    mutating func sample(_ frame: CVPixelBuffer, at time: TimeInterval) -> FaceSample {
        // How bright it is.
        let brightness = Self.brightness(of: frame)
        // Everything below works on the same picture.
        let handler = VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up)
        // Every second frame.
        looksForFrame.toggle()
        // The faces and the rectangle.
        return sample(handler, brightness: brightness, at: time)
    }

    /// Looks at one picture.
    /// - Parameters:
    ///   - handler: The picture.
    ///   - brightness: How bright it is, from 0 to 1.
    ///   - time: When it was taken, in seconds.
    func sample(_ handler: VNImageRequestHandler, brightness: Double, at time: TimeInterval) -> FaceSample {
        // Nothing yet.
        var sample = FaceSample(time: time, brightness: brightness)
        // All faces, with the angles of the heads.
        let finder = VNDetectFaceRectanglesRequest()
        // The one that measures angles finely.
        finder.revision = VNDetectFaceRectanglesRequestRevision3
        // Found, the largest first.
        guard (try? handler.perform([finder])) != nil,
            let faces = finder.results?.sorted(by: { Self.size($0) > Self.size($1) }), let nearest = faces.first
        else { return sample }
        // Two that are equally near: it isn't clear who's meant.
        if faces.count > 1, Self.size(nearest) < Self.size(faces[1]) * Self.clearlyNearer {
            // Said.
            sample.hasSeveral = true
            // Neither.
            return sample
        }
        // Eyes and nose.
        let landmarks = VNDetectFaceLandmarksRequest()
        // Only of this face.
        landmarks.inputFaceObservations = [nearest]
        // Everything that's asked of Vision in one go.
        var requests: [VNRequest] = [landmarks]
        // How sharp it is.
        let quality = VNDetectFaceCaptureQualityRequest()
        // Only of this face.
        quality.inputFaceObservations = [nearest]
        // Only when it's needed.
        if ratesQuality { requests.append(quality) }
        // Rectangles.
        let frames = VNDetectRectanglesRequest()
        // As narrow as a phone.
        frames.minimumAspectRatio = 0.4
        // Not tiny ones.
        frames.minimumSize = 0.15
        // Several; one of them may be a door.
        frames.maximumObservations = 6
        // Sure ones.
        frames.minimumConfidence = 0.7
        // In every second frame.
        if looksForFrame || ratesQuality { requests.append(frames) }
        // All of it.
        guard (try? handler.perform(requests)) != nil else { return sample }
        // The eyes and the nose.
        let points = landmarks.results?.first?.landmarks
        // All together.
        sample.face = FaceSample.Face(
            box: nearest.boundingBox, print: FacePrintBridge.print(of: nearest, with: handler),
            yaw: nearest.yaw?.doubleValue ?? 0, pitch: nearest.pitch?.doubleValue ?? 0,
            eyesOpen: Self.opening(points, box: nearest.boundingBox),
            noseOffset: Self.noseOffset(points), quality: quality.results?.first?.faceCaptureQuality.map(Double.init))
        // On a screen or a print.
        sample.isFramed = (frames.results ?? []).contains { Self.frames($0.boundingBox, nearest.boundingBox) }
        // Done.
        return sample
    }

    /// How much of the picture a face takes.
    /// - Parameter face: The face.
    private static func size(_ face: VNFaceObservation) -> CGFloat {
        // Its area.
        face.boundingBox.width * face.boundingBox.height
    }

    /// Whether a rectangle could be the edge of a phone or a print with this face on it: the whole face is
    /// inside, and there isn't much else.
    /// - Parameters:
    ///   - frame: The rectangle.
    ///   - face: The face.
    static func frames(_ frame: CGRect, _ face: CGRect) -> Bool {
        // Around the face.
        guard frame.contains(face), face.width > 0, face.height > 0 else { return false }
        // All four edges can be seen; the edge of the picture itself isn't one.
        guard CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: 0.02, dy: 0.02).contains(frame) else { return false }
        // Not a door or a window behind somebody, and not something on the face itself.
        let ratio = frame.width * frame.height / (face.width * face.height)
        // In between. Closer than three, it's the outline of the head.
        return ratio > 3 && ratio < frameSize
    }

    /// How open the eyes are: height divided by width, averaged over both.
    /// - Parameters:
    ///   - points: The parts of the face.
    ///   - box: The face, as shares of the picture.
    private static func opening(_ points: VNFaceLandmarks2D?, box: CGRect) -> Double? {
        // Both eyes.
        guard let left = points?.leftEye?.normalizedPoints, let right = points?.rightEye?.normalizedPoints else {
            // Not found.
            return nil
        }
        // One each.
        let values = [left, right].compactMap(opening(of:))
        // Both, so a wink or a hand doesn't count.
        guard values.count == 2 else { return nil }
        // The average.
        return (values[0] + values[1]) / 2
    }

    /// How open one eye is.
    /// - Parameter points: Its outline.
    static func opening(of points: [CGPoint]) -> Double? {
        // An outline.
        guard points.count >= 4 else { return nil }
        // From corner to corner.
        guard let first = points.min(by: { $0.x < $1.x }), let last = points.max(by: { $0.x < $1.x }),
            last.x > first.x
        else { return nil }
        // How far each point is above or below the line between the corners.
        let heights = points.map { point in
            // The line at this place.
            let share = (point.x - first.x) / (last.x - first.x)
            // The distance.
            return point.y - (first.y + (last.y - first.y) * share)
        }
        // From the lowest to the highest.
        guard let low = heights.min(), let high = heights.max() else { return nil }
        // Compared to the width.
        let opening = Double((high - low) / (last.x - first.x))
        // No eye is nearly as high as it's wide: then the outline is wrong.
        return opening <= widest ? opening : nil
    }

    /// How far the nose is from the middle between the eyes, in distances between the eyes.
    /// - Parameter points: The parts of the face.
    private static func noseOffset(_ points: VNFaceLandmarks2D?) -> Double? {
        // Both eyes and the nose.
        guard let left = points?.leftEye?.normalizedPoints, let right = points?.rightEye?.normalizedPoints,
            let nose = points?.nose?.normalizedPoints
        else { return nil }
        // Measured.
        return noseOffset(left: left, right: right, nose: nose)
    }

    /// The same, from the outlines.
    /// - Parameters:
    ///   - left: One eye.
    ///   - right: The other.
    ///   - nose: The nose.
    static func noseOffset(left: [CGPoint], right: [CGPoint], nose: [CGPoint]) -> Double? {
        // Their middles.
        guard let left = middle(left), let right = middle(right), let nose = middle(nose) else { return nil }
        // From eye to eye.
        let line = CGPoint(x: right.x - left.x, y: right.y - left.y)
        // Its length, squared.
        let length = line.x * line.x + line.y * line.y
        // Two different eyes.
        guard length > 0 else { return nil }
        // From the middle between them to the nose, measured along that line.
        let offset = CGPoint(x: nose.x - (left.x + right.x) / 2, y: nose.y - (left.y + right.y) / 2)
        // As a share of it.
        return Double((offset.x * line.x + offset.y * line.y) / length)
    }

    /// The middle of some points.
    /// - Parameter points: The points.
    private static func middle(_ points: [CGPoint]) -> CGPoint? {
        // Any.
        guard !points.isEmpty else { return nil }
        // Their sum.
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        // Divided.
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    /// How bright a frame is, from a few hundred of its points.
    /// - Parameter frame: The picture.
    static func brightness(of frame: CVPixelBuffer) -> Double {
        // Read only.
        guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return 0.5 }
        // Given back.
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        // The brightness is a plane of its own in the camera's format.
        guard CVPixelBufferGetPlaneCount(frame) >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(frame, 0) else {
            // Another format: nobody knows, so no light.
            return 0.5
        }
        // Its size.
        let (width, height) = (CVPixelBufferGetWidthOfPlane(frame, 0), CVPixelBufferGetHeightOfPlane(frame, 0))
        // One row after another.
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
        // Something in it.
        guard width >= 16, height >= 16 else { return 0.5 }
        // One byte per point.
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        // Added up.
        var sum = 0
        // How many.
        var count = 0
        // The middle half of the picture, where the face is: a lamp at the edge doesn't matter.
        for row in stride(from: height / 4, to: height * 3 / 4, by: max(1, height / 32)) {
            // A few in each row.
            for column in stride(from: width / 4, to: width * 3 / 4, by: max(1, width / 32)) {
                // One point.
                sum += Int(bytes[row * rowBytes + column])
                // Counted.
                count += 1
            }
        }
        // The average.
        return count == 0 ? 0.5 : Double(sum) / Double(count) / 255
    }
}
