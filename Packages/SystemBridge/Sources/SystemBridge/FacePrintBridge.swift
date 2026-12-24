// CoreGraphics provides the face's rectangle.
import CoreGraphics
// Foundation provides the print's bytes and user defaults.
import Foundation
// Vision finds faces and computes prints.
import Vision

/// A face as numbers: two pictures of one person give similar numbers.
///
/// A print can't be turned back into a picture, but it does identify a person, so it's treated like a
/// secret: it's kept in the Keychain and never logged or exported.
public struct FacePrint: Codable, Equatable, Sendable {
    /// Which version of the system's face model made it; prints of different versions can't be compared.
    public let revision: Int
    /// The numbers.
    public let values: [Float]

    /// Creates a print.
    /// - Parameters:
    ///   - revision: The model's version.
    ///   - values: The numbers.
    public init(revision: Int, values: [Float]) {
        // The model.
        self.revision = revision
        // The numbers.
        self.values = values
    }

    /// How alike two prints are, from -1 to 1 (1 is the same picture); nil when they can't be compared.
    /// - Parameter other: Another print.
    public func similarity(to other: FacePrint) -> Float? {
        // The same model and the same length.
        guard revision == other.revision, values.count == other.values.count, !values.isEmpty else { return nil }
        // The products and both lengths.
        var product: Float = 0
        // This one's length, squared.
        var own: Float = 0
        // The other's.
        var others: Float = 0
        // Number by number.
        for (left, right) in zip(values, other.values) {
            // Together.
            product += left * right
            // Alone.
            own += left * left
            // Alone.
            others += right * right
        }
        // An empty print has no direction.
        guard own > 0, others > 0 else { return nil }
        // The angle between them.
        let similarity = product / (own * others).squareRoot()
        // Broken numbers compare to nothing.
        return similarity.isFinite ? similarity : nil
    }
}

/// Computes face prints with a request that's part of Vision but not of its public headers.
///
/// Vision's public requests find faces but can't tell people apart. Everything is computed on this
/// Mac. Each name is checked before it's used, because asking an object for something it doesn't have
/// would end the app.
///
/// It isn't an actor like other bridges: camera pictures can't cross to another thread, so whoever
/// has the picture calls this from its own queue.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.FacePrint.disabled -bool YES`.
public struct FacePrintBridge {
    /// The bridge's kill switch (`SystemBridge.FacePrint.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "FacePrint")
    /// The request's class.
    static let requestName = "VNCreateFaceprintRequest"
    /// What the request is given.
    private static let inputKey = "inputFaceObservations"
    /// What a result holds.
    private static let printKey = "faceprint"
    /// What a print holds.
    private static let bytesKey = "descriptorData"
    /// How many numbers a print may have; anything else isn't what we know.
    static let lengths = 64...1024

    /// Whether prints can be computed on this Mac, and if not, why.
    /// - Parameter defaults: The defaults the kill switch is in.
    public static func availability(in defaults: UserDefaults = .standard) -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !killSwitch.isEngaged(in: defaults) else { return .killed }
        // The request and its input.
        guard makeRequest() != nil else { return .symbolMissing(name: requestName) }
        // Ready.
        return .available
    }

    /// The version of the face model this Mac uses, or nil when prints can't be computed.
    public static func revision() -> Int? {
        // As the request says.
        makeRequest()?.revision
    }

    /// The print of a face in a picture, or nil when there is none.
    /// - Parameters:
    ///   - face: The face, found in this picture.
    ///   - handler: The picture's request handler.
    public static func print(of face: VNFaceObservation, with handler: VNImageRequestHandler) -> FacePrint? {
        // Switched off or missing.
        guard availability().isAvailable, let request = makeRequest() else { return nil }
        // Only this face.
        (request as NSObject).setValue([face], forKey: inputKey)
        // Computed; a failure means no print.
        guard (try? handler.perform([request])) != nil else { return nil }
        // One face in, one result out: more or fewer isn't what was asked.
        guard let results = request.results, results.count == 1, let result = results.first else { return nil }
        // The result has to be about the same face, and hold a print.
        guard result.responds(to: Selector((printKey))), let observation = result as? VNDetectedObjectObservation,
            sameFace(observation.boundingBox, face.boundingBox),
            let print = result.value(forKey: printKey) as? NSObject, print.responds(to: Selector((bytesKey))),
            let bytes = print.value(forKey: bytesKey) as? Data, let values = numbers(in: bytes)
        else { return nil }
        // With the model that made it.
        return FacePrint(revision: request.revision, values: values)
    }

    /// The request, if this macOS has it with the input it needs.
    private static func makeRequest() -> VNImageBasedRequest? {
        // The class.
        guard let kind = NSClassFromString(requestName) as? VNImageBasedRequest.Type else { return nil }
        // One request.
        let request = kind.init()
        // Its input can be set.
        guard request.responds(to: Selector(("setInputFaceObservations:"))) else { return nil }
        // Ready.
        return request
    }

    /// Whether two rectangles are about the same face. Results don't come in any order, so this is the
    /// only way to tell. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - first: One rectangle.
    ///   - second: The other.
    static func sameFace(_ first: CGRect, _ second: CGRect) -> Bool {
        // What they share.
        let shared = first.intersection(second)
        // Nothing.
        guard !shared.isNull, first.width > 0, second.width > 0 else { return false }
        // The areas.
        let common = shared.width * shared.height
        // Everything either covers.
        let all = first.width * first.height + second.width * second.height - common
        // Mostly the same place.
        return common / all > 0.5
    }

    /// The numbers in a print's bytes, or nil when they aren't what we know. Pure, so it's unit-tested.
    /// - Parameter bytes: The bytes.
    static func numbers(in bytes: Data) -> [Float]? {
        // Whole numbers of four bytes, and a sensible count.
        guard bytes.count.isMultiple(of: MemoryLayout<Float>.size),
            lengths.contains(bytes.count / MemoryLayout<Float>.size)
        else { return nil }
        // Read without assuming alignment.
        let values = bytes.withUnsafeBytes { raw in
            // One by one.
            stride(from: 0, to: raw.count, by: MemoryLayout<Float>.size).map {
                // Four bytes.
                raw.loadUnaligned(fromByteOffset: $0, as: Float.self)
            }
        }
        // Broken numbers mean another format.
        return values.allSatisfy(\.isFinite) && values.contains { $0 != 0 } ? values : nil
    }
}
