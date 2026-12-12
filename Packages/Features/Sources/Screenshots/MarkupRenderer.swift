import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// Draws a markup document into a finished picture. Redactions paint over the base picture's pixels first,
/// so nothing underneath survives in the output; then the marks, the frame and the watermark.
enum MarkupRenderer {
    /// Renders the document.
    /// - Parameters:
    ///   - document: The screenshot and its marks.
    ///   - watermarkImage: The watermark image, when the watermark is an image (loaded by the caller).
    /// - Returns: The finished picture, or nil if a drawing context couldn't be made.
    static func render(_ document: MarkupDocument, watermarkImage: CGImage? = nil) -> CGImage? {
        // The marked-up picture without its frame.
        guard let content = renderContent(document, watermarkImage: watermarkImage) else { return nil }
        // Unframed: that's the result.
        guard document.frame.isFramed else { return content }
        // Framed: the bigger canvas.
        let size = document.outputSize
        // A context for it.
        guard let context = makeContext(size) else { return nil }
        // The background.
        drawBackground(document.frame.background, in: context, size: size)
        // Where the picture goes (Core Graphics has its origin at the bottom left).
        let rect = CGRect(
            origin: CGPoint(x: document.frame.padding, y: document.frame.padding), size: document.imageSize)
        // The rounded shape.
        let shape = CGPath(
            roundedRect: rect, cornerWidth: document.frame.cornerRadius, cornerHeight: document.frame.cornerRadius,
            transform: nil)
        // The shadow first, cast by the shape filled with the picture's own edge.
        if document.frame.shadow {
            // Kept separate from the clip below.
            context.saveGState()
            // A soft shadow below the picture.
            context.setShadow(
                offset: CGSize(width: 0, height: -document.frame.padding * 0.2),
                blur: document.frame.padding * 0.5, color: CGColor(gray: 0, alpha: 0.35))
            // Something opaque to cast it.
            context.addPath(shape)
            // Any color; the picture covers it.
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            // Cast.
            context.fillPath()
            // Shadow off.
            context.restoreGState()
        }
        // Clip to the rounded shape.
        context.addPath(shape)
        // Everything after stays inside.
        context.clip()
        // The picture.
        context.draw(content, in: rect)
        // The framed result.
        return context.makeImage()
    }

    /// The picture with redactions, marks and watermark, unframed.
    /// - Parameters:
    ///   - document: The document.
    ///   - watermarkImage: The watermark image, if any.
    static func renderContent(_ document: MarkupDocument, watermarkImage: CGImage?) -> CGImage? {
        // The picture's size.
        let size = document.imageSize
        // A context for it.
        guard let context = makeContext(size) else { return nil }
        // The original picture.
        context.draw(document.image, in: CGRect(origin: .zero, size: size))
        // Redactions replace pixels before anything is drawn on top: no blur, no transparency.
        for case .redaction(let rect) in document.items {
            // Solid, opaque black.
            context.setFillColor(MarkupColor.black.cgColor)
            // Replace, don't blend.
            context.setBlendMode(.copy)
            // Over the area.
            context.fill(flip(rect, height: size.height))
        }
        // Normal blending for the rest.
        context.setBlendMode(.normal)
        // The other marks, in order.
        for item in document.items where !item.isRedaction { draw(item, in: context, height: size.height) }
        // The watermark on top.
        drawWatermark(document.watermark, image: watermarkImage, in: context, size: size)
        // The result.
        return context.makeImage()
    }

    /// Draws one mark.
    /// - Parameters:
    ///   - item: The mark.
    ///   - context: Where to draw.
    ///   - height: The picture's height, for flipping.
    private static func draw(_ item: MarkupItem, in context: CGContext, height: CGFloat) {
        // Each kind.
        switch item {
        // An arrow.
        case .arrow(let from, let to, let color, let width):
            // The ends in Core Graphics coordinates.
            drawArrow(
                from: flip(from, height: height), to: flip(to, height: height), color: color, width: width, in: context)
        // An outline.
        case .box(let rect, let color, let width):
            // Its color.
            context.setStrokeColor(color.cgColor)
            // Its width.
            context.setLineWidth(width)
            // Square corners look cleanest on screenshots.
            context.setLineJoin(.miter)
            // Inset so the line stays inside the rectangle.
            context.stroke(flip(rect, height: height).insetBy(dx: width / 2, dy: width / 2))
        // A highlighter stroke.
        case .highlight(let rect, let color):
            // Kept separate from other marks.
            context.saveGState()
            // Multiply keeps dark text dark under the color.
            context.setBlendMode(.multiply)
            // A see-through fill.
            context.setFillColor(color.opacity(0.45).cgColor)
            // Over the area.
            context.fill(flip(rect, height: height))
            // Back to normal.
            context.restoreGState()
        // Text.
        case .text(let string, let point, let color, let size):
            // Its top left, flipped.
            drawText(string, topLeft: flip(point, height: height), color: color, size: size, in: context)
        // Already painted into the picture.
        case .redaction:
            // Nothing more.
            break
        }
    }

    /// Draws an arrow with a filled head.
    /// - Parameters:
    ///   - from: The tail.
    ///   - to: The head's tip.
    ///   - color: Its color.
    ///   - width: The shaft's width.
    ///   - context: Where to draw.
    private static func drawArrow(from: CGPoint, to: CGPoint, color: MarkupColor, width: CGFloat, in context: CGContext)
    {
        // The direction.
        let angle = atan2(to.y - from.y, to.x - from.x)
        // The head's length grows with the line.
        let head = max(12, width * 4)
        // Where the shaft stops, so its square end hides under the head.
        let shaftEnd = CGPoint(x: to.x - cos(angle) * head * 0.8, y: to.y - sin(angle) * head * 0.8)
        // The color for both parts.
        context.setStrokeColor(color.cgColor)
        // The fill for the head.
        context.setFillColor(color.cgColor)
        // The shaft's width.
        context.setLineWidth(width)
        // A rounded tail.
        context.setLineCap(.round)
        // From the tail.
        context.move(to: from)
        // To the head's base.
        context.addLine(to: shaftEnd)
        // Draw the shaft.
        context.strokePath()
        // The head: a triangle with its tip at the end.
        context.move(to: to)
        // One back corner.
        context.addLine(to: CGPoint(x: to.x - cos(angle - .pi / 7) * head, y: to.y - sin(angle - .pi / 7) * head))
        // The other.
        context.addLine(to: CGPoint(x: to.x - cos(angle + .pi / 7) * head, y: to.y - sin(angle + .pi / 7) * head))
        // Closed.
        context.closePath()
        // Filled.
        context.fillPath()
    }

    /// Draws text whose first line's top is at a point, wrapping on new lines.
    /// - Parameters:
    ///   - string: The text.
    ///   - topLeft: Its top left in Core Graphics coordinates.
    ///   - color: Its color.
    ///   - size: The font size in pixels.
    ///   - context: Where to draw.
    private static func drawText(
        _ string: String, topLeft: CGPoint, color: MarkupColor, size: CGFloat, in context: CGContext
    ) {
        // The system font, bold enough to read on screenshots.
        let font =
            CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        // The styled text.
        let text = NSAttributedString(
            string: string,
            attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: color.cgColor,
            ])
        // Lays the text out.
        let setter = CTFramesetterCreateWithAttributedString(text)
        // How big it needs to be.
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(
            setter, CFRange(location: 0, length: 0), nil,
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), nil)
        // The box hanging down from the top left.
        let box = CGRect(
            x: topLeft.x, y: topLeft.y - fit.height, width: ceil(fit.width) + 1, height: ceil(fit.height) + 1)
        // The laid-out frame.
        let frame = CTFramesetterCreateFrame(
            setter, CFRange(location: 0, length: 0), CGPath(rect: box, transform: nil), nil)
        // Drawn.
        CTFrameDraw(frame, context)
    }

    /// Draws the watermark.
    /// - Parameters:
    ///   - watermark: Its settings.
    ///   - image: Its image, for an image watermark.
    ///   - context: Where to draw.
    ///   - size: The picture's size.
    private static func drawWatermark(_ watermark: Watermark, image: CGImage?, in context: CGContext, size: CGSize) {
        // The width it should take.
        let width = max(8, size.width * watermark.size)
        // What to draw and its size.
        let mark: (size: CGSize, draw: (CGRect) -> Void)
        // Each kind.
        switch watermark.content {
        // Nothing.
        case .none:
            // Done.
            return
        // Text, sized so its width matches.
        case .text(let string):
            // Nothing to show.
            guard !string.isEmpty else { return }
            // A size that makes the text about the wanted width.
            let fontSize = max(6, width / max(CGFloat(string.count), 1) * 1.8)
            // Its rough height.
            let height = fontSize * 1.3
            // White text with a dark edge would be nicer, but plain white reads on most shots.
            mark = (
                CGSize(width: width, height: height),
                { rect in
                    // Top left of the box.
                    drawText(
                        string, topLeft: CGPoint(x: rect.minX, y: rect.maxY), color: .white, size: fontSize, in: context
                    )
                }
            )
        // An image, scaled to the width.
        case .image:
            // Needs the loaded picture.
            guard let image, image.width > 0 else { return }
            // Keeps its proportions.
            let height = width * CGFloat(image.height) / CGFloat(image.width)
            // Drawn into the box.
            mark = (CGSize(width: width, height: height), { rect in context.draw(image, in: rect) })
        }
        // A margin from the edges.
        let margin = min(size.width, size.height) * 0.03
        // Where its center goes, on the grid (top-left fractions).
        let fractions = watermark.position.fractions
        // Horizontal center.
        let centerX = margin + mark.size.width / 2 + (size.width - margin * 2 - mark.size.width) * fractions.x
        // Vertical center, flipped to Core Graphics coordinates.
        let centerY =
            size.height - (margin + mark.size.height / 2 + (size.height - margin * 2 - mark.size.height) * fractions.y)
        // Kept apart from the rest.
        context.saveGState()
        // Its opacity.
        context.setAlpha(watermark.opacity)
        // Rotate around its center.
        context.translateBy(x: centerX, y: centerY)
        // Counterclockwise degrees.
        context.rotate(by: watermark.rotation * .pi / 180)
        // Draw it centered on the origin.
        mark.draw(
            CGRect(x: -mark.size.width / 2, y: -mark.size.height / 2, width: mark.size.width, height: mark.size.height))
        // Back to normal.
        context.restoreGState()
    }

    /// Fills the framed canvas with the background.
    /// - Parameters:
    ///   - background: The choice.
    ///   - context: Where to draw.
    ///   - size: The canvas size.
    private static func drawBackground(_ background: MarkupBackground, in context: CGContext, size: CGSize) {
        // The colors.
        guard let (start, end) = background.colors else { return }
        // A two-stop gradient.
        guard
            let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [start.cgColor, end.cgColor] as CFArray,
                locations: [0, 1])
        else { return }
        // Top left to bottom right.
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
    }

    /// A drawing context of a size, in sRGB with alpha.
    /// - Parameter size: The size in pixels.
    static func makeContext(_ size: CGSize) -> CGContext? {
        // Whole pixels.
        let width = Int(size.width.rounded())
        // Whole pixels.
        let height = Int(size.height.rounded())
        // Nothing to draw into.
        guard width > 0, height > 0 else { return nil }
        // An 8-bit RGBA bitmap.
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Turns a top-left rectangle into Core Graphics' bottom-left coordinates.
    /// - Parameters:
    ///   - rect: The rectangle.
    ///   - height: The picture's height.
    static func flip(_ rect: CGRect, height: CGFloat) -> CGRect {
        // Measured from the bottom.
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Turns a top-left point into Core Graphics' bottom-left coordinates.
    /// - Parameters:
    ///   - point: The point.
    ///   - height: The picture's height.
    static func flip(_ point: CGPoint, height: CGFloat) -> CGPoint {
        // Measured from the bottom.
        CGPoint(x: point.x, y: height - point.y)
    }
}

/// Reading and writing picture files.
enum ImageFiles {
    /// Encodes a picture as PNG or JPEG.
    /// - Parameters:
    ///   - image: The picture.
    ///   - type: `public.png` or `public.jpeg`.
    static func encode(_ image: CGImage, type: String) -> Data? {
        // Where the bytes go.
        let data = NSMutableData()
        // An encoder for the type.
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        // JPEGs at high quality; PNG ignores it.
        let options = [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        // The one picture.
        CGImageDestinationAddImage(destination, image, options)
        // Write it out.
        guard CGImageDestinationFinalize(destination) else { return nil }
        // The bytes.
        return data as Data
    }

    /// Reads a picture file.
    /// - Parameter url: The file.
    static func load(_ url: URL) -> CGImage? {
        // A decoder for the file.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // The first picture in it.
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A small version of a picture file, for thumbnails.
    /// - Parameters:
    ///   - url: The file.
    ///   - maxPixels: The longest side.
    static func thumbnail(_ url: URL, maxPixels: Int) -> CGImage? {
        // A decoder for the file.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Scaled down, turned upright, made even if the file has none built in.
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary
        // The thumbnail.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// The type to write for a file extension.
    /// - Parameter fileExtension: `png` or `jpg`.
    static func type(forExtension fileExtension: String) -> String {
        // JPEG for jpg and jpeg, PNG otherwise.
        ["jpg", "jpeg"].contains(fileExtension.lowercased()) ? "public.jpeg" : "public.png"
    }
}
