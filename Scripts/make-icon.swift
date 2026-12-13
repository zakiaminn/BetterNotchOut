#!/usr/bin/env swift
// Draws the app icon and writes every size the asset catalog needs.
//
// Usage: swift Scripts/make-icon.swift
//
// The mark is a Mac's screen: the notch at the top edge, an island on the horizon and the Dock, left
// white, in front of it. Change the numbers here and run it again; don't edit the pictures by hand.

// Core Graphics draws the shapes.
import CoreGraphics
// Foundation finds the folder and builds paths.
import Foundation
// ImageIO writes PNG files.
import ImageIO
// The PNG type's identifier.
import UniformTypeIdentifiers

/// Hands back `value`, or stops with a message when there isn't one.
func need<Value>(_ value: Value?, _ what: String) -> Value {
    // None of these fail on a working Mac; say which one if it ever happens.
    guard let value else { fatalError("couldn't make \(what)") }
    // It's there.
    return value
}

/// Where one size's shapes go, in pixels from the top left.
struct Layout {
    /// The white tile.
    var tile: CGRect
    /// The tile's corner radius.
    var corner: CGFloat
    /// The notch, from the tile's top edge.
    var notch: CGRect
    /// The radius of its two lower corners.
    var notchCorner: CGFloat
    /// The radius of the curves where it meets the edge: 0 for none.
    var flare: CGFloat
    /// The island: its top, and the shore where its sides run out. It goes on down past the tile's bottom.
    var island: CGRect
    /// The Dock, a hole in the island.
    var dock: CGRect
    /// How strong the shadows are: 1 at full size, 0 for none.
    var depth: CGFloat
}

/// Works out the layout for an icon of `size` pixels.
func layout(size: CGFloat) -> Layout {
    // The smallest size is fitted to whole pixels by hand, or the Dock blurs away.
    if size == 16 {
        // A slightly larger tile than the grid's, as macOS's own small icons have.
        return Layout(
            tile: CGRect(x: 1, y: 1, width: 14, height: 14), corner: 3.4,
            notch: CGRect(x: 5, y: 1, width: 6, height: 3), notchCorner: 1.2, flare: 0,
            island: CGRect(x: 0, y: 8, width: 16, height: 5), dock: CGRect(x: 5, y: 12, width: 6, height: 1),
            depth: 0)
    }
    // So is the next one.
    if size == 32 {
        // A two-pixel Dock.
        return Layout(
            tile: CGRect(x: 3, y: 3, width: 26, height: 26), corner: 6,
            notch: CGRect(x: 11, y: 3, width: 10, height: 5), notchCorner: 2.4, flare: 1,
            island: CGRect(x: 1, y: 16, width: 30, height: 9), dock: CGRect(x: 10, y: 24, width: 12, height: 2),
            depth: 0.5)
    }
    // Every other size is the full drawing, made on a grid of 1024, scaled.
    let scale = size / 1024
    // Scales a rectangle.
    func scaled(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        // Each number times the scale.
        CGRect(x: x * scale, y: y * scale, width: width * scale, height: height * scale)
    }
    // Apple's grid puts an 824-point tile in the middle.
    return Layout(
        tile: scaled(100, 100, 824, 824), corner: 185.4 * scale,
        notch: scaled(347, 100, 330, 166), notchCorner: 82 * scale, flare: 30 * scale,
        island: scaled(52, 518, 920, 284), dock: scaled(323, 760, 378, 77), depth: 1)
}

/// A rounded square whose corners ease in, like the ones macOS draws.
func tilePath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    // One corner's points, as multiples of the radius: how far along one edge, how far along the next.
    let steps: [(CGFloat, CGFloat)] = [
        (1.528665, 0), (1.088492, 0), (0.868407, 0), (0.631494, 0.074911),
        (0.372824, 0.169059), (0.169059, 0.372824), (0.074911, 0.631494),
        (0, 0.868407), (0, 1.088492), (0, 1.528665),
    ]
    // Each corner: where it is, the way back along the edge we arrive on, and the way on.
    let corners: [(CGPoint, CGVector, CGVector)] = [
        // Top right, arriving from the left.
        (CGPoint(x: rect.maxX, y: rect.minY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: 1)),
        // Bottom right, arriving from above.
        (CGPoint(x: rect.maxX, y: rect.maxY), CGVector(dx: 0, dy: -1), CGVector(dx: -1, dy: 0)),
        // Bottom left, arriving from the right.
        (CGPoint(x: rect.minX, y: rect.maxY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -1)),
        // Top left, arriving from below.
        (CGPoint(x: rect.minX, y: rect.minY), CGVector(dx: 0, dy: 1), CGVector(dx: 1, dy: 0)),
    ]
    // The outline.
    let path = CGMutablePath()
    // Around the square.
    for (index, (corner, back, on)) in corners.enumerated() {
        // The corner's points in place.
        let points = steps.map { along, across in
            // From the corner, back along one edge and on along the other.
            CGPoint(
                x: corner.x + (back.dx * along + on.dx * across) * radius,
                y: corner.y + (back.dy * along + on.dy * across) * radius)
        }
        // Start at the first corner, or run a straight edge to the next.
        if index == 0 { path.move(to: points[0]) } else { path.addLine(to: points[0]) }
        // Ease into the corner.
        path.addCurve(to: points[3], control1: points[1], control2: points[2])
        // Around it.
        path.addCurve(to: points[6], control1: points[4], control2: points[5])
        // And out again.
        path.addCurve(to: points[9], control1: points[7], control2: points[8])
    }
    // Back to the start.
    path.closeSubpath()
    // Done.
    return path
}

/// The notch, hanging from the tile's top edge.
func notchPath(_ layout: Layout) -> CGPath {
    // Short names for what follows.
    let box = layout.notch
    let flare = layout.flare
    let round = layout.notchCorner
    // The outline.
    let path = CGMutablePath()
    // Start on the edge, left of the notch.
    path.move(to: CGPoint(x: box.minX - flare, y: box.minY))
    // Curve off the edge and down the left side.
    path.addArc(
        tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: flare)
    // Around the lower left corner.
    path.addArc(
        tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: round)
    // Around the lower right corner.
    path.addArc(
        tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.maxX, y: box.minY), radius: round)
    // Up the right side and back onto the edge.
    path.addArc(
        tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX + flare, y: box.minY),
        radius: flare)
    // Which ends here.
    path.addLine(to: CGPoint(x: box.maxX + flare, y: box.minY))
    // Over the edge and back, so no white shows along it.
    path.addLine(to: CGPoint(x: box.maxX + flare, y: 0))
    path.addLine(to: CGPoint(x: box.minX - flare, y: 0))
    path.closeSubpath()
    // Done.
    return path
}

/// The island with the Dock as a hole; filled with the even-odd rule, the hole stays open.
func islandPath(_ layout: Layout) -> CGPath {
    // Short names for what follows.
    let box = layout.island
    let half = box.width / 2
    // Past the tile's bottom edge, so no white shows along it.
    let floor = layout.tile.maxY + box.height
    // The outline.
    let path = CGMutablePath()
    // Start on the left shore.
    path.move(to: CGPoint(x: box.minX, y: box.maxY))
    // Up to the top: flat at the shore, flat again at the top.
    path.addCurve(
        to: CGPoint(x: box.midX, y: box.minY), control1: CGPoint(x: box.minX + half * 0.367, y: box.maxY),
        control2: CGPoint(x: box.minX + half * 0.479, y: box.minY))
    // And down the other side.
    path.addCurve(
        to: CGPoint(x: box.maxX, y: box.maxY), control1: CGPoint(x: box.maxX - half * 0.479, y: box.minY),
        control2: CGPoint(x: box.maxX - half * 0.367, y: box.maxY))
    // Down, across and back up.
    path.addLine(to: CGPoint(x: box.maxX, y: floor))
    path.addLine(to: CGPoint(x: box.minX, y: floor))
    path.closeSubpath()
    // Half the Dock's height makes its ends half circles.
    path.addRoundedRect(in: layout.dock, cornerWidth: layout.dock.height / 2, cornerHeight: layout.dock.height / 2)
    // Done.
    return path
}

/// The color space every picture uses.
let space = need(CGColorSpace(name: CGColorSpace.sRGB), "the color space")

/// A color from 0–255 values and an opacity.
func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    // Core Graphics wants 0–1.
    need(CGColor(colorSpace: space, components: [red / 255, green / 255, blue / 255, alpha]), "a color")
}

/// Fills `path` with a shade that runs from `top` to `bottom` over the height of `box`.
func shade(_ path: CGPath, over box: CGRect, from top: CGColor, to bottom: CGColor, in context: CGContext) {
    // Keep the clip to this call.
    context.saveGState()
    // Only inside the shape; even-odd keeps the Dock open.
    context.addPath(path)
    context.clip(using: .evenOdd)
    // Two colors, evenly mixed.
    let gradient = need(
        CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: nil), "a gradient")
    // Straight down, with the end colors carrying on past the box.
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.maxY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Undo the clip.
    context.restoreGState()
}

/// Draws only the soft shadow of `path`, `drop` pixels below it.
func shadow(_ path: CGPath, drop: CGFloat, blur: CGFloat, color: CGColor, in context: CGContext) {
    // Keep the shadow to this call.
    context.saveGState()
    // The shape that casts it stands far off the picture, so its own edge leaves no trace.
    let away = CGFloat(context.width) * 2
    // The shadow comes back by as much. It ignores the flipped axis, so down is negative here.
    context.setShadow(offset: CGSize(width: away, height: -drop), blur: blur, color: color)
    // Solid, for a full shadow.
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    // Cast it.
    context.translateBy(x: -away, y: 0)
    context.addPath(path)
    context.fillPath(using: .evenOdd)
    // Undo the shadow.
    context.restoreGState()
}

/// Draws the icon at `pixels` × `pixels`.
func icon(pixels: Int) -> CGImage {
    // The size as a drawing number.
    let size = CGFloat(pixels)
    // Where everything goes.
    let layout = layout(size: size)
    // Lengths below are written for the full size.
    let unit = size / 1024
    // An empty picture with an alpha channel.
    let context = need(
        CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), "an empty picture")
    // Put the origin at the top left, as the layout counts.
    context.translateBy(x: 0, y: size)
    context.scaleBy(x: 1, y: -1)
    // The tile, and the mark's two shapes.
    let tile = tilePath(layout.tile, radius: layout.corner)
    let mark = [notchPath(layout), islandPath(layout)]
    // The whole picture, for now.
    let canvas = CGPath(rect: CGRect(x: 0, y: 0, width: size, height: size), transform: nil)
    // White, a little darker toward the bottom.
    shade(canvas, over: layout.tile, from: color(255, 255, 255), to: color(228, 230, 229), in: context)
    // One shape after the other.
    for shape in mark {
        // A shadow on the tile, soft and close; none at the smallest size.
        if layout.depth > 0 {
            // It falls just below the shape.
            shadow(
                shape, drop: 13 * unit, blur: 30 * unit, color: color(26, 36, 36, 0.34 * layout.depth), in: context)
        }
        // The island's black, a little lighter toward the top.
        shade(shape, over: layout.tile, from: color(39, 45, 45), to: color(0, 0, 0), in: context)
    }
    // Cut away everything outside the tile, once, so black and white end on the same clean edge.
    context.setBlendMode(.destinationOut)
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.addPath(canvas)
    context.addPath(tile)
    context.fillPath(using: .evenOdd)
    // Behind it all, the tile's own shadow lifts it off what's there. It never gets thinner than a
    // pixel or so, or the white tile disappears on a white background at the smallest sizes.
    context.setBlendMode(.destinationOver)
    shadow(
        tile, drop: max(10 * unit, 0.3), blur: max(26 * unit, 2), color: color(0, 0, 0, size < 64 ? 0.5 : 0.3),
        in: context)
    // The finished picture.
    return need(context.makeImage(), "the picture")
}

/// Writes `image` as a PNG at `url`.
func write(_ image: CGImage, to url: URL) {
    // A PNG file with one picture in it.
    let file = need(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil), url.lastPathComponent)
    // Add the picture.
    CGImageDestinationAddImage(file, image, nil)
    // Write it, and stop if that fails.
    guard CGImageDestinationFinalize(file) else { fatalError("couldn't write \(url.lastPathComponent)") }
}

// The repository root: this file's folder's parent.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
// The catalog's icon folder.
let folder = root.appending(path: "App/Assets.xcassets/AppIcon.appiconset")
// Every pixel size macOS asks for; the catalog uses some of them twice (32 is also 16 at @2x).
for pixels in [16, 32, 64, 128, 256, 512, 1024] {
    // Draw and save it.
    write(icon(pixels: pixels), to: folder.appending(path: "icon-\(pixels).png"))
}
// Say where they went.
print("wrote 7 pictures to App/Assets.xcassets/AppIcon.appiconset")
