// AppKit provides NSImage.
import AppKit
// Core Image provides the blur.
import CoreImage.CIFilterBuiltins
// NotchKit provides the data.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// Makes a soft picture of a cover's colors.
enum SoftArtwork {
    /// The width the cover is made small to before it's blurred. Blurred colors don't need more.
    static let side: CGFloat = 96

    /// A small, blurred copy that can be stretched over a whole screen.
    /// - Parameter cover: The cover.
    static func make(from cover: CGImage) -> CGImage? {
        // For Core Image.
        let image = CIImage(cgImage: cover)
        // Something to work with.
        guard image.extent.width > 0, image.extent.height > 0 else { return nil }
        // Small.
        let scale = side / max(image.extent.width, image.extent.height)
        // The same picture, small, whose edge pixels go on forever so the blur doesn't darken them.
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        // Blurred.
        let blur = CIFilter.gaussianBlur()
        // What.
        blur.inputImage = small.clampedToExtent()
        // How much.
        blur.radius = 9
        // Drawn once, in the picture's own size.
        return blur.outputImage.flatMap { CIContext().createCGImage($0, from: small.extent) }
    }
}

/// The cover of what's playing behind the widgets. It's as tall as the widgets' area and fades out before
/// the clock and the password field, because it lies above both.
struct LockArtworkView: View {
    /// What features offer.
    let glances: GlanceCenter
    /// How it's shown.
    let style: LockArtworkStyle
    /// The picture that's shown.
    @State private var picture: NSImage?

    /// The picture, or nothing while nothing plays.
    var body: some View {
        // The cover now; a new track has a new one.
        let cover = glances.music?.read()?.artwork
        // The picture with soft edges.
        ZStack {
            // Loaded.
            if let picture {
                // As chosen.
                if style == .cover { whole(picture) } else { colors(picture) }
            }
        }
        // As large as the area.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Made anew for each cover.
        .task(id: cover.map(ObjectIdentifier.init)) { picture = load(cover) }
        // Decoration.
        .accessibilityHidden(true)
    }

    /// The colors across the whole width.
    /// - Parameter picture: The blurred picture.
    private func colors(_ picture: NSImage) -> some View {
        // Stretched; there are no shapes left that could look wrong.
        Image(nsImage: picture).resizable().interpolation(.high)
            // The wallpaper still shows a little.
            .opacity(0.85)
            // Soft above and below.
            .mask(fade(.vertical))
    }

    /// The whole cover in the middle.
    /// - Parameter picture: The cover.
    private func whole(_ picture: NSImage) -> some View {
        // As large as fits.
        Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            // Soft on all sides.
            .mask(fade(.vertical)).mask(fade(.horizontal))
    }

    /// Soft at both ends, full in between.
    /// - Parameter axis: Which ends.
    private func fade(_ axis: Axis) -> LinearGradient {
        // An eighth at each end.
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                .init(color: .black, location: 0.84), .init(color: .clear, location: 1),
            ], startPoint: axis == .vertical ? .top : .leading, endPoint: axis == .vertical ? .bottom : .trailing)
    }

    /// The picture for a cover.
    /// - Parameter cover: The small cover.
    private func load(_ cover: NSImage?) -> NSImage? {
        // Nothing plays, or it has no cover.
        guard let cover else { return nil }
        // The large one, as it came.
        if style == .cover { return glances.music?.read()?.largeArtwork() ?? cover }
        // The colors, from the small one.
        guard let image = cover.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let soft = SoftArtwork.make(from: image)
        else { return cover }
        // As a picture.
        return NSImage(cgImage: soft, size: NSSize(width: soft.width, height: soft.height))
    }
}
