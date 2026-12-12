import CoreGraphics
import Foundation
import Vision

/// A code found on screen (QR, Aztec, barcode…).
struct ScreenCode: Equatable, Sendable, Identifiable {
    /// What it says.
    var payload: String
    /// Its kind, such as "QR".
    var kind: String
    /// A stable identity for lists.
    var id: String { kind + ":" + payload }
    /// The link it holds, if it's a web or app link.
    var url: URL? {
        // Only absolute links with a scheme the system can open.
        guard let url = URL(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = url.scheme?.lowercased(),
            ["http", "https", "mailto", "tel", "sms", "facetime"].contains(scheme)
        else { return nil }
        // It.
        return url
    }
}

/// Something useful found in recognized text.
enum TextDetail: Equatable, Sendable, Identifiable {
    /// A web address or email link.
    case link(URL, String)
    /// A date (and maybe time).
    case date(Date, String)
    /// A phone number.
    case phone(String)
    /// A postal address.
    case address(String)

    /// The text it was found in.
    var text: String {
        // Each case.
        switch self {
        // The words that made it.
        case .link(_, let text), .date(_, let text): text
        // The number or address itself.
        case .phone(let text), .address(let text): text
        }
    }

    /// A stable identity for lists.
    var id: String {
        // The kind and the words.
        switch self {
        // Links.
        case .link: "link:" + text
        // Dates.
        case .date: "date:" + text
        // Phones.
        case .phone: "phone:" + text
        // Addresses.
        case .address: "address:" + text
        }
    }
}

/// One line Vision read, with where it sits (Vision's normalized box, origin bottom left).
struct RecognizedLine: Equatable, Sendable {
    /// The words.
    var text: String
    /// Where it is in the picture, 0…1 with the origin at the bottom left.
    var box: CGRect
}

/// Reads text and codes from pictures, all on the Mac.
enum ScreenTextReader {
    /// Why reading failed.
    enum Failure: Error, Equatable {
        /// Vision couldn't run.
        case vision(String)
    }

    /// Recognizes the text in a picture, in reading order.
    /// - Parameters:
    ///   - image: The picture.
    ///   - accurate: Slower, better recognition (otherwise the fast one).
    static func text(in image: CGImage, accurate: Bool) async throws -> String {
        // Vision blocks, so it runs off the main thread.
        try await Task.detached(priority: .userInitiated) {
            // The request.
            let request = VNRecognizeTextRequest()
            // Accurate or fast.
            request.recognitionLevel = accurate ? .accurate : .fast
            // Fix likely misreadings.
            request.usesLanguageCorrection = accurate
            // Any language Vision knows.
            request.automaticallyDetectsLanguage = true
            // Run it.
            do {
                // On the picture.
                try VNImageRequestHandler(cgImage: image).perform([request])
            } catch {
                // Said plainly.
                throw Failure.vision(error.localizedDescription)
            }
            // Each line's best reading and its place.
            let lines = (request.results ?? []).compactMap { observation -> RecognizedLine? in
                // The best candidate.
                guard let best = observation.topCandidates(1).first else { return nil }
                // With its box.
                return RecognizedLine(text: best.string, box: observation.boundingBox)
            }
            // Joined in reading order.
            return join(lines)
        }.value
    }

    /// Finds the codes in a picture.
    /// - Parameter image: The picture.
    static func codes(in image: CGImage) async throws -> [ScreenCode] {
        // Vision blocks, so it runs off the main thread.
        try await Task.detached(priority: .userInitiated) {
            // Every kind Vision knows.
            let request = VNDetectBarcodesRequest()
            // Run it.
            do {
                // On the picture.
                try VNImageRequestHandler(cgImage: image).perform([request])
            } catch {
                // Said plainly.
                throw Failure.vision(error.localizedDescription)
            }
            // The codes, once each, in the order found.
            var seen = Set<String>()
            // Readable ones only.
            return (request.results ?? []).compactMap { observation -> ScreenCode? in
                // What it says.
                guard let payload = observation.payloadStringValue, !payload.isEmpty else { return nil }
                // Its kind's short name.
                let code = ScreenCode(payload: payload, kind: kindName(observation.symbology))
                // Not twice.
                return seen.insert(code.id).inserted ? code : nil
            }
        }.value
    }

    /// A short name for a code kind.
    /// - Parameter symbology: Vision's kind.
    static func kindName(_ symbology: VNBarcodeSymbology) -> String {
        // The common ones by name.
        switch symbology {
        // Square codes.
        case .qr, .microQR: "QR"
        // Aztec.
        case .aztec: "Aztec"
        // Boarding passes and IDs.
        case .pdf417, .microPDF417: "PDF417"
        // Data Matrix.
        case .dataMatrix: "Data Matrix"
        // Product barcodes.
        case .ean13, .ean8, .upce: "EAN"
        // Anything else is a barcode.
        default: "Barcode"
        }
    }

    /// Joins recognized lines in reading order: top to bottom, and left to right within a line.
    /// - Parameter lines: The lines with their boxes.
    static func join(_ lines: [RecognizedLine]) -> String {
        // Top first (Vision's origin is the bottom), then left first.
        let sorted = lines.sorted { first, second in
            // On the same row when their middles are within half a line of each other.
            if abs(first.box.midY - second.box.midY) < min(first.box.height, second.box.height) / 2 {
                // Left first.
                return first.box.minX < second.box.minX
            }
            // Higher first.
            return first.box.midY > second.box.midY
        }
        // The text so far.
        var result = ""
        // The previous line, to tell rows apart.
        var previous: RecognizedLine?
        // Each line.
        for line in sorted {
            // A space between pieces on one row, a line break between rows.
            if let previous {
                // Same row?
                let sameRow = abs(previous.box.midY - line.box.midY) < min(previous.box.height, line.box.height) / 2
                // Separated.
                result += sameRow ? " " : "\n"
            }
            // The words.
            result += line.text
            // Remembered.
            previous = line
        }
        // Done.
        return result
    }

    /// Finds links, dates, phone numbers and addresses in text.
    /// - Parameter text: The text.
    static func details(in text: String) -> [TextDetail] {
        // Each kind the system detector knows.
        let types: NSTextCheckingResult.CheckingType = [.link, .date, .phoneNumber, .address]
        // The detector (only fails for unknown types).
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        // The text as an NSString for ranges.
        let source = text as NSString
        // Once each.
        var seen = Set<String>()
        // Each match.
        return detector.matches(in: text, range: NSRange(location: 0, length: source.length)).compactMap { match in
            // The words it covers.
            let words = source.substring(with: match.range)
            // Its kind.
            let detail: TextDetail?
            // By type.
            switch match.resultType {
            // A link.
            case .link: detail = match.url.map { .link($0, words) }
            // A date.
            case .date: detail = match.date.map { .date($0, words) }
            // A phone number.
            case .phoneNumber: detail = .phone(match.phoneNumber ?? words)
            // An address.
            case .address: detail = .address(words)
            // Nothing else was asked for.
            default: detail = nil
            }
            // Not twice.
            guard let detail, seen.insert(detail.id).inserted else { return nil }
            // It.
            return detail
        }
    }
}
