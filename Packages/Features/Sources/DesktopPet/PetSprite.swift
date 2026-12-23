// CoreGraphics makes images from pixels.
import CoreGraphics
// Foundation provides data.
import Foundation

/// How a pet stands or lies.
enum PetPose: Int, CaseIterable, Sendable {
    /// On its feet.
    case stand
    /// One step.
    case stepA
    /// The other step.
    case stepB
    /// On the floor.
    case lie
    /// On the floor with closed eyes.
    case sleep
}

/// What can appear next to a pet for a moment.
enum PetEffect: String, CaseIterable, Sendable {
    /// It likes something.
    case heart
    /// Music.
    case note
    /// Heat.
    case drop
    /// Sleep.
    case zed
    /// Cold.
    case flake
    /// Something good.
    case spark
    /// Food.
    case bowl
    /// The toy.
    case ball
}

/// Turns the drawings into images.
enum PetSprite {
    /// How many pixels wide a pet's image is.
    static let width = 16
    /// How many pixels high it is, with room for a hat. The pet stands on the last row.
    static let height = 22

    /// The pixels of a pet: a color for each place, or nil where it's see-through.
    /// - Parameters:
    ///   - pet: The pet, with its coat and hat.
    ///   - pose: How it stands.
    static func pixels(of pet: Pet, pose: PetPose) -> [[UInt32?]] {
        // Its drawings.
        let drawing = pet.species.drawing
        // Its colors.
        var colors = drawing.body.colors
        // Those of its coat win.
        if drawing.coats.indices.contains(pet.coat) { colors.merge(drawing.coats[pet.coat]) { $1 } }
        // The body.
        var rows = drawing.body.rows
        // With closed eyes.
        if pose == .sleep { for (row, text) in drawing.asleep where rows.indices.contains(row) { rows[row] = text } }
        // What's under it.
        switch pose {
        // Legs.
        case .stand, .stepA, .stepB: rows += drawing.legs[pose.rawValue]
        // A line, or nothing.
        case .lie, .sleep: rows += [drawing.floor].compactMap { $0 }
        }
        // An empty picture.
        var pixels = [[UInt32?]](repeating: [UInt32?](repeating: nil, count: width), count: height)
        // The pet stands on the last row.
        let top = height - rows.count
        // Drawn.
        paint(rows, colors: colors, atX: 0, y: top, into: &pixels)
        // Something on its head.
        if let hat = pet.hat?.art {
            // In the middle of the head.
            let x = Int((drawing.head.x - Double(hat.width) / 2 + 0.5).rounded(.down))
            // Its last row lies on the head.
            paint(hat.rows, colors: hat.colors, atX: x, y: top + drawing.head.row - hat.height + 1, into: &pixels)
        }
        // Done.
        return pixels
    }

    /// Puts a drawing into a picture. What doesn't fit is left out.
    private static func paint(
        _ rows: [String], colors: [Character: UInt32], atX left: Int, y top: Int, into pixels: inout [[UInt32?]]
    ) {
        // Row by row.
        for (y, row) in rows.enumerated() where pixels.indices.contains(top + y) {
            // Pixel by pixel.
            for (x, character) in row.enumerated() where pixels[top + y].indices.contains(left + x) {
                // Dots are see-through.
                if let color = colors[character] { pixels[top + y][left + x] = color }
            }
        }
    }

    /// A pet as an image, one pixel for each of the drawing's.
    /// - Parameters:
    ///   - pet: The pet.
    ///   - pose: How it stands.
    static func image(of pet: Pet, pose: PetPose) -> CGImage? {
        // From its pixels.
        image(pixels(of: pet, pose: pose))
    }

    /// A drawing as an image.
    /// - Parameter art: The drawing.
    static func image(of art: PixelArt) -> CGImage? {
        // From its pixels.
        image(art.rows.map { row in row.map { art.colors[$0] } })
    }

    /// Makes an image.
    /// - Parameter pixels: The rows.
    private static func image(_ pixels: [[UInt32?]]) -> CGImage? {
        // Its size.
        let (width, height) = (pixels.first?.count ?? 0, pixels.count)
        // Four bytes for each: red, green, blue and whether it's there.
        var bytes = Data(capacity: width * height * 4)
        // Row by row.
        for row in pixels {
            // Pixel by pixel.
            for color in row {
                // Nothing, or a color.
                if let color {
                    // Solid.
                    bytes.append(contentsOf: [
                        UInt8(color >> 16 & 255), UInt8(color >> 8 & 255), UInt8(color & 255), 255,
                    ])
                } else {
                    // See-through.
                    bytes.append(contentsOf: [0, 0, 0, 0])
                }
            }
        }
        // As an image.
        guard width > 0, height > 0, let provider = CGDataProvider(data: bytes as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        // In the order the bytes were written.
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
