#!/usr/bin/env swift
// Draws the app icon and writes every size the asset catalog needs.
//
// Usage: swift Scripts/make-icon.swift
//
// The mark is the island twice: shut above, open below. The shut one is exactly the hole of the
// open one. Change the numbers here and run it again; don't edit the pictures by hand.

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
    /// The shut island.
    var shut: CGRect
    /// The open island's outside.
    var open: CGRect
    /// The open island's hole.
    var hole: CGRect
    /// How strong the shadows are: 1 at full size, 0 for none.
    var depth: CGFloat
}

/// Works out the layout for an icon of `size` pixels.
func layout(size: CGFloat) -> Layout {
    // The smallest size is fitted to whole pixels by hand, or the gaps blur shut.
    if size == 16 {
        // A slightly larger tile than the grid's, as macOS's own small icons have.
        return Layout(
            tile: CGRect(x: 1, y: 1, width: 14, height: 14), corner: 3.4,
            shut: CGRect(x: 5, y: 3, width: 6, height: 2), open: CGRect(x: 3, y: 6, width: 10, height: 6),
            hole: CGRect(x: 5, y: 8, width: 6, height: 2), depth: 0)
    }
    // So is the next one.
    if size == 32 {
        // Three-pixel lines and a two-pixel gap.
        return Layout(
            tile: CGRect(x: 3, y: 3, width: 26, height: 26), corner: 6,
            shut: CGRect(x: 10, y: 7, width: 12, height: 5), open: CGRect(x: 7, y: 14, width: 18, height: 11),
            hole: CGRect(x: 10, y: 17, width: 12, height: 5), depth: 0.5)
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
        shut: scaled(316, 240, 392, 152), open: scaled(222, 448, 580, 340),
        hole: scaled(316, 542, 392, 152), depth: 1)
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

/// Both islands as one outline; filled with the even-odd rule, the hole stays open.
func markPath(_ layout: Layout) -> CGPath {
    // The outline.
    let path = CGMutablePath()
    // The shut one, the open one and its hole: all with round ends.
    for rect in [layout.shut, layout.open, layout.hole] {
        // Half the height makes the ends half circles.
        path.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
    }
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

/// Fills `path` with a shade that runs from `top` to `bottom`.
func shade(_ path: CGPath, from top: CGColor, to bottom: CGColor, in context: CGContext) {
    // Keep the clip to this call.
    context.saveGState()
    // Only inside the shape; even-odd keeps the mark's hole open.
    context.addPath(path)
    context.clip(using: .evenOdd)
    // Two colors, evenly mixed.
    let gradient = need(
        CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: nil), "a gradient")
    // The shape's height.
    let box = path.boundingBox
    // Straight down.
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.maxY), options: [])
    // Undo the clip.
    context.restoreGState()
}

/// Draws a soft shadow for `path`, `drop` pixels below it.
func shadow(_ path: CGPath, drop: CGFloat, blur: CGFloat, color: CGColor, in context: CGContext) {
    // Keep the shadow to this call.
    context.saveGState()
    // Shadows ignore the flipped axis, so down is negative here.
    context.setShadow(offset: CGSize(width: 0, height: -drop), blur: blur, color: color)
    // Something has to cast it; the real shape is drawn over this.
    context.setFillColor(CGColor(gray: 0.5, alpha: 1))
    // Cast it.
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
    // The tile and the mark.
    let tile = tilePath(layout.tile, radius: layout.corner)
    let mark = markPath(layout)
    // The tile lifts off what's behind it.
    shadow(
        tile, drop: 10 * unit, blur: 26 * unit, color: color(0, 0, 0, 0.3 * max(layout.depth, 0.6)), in: context)
    // White, a little darker toward the bottom.
    shade(tile, from: color(255, 255, 255), to: color(228, 230, 229), in: context)
    // The mark's shadow stays inside the tile.
    if layout.depth > 0 {
        // Keep the clip to this block.
        context.saveGState()
        // Inside the tile only.
        context.addPath(tile)
        context.clip()
        // Soft and close.
        shadow(
            mark, drop: 13 * unit, blur: 30 * unit, color: color(26, 36, 36, 0.34 * layout.depth), in: context)
        // Undo the clip.
        context.restoreGState()
    }
    // The island's black, a little lighter toward the top.
    shade(mark, from: color(39, 45, 45), to: color(0, 0, 0), in: context)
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
