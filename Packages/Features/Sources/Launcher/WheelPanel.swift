// AppKit provides the panel.
import AppKit
// NotchKit provides the command pictures.
import NotchKit
// SwiftUI draws the wheel.
import SwiftUI

/// Shows the wheel and says where the pointer is.
@MainActor
protocol WheelPresenting: AnyObject {
    /// Where the pointer is, y up.
    var pointer: CGPoint { get }
    /// The usable area of the screen with the pointer.
    var screen: CGRect { get }
    /// Whether any of the modifiers are still held.
    /// - Parameter modifiers: The modifiers.
    func isHolding(_ modifiers: NSEvent.ModifierFlags) -> Bool
    /// Shows the wheel.
    /// - Parameters:
    ///   - model: What's on it.
    ///   - center: Where its middle goes.
    func show(_ model: LauncherModel, at center: CGPoint)
    /// Takes it away.
    func hide()
}

/// The wheel in a floating panel that never takes the keyboard or clicks.
@MainActor
final class WheelPanelPresenter: WheelPresenting {
    /// The panel, while shown.
    private var panel: NSPanel?

    /// Creates a hidden wheel.
    init() {}

    /// Where the pointer is.
    var pointer: CGPoint { NSEvent.mouseLocation }

    /// The usable area of the screen with the pointer.
    var screen: CGRect {
        // The one it's on.
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        // A usual size when there's no screen at all.
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 800)
    }

    /// Whether any of the modifiers are still held.
    /// - Parameter modifiers: The modifiers.
    func isHolding(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        // A shortcut without modifiers is watched by its key only.
        modifiers.isEmpty || !NSEvent.modifierFlags.isDisjoint(with: modifiers)
    }

    /// Shows the wheel.
    /// - Parameters:
    ///   - model: What's on it.
    ///   - center: Where its middle goes.
    func show(_ model: LauncherModel, at center: CGPoint) {
        // Never two.
        hide()
        // A little room for the shadow and the pop.
        let side = WheelGeometry.diameter + 40
        // Around the middle.
        let frame = NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        // Not a window to click or switch to.
        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Over everything.
        panel.level = .popUpMenu
        // On every desktop, over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        // Only the wheel shows.
        panel.backgroundColor = .clear
        // See-through.
        panel.isOpaque = false
        // Drawn by the view.
        panel.hasShadow = false
        // Pointing is measured, not clicked.
        panel.ignoresMouseEvents = true
        // Freed by us.
        panel.isReleasedWhenClosed = false
        // The app is never in front.
        panel.hidesOnDeactivate = false
        // The wheel.
        panel.contentView = NSHostingView(rootView: WheelView(model: model))
        // Shown without taking the keyboard.
        panel.orderFrontRegardless()
        // Kept.
        self.panel = panel
    }

    /// Takes it away.
    func hide() {
        // Off the screen.
        panel?.orderOut(nil)
        // Freed.
        panel = nil
    }
}

/// The wheel: a dark disc, the icons around it and the chosen one's name in the middle.
struct WheelView: View {
    /// What's on it.
    let model: LauncherModel
    /// Whether it has popped in.
    @State private var isShown = false
    /// Whether movement is kept down.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The disc, the wedge, the icons and the name.
    var body: some View {
        // What's on it.
        let items = model.wheel
        // On top of each other.
        ZStack {
            // The disc, dark like the island.
            Circle().fill(.black.opacity(0.88))
                // A thin edge, so it's seen on black.
                .overlay(Circle().strokeBorder(.white.opacity(0.14)))
                // Its size.
                .frame(width: WheelGeometry.diameter, height: WheelGeometry.diameter)
                // Off the page.
                .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
            // The part pointed at.
            if let selection = model.selection, !items.isEmpty {
                // A wedge behind its icon.
                WheelWedge(index: selection, count: items.count)
                    // Lit.
                    .fill(.white.opacity(0.16))
                    // Inside the disc.
                    .frame(width: WheelGeometry.diameter - 8, height: WheelGeometry.diameter - 8)
            }
            // The icons.
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                // Its picture.
                CommandIcon(systemImage: item.systemImage, path: item.iconPath, size: 44)
                    // Symbols are white.
                    .foregroundStyle(.white)
                    // A little bigger when pointed at.
                    .scaleEffect(index == model.selection ? 1.16 : 1)
                    // On the circle.
                    .offset(WheelGeometry.offset(of: index, count: items.count))
                    // Quick, or not at all.
                    .animation(reduceMotion ? nil : .snappy(duration: 0.12), value: model.selection)
            }
            // The chosen one's name, or what to do.
            Text(verbatim: model.selection.map { items[$0].title } ?? "")
                // Readable.
                .font(.system(size: 12, weight: .semibold))
                // Bright.
                .foregroundStyle(.white)
                // Centered in the middle.
                .multilineTextAlignment(.center)
                // Two short lines.
                .lineLimit(2)
                // Inside the icons.
                .frame(width: 96)
        }
        // Grows a little as it appears.
        .scaleEffect(isShown || reduceMotion ? 1 : 0.92)
        // Fades in.
        .opacity(isShown ? 1 : 0)
        // Quick: the hand is already moving.
        .animation(.easeOut(duration: 0.1), value: isShown)
        // Pops in.
        .onAppear { isShown = true }
        // In the panel's middle.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A slice of the wheel.
struct WheelWedge: Shape {
    /// The slot.
    let index: Int
    /// How many there are.
    let count: Int

    /// The slice between the middle and the edge.
    /// - Parameter rect: The wheel's square.
    func path(in rect: CGRect) -> Path {
        // Half a slot each way, around the slot; -90° is up.
        let half = 180 / Double(count)
        // Its middle.
        let middle = Double(index) * 2 * half - 90
        // The middle of the wheel.
        let center = CGPoint(x: rect.midX, y: rect.midY)
        // Drawn around.
        var path = Path()
        // The outside.
        path.addArc(
            center: center, radius: rect.width / 2, startAngle: .degrees(middle - half),
            endAngle: .degrees(middle + half), clockwise: false)
        // Back along the dead zone.
        path.addArc(
            center: center, radius: WheelGeometry.deadZone + 12, startAngle: .degrees(middle + half),
            endAngle: .degrees(middle - half), clockwise: true)
        // Closed.
        path.closeSubpath()
        // Done.
        return path
    }
}
