// AppKit provides windows.
import AppKit
// NotchKit provides the settings.
import NotchKit
// QuartzCore moves layers without waking the app up.
import QuartzCore

/// What a pet stands on.
struct PetGround: Equatable, Sendable {
    /// What it is.
    enum Kind: Equatable, Sendable {
        /// The lower edge of a display, by the display's ID.
        case floor(String)
        /// The upper edge of a window, by the window's number.
        case window(CGWindowID)
    }

    /// What it is.
    let kind: Kind
    /// Its left end, in AppKit's coordinates.
    var x: CGFloat
    /// Its height.
    var y: CGFloat
    /// How wide it is.
    var width: CGFloat

    /// Whether it's a window.
    var isWindow: Bool {
        // Anything else is a floor.
        if case .window = kind { true } else { false }
    }
}

/// What the user does with the pet on the screen.
@MainActor
protocol PetStageDelegate: AnyObject {
    /// It was clicked.
    func petWasPatted()
    /// It was carried somewhere.
    /// - Parameter point: Where the pointer let go, in AppKit's coordinates.
    func petWasDropped(at point: CGPoint)
    /// The menu of a right-click.
    func petMenu() -> NSMenu
    /// Something else covers it, or doesn't any more.
    func petVisibilityChanged()
}

/// Where a pet is shown. Every movement says how long it takes and runs by itself; tests bring their own
/// stage.
@MainActor
protocol PetStaging: AnyObject {
    /// Who is told what the user does.
    var delegate: (any PetStageDelegate)? { get set }
    /// Whether anything of it can be seen.
    var isVisible: Bool { get }
    /// Where the pet is on its ground, from 0 to 1.
    var place: Double { get }
    /// What it stands on.
    var ground: PetGround? { get }
    /// How wide the pet is, in points.
    var petWidth: CGFloat { get }

    /// Changes what the pet looks like.
    func dress(_ pet: Pet, scale: CGFloat)
    /// Puts it somewhere at once.
    func enter(_ ground: PetGround, at place: Double, behindWindows: Bool)
    /// Moves the ground under it, as when its window is dragged.
    func shift(to ground: PetGround)
    /// Changes the pose.
    func pose(_ pose: PetPose)
    /// Walks to a place. Faster for a ball.
    func walk(to place: Double, speed: Double) -> TimeInterval
    /// Jumps on the spot.
    func hop() -> TimeInterval
    /// Dances.
    func dance() -> TimeInterval
    /// Shakes a little.
    func shiver() -> TimeInterval
    /// Jumps to another ground.
    func leap(to ground: PetGround, at place: Double) -> TimeInterval
    /// Lets something appear next to it.
    func show(_ effect: PetEffect, times: Int) -> TimeInterval
    /// The movement is over: the pet can be clicked where it is now.
    func settle()
    /// Stops every movement where it is.
    func freeze()
    /// Says why the pet does what it does, for the pointer that rests on it.
    func explain(_ text: String)
    /// Takes it away.
    func leave()
}

/// The real stage: a strip as wide as the ground, through which all clicks go, and a small window over the
/// pet that takes them. The strip lets Core Animation move the pet, so the app sleeps while it walks.
@MainActor
final class PetStage: NSObject, PetStaging, NSWindowDelegate {
    /// How many points a pet walks in a second, for each point of a pixel.
    private static let speed: CGFloat = 13
    /// The room above a pet, for jumps and hearts, in pixels.
    private static let headroom: CGFloat = 16

    /// Who is told what the user does.
    weak var delegate: (any PetStageDelegate)?
    /// What it stands on.
    private(set) var ground: PetGround?
    /// Where it is, from 0 to 1.
    private(set) var place = 0.5
    /// Points for each pixel.
    private var scale: CGFloat = 3
    /// The images of its poses.
    private var images: [PetPose: CGImage] = [:]
    /// The images of the effects, made once.
    private var effects: [PetEffect: CGImage] = [:]
    /// The pose it's in.
    private var pose = PetPose.stand

    /// The strip.
    private let strip: NSPanel
    /// The window that takes clicks.
    private let handle: NSPanel
    /// Takes the clicks.
    private let handleView = PetHandleView()
    /// Moves along the ground and jumps.
    private let mover = CALayer()
    /// The pet itself, which turns around.
    private let sprite = CALayer()
    /// What appears next to it.
    private let effect = CALayer()

    /// How wide the pet is.
    var petWidth: CGFloat { CGFloat(PetSprite.width) * scale }
    /// How high it is.
    private var petHeight: CGFloat { CGFloat(PetSprite.height) * scale }

    /// Whether anything of it can be seen.
    var isVisible: Bool { strip.isVisible && strip.occlusionState.contains(.visible) }

    /// Creates the stage. Nothing is shown yet.
    /// - Parameter settings: The settings, for screenshots.
    init(settings: SettingsStore) {
        // Both windows.
        (strip, handle) = (Self.panel(), Self.panel())
        // Set up.
        super.init()
        // All clicks go through.
        strip.ignoresMouseEvents = true
        // Told when it's covered.
        strip.delegate = self
        // As the setting says.
        for panel in [strip, handle] {
            // Shown in screenshots or not.
            panel.sharingType = settings[BehaviorSettings.capturePrivacy] == .visible ? .readOnly : .none
        }
        // A view that's only a layer.
        let view = NSView()
        // Ours.
        view.layer = CALayer()
        // On.
        view.wantsLayer = true
        // In the strip.
        strip.contentView = view
        // It stands on its feet.
        (mover.anchorPoint, sprite.anchorPoint) = (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 0))
        // Pixels stay pixels.
        for layer in [sprite, effect] { layer.magnificationFilter = .nearest }
        // Not there yet.
        effect.opacity = 0
        // The pet, and what's next to it.
        mover.addSublayer(sprite)
        // On top.
        mover.addSublayer(effect)
        // On the ground.
        view.layer?.addSublayer(mover)
        // Clicks.
        handle.contentView = handleView
        // To us.
        handleView.stage = self
    }

    /// A window without a frame that never takes the keyboard.
    private static func panel() -> NSPanel {
        // Clicking it leaves the front app in front.
        let panel = PetPanel(
            contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        // See-through.
        panel.isOpaque = false
        // Nothing around it.
        panel.backgroundColor = .clear
        // No shadow.
        panel.hasShadow = false
        // Always there.
        panel.hidesOnDeactivate = false
        // On every Space, but not over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        // We keep it.
        panel.isReleasedWhenClosed = false
        // Not in a list.
        panel.isExcludedFromWindowsMenu = true
        // No zoom.
        panel.animationBehavior = .none
        // Made.
        return panel
    }

    /// Runs changes without Core Animation's own animations.
    private func atOnce(_ changes: () -> Void) {
        // One step.
        CATransaction.begin()
        // Without animations.
        CATransaction.setDisableActions(true)
        // Changed.
        changes()
        // Done.
        CATransaction.commit()
    }

    /// Changes what the pet looks like.
    func dress(_ pet: Pet, scale: CGFloat) {
        // How large.
        self.scale = scale
        // Every pose.
        for pose in PetPose.allCases { images[pose] = PetSprite.image(of: pet, pose: pose) }
        // At once.
        atOnce {
            // As large as the pet.
            mover.bounds = CGRect(x: 0, y: 0, width: petWidth, height: petHeight)
            // The same.
            sprite.bounds = mover.bounds
            // On the ground.
            sprite.position = CGPoint(x: petWidth / 2, y: 0)
            // How it stands.
            sprite.contents = images[pose]
        }
        // The strip's height follows.
        if let ground { layOut(ground) }
    }

    /// Puts it somewhere at once.
    func enter(_ ground: PetGround, at place: Double, behindWindows: Bool) {
        // Above all windows, or right above the widgets on the desktop.
        let level =
            behindWindows ? NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 2) : NSWindow.Level.floating
        // Both.
        (strip.level, handle.level) = (level, level)
        // Nothing moves.
        freeze()
        // There.
        self.place = min(max(place, 0), 1)
        // Laid out.
        layOut(ground)
        // Shown.
        strip.orderFrontRegardless()
        // Clickable.
        settle()
    }

    /// Moves the ground under it.
    func shift(to ground: PetGround) {
        // The strip.
        layOut(ground)
        // And the clicks.
        settle()
    }

    /// Puts the strip on its ground.
    private func layOut(_ ground: PetGround) {
        // Kept.
        self.ground = ground
        // As wide as the ground, with room above the pet.
        let frame = CGRect(
            x: ground.x, y: ground.y, width: ground.width, height: petHeight + Self.headroom * scale)
        // Only if it's new.
        if strip.frame != frame { strip.setFrame(frame, display: false) }
        // The pet stays where it was on it.
        atOnce { mover.position = CGPoint(x: x(for: place), y: 0) }
    }

    /// The middle of the pet for a place, so it never leaves the ground.
    private func x(for place: Double) -> CGFloat {
        // Half a pet from each end.
        let room = max((ground?.width ?? 0) - petWidth, 0)
        // In between.
        return petWidth / 2 + room * place
    }

    /// Changes the pose.
    func pose(_ pose: PetPose) {
        // Kept.
        self.pose = pose
        // Shown.
        atOnce { sprite.contents = images[pose] }
    }

    /// Turns it left or right.
    private func turn(right: Bool) {
        // Turned around for the left.
        atOnce { sprite.transform = right ? CATransform3DIdentity : CATransform3DMakeScale(-1, 1, 1) }
    }

    /// Walks to a place.
    func walk(to place: Double, speed: Double) -> TimeInterval {
        // From here.
        let start = x(for: self.place)
        // To there.
        let end = x(for: min(max(place, 0), 1))
        // How long.
        let duration = Double(abs(end - start) / (Self.speed * scale)) / max(speed, 0.1)
        // It's there already.
        guard duration > 0.2 else { return 0 }
        // No clicks on the way.
        handle.orderOut(nil)
        // Where to.
        turn(right: end > start)
        // It ends up there, on its feet.
        self.place = min(max(place, 0), 1)
        // Standing.
        pose(.stand)
        // There at once, as far as we're concerned.
        atOnce { mover.position.x = end }
        // Shown is the way.
        let way = CABasicAnimation(keyPath: "position.x")
        // From here.
        way.fromValue = start
        // To there.
        way.toValue = end
        // Evenly.
        way.duration = duration
        // On its way.
        mover.add(way, forKey: "walk")
        // One leg after the other.
        let steps = CAKeyframeAnimation(keyPath: "contents")
        // Four pictures.
        steps.values = [PetPose.stepA, .stand, .stepB, .stand].compactMap { images[$0] }
        // One after another, without fading.
        steps.calculationMode = .discrete
        // Quicker when it runs.
        steps.duration = 0.56 / max(speed, 0.1)
        // All the way.
        steps.repeatDuration = duration
        // Stepping.
        sprite.add(steps, forKey: "steps")
        // That long.
        return duration
    }

    /// Jumps on the spot.
    func hop() -> TimeInterval {
        // Up and down, twice.
        let jump = CAKeyframeAnimation(keyPath: "position.y")
        // The heights.
        jump.values = [0, 7 * scale, 0, 4 * scale, 0]
        // When.
        jump.keyTimes = [0, 0.28, 0.56, 0.78, 1]
        // Slow at the top.
        jump.timingFunctions = [.easeOut, .easeIn, .easeOut, .easeIn].map { CAMediaTimingFunction(name: $0) }
        // Short.
        jump.duration = 0.62
        // Jumping.
        mover.add(jump, forKey: "jump")
        // That long.
        return jump.duration
    }

    /// Dances.
    func dance() -> TimeInterval {
        // From one side to the other.
        let sway = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        // A little.
        sway.values = [0, 0.13, 0, -0.13, 0]
        // One beat to each side.
        sway.duration = 1
        // Six times.
        sway.repeatCount = 6
        // Swaying.
        mover.add(sway, forKey: "sway")
        // Up on each beat.
        let bounce = CAKeyframeAnimation(keyPath: "position.y")
        // A little.
        bounce.values = [0, 2 * scale, 0]
        // Twice for each sway.
        bounce.duration = 0.5
        // As long.
        bounce.repeatCount = 12
        // Bouncing.
        mover.add(bounce, forKey: "jump")
        // That long.
        return 6
    }

    /// Shakes a little.
    func shiver() -> TimeInterval {
        // From side to side.
        let shake = CAKeyframeAnimation(keyPath: "position.x")
        // Around where it is.
        shake.isAdditive = true
        // Half a pixel.
        shake.values = [0, scale * 0.5, 0, -scale * 0.5, 0]
        // Quickly.
        shake.duration = 0.12
        // For two seconds.
        shake.repeatCount = 16
        // Shaking.
        mover.add(shake, forKey: "shake")
        // That long.
        return 1.92
    }

    /// Jumps to another ground.
    func leap(to ground: PetGround, at place: Double) -> TimeInterval {
        // No clicks on the way.
        handle.orderOut(nil)
        // On the new ground at once.
        self.place = min(max(place, 0), 1)
        // Laid out.
        layOut(ground)
        // On its feet.
        pose(.stand)
        // It comes down from above.
        let fall = CAKeyframeAnimation(keyPath: "position.y")
        // With a small bounce.
        fall.values = [12 * scale, 0, 3 * scale, 0]
        // When.
        fall.keyTimes = [0, 0.55, 0.78, 1]
        // Faster and faster.
        fall.timingFunctions = [.easeIn, .easeOut, .easeIn].map { CAMediaTimingFunction(name: $0) }
        // Short.
        fall.duration = 0.6
        // Falling.
        mover.add(fall, forKey: "jump")
        // Out of nowhere.
        let appear = CABasicAnimation(keyPath: "opacity")
        // From nothing.
        appear.fromValue = 0
        // To the whole pet.
        appear.toValue = 1
        // Quickly.
        appear.duration = 0.2
        // Appearing.
        mover.add(appear, forKey: "appear")
        // That long.
        return fall.duration
    }

    /// Lets something appear next to it.
    func show(_ effect: PetEffect, times: Int) -> TimeInterval {
        // Made once.
        let image = effects[effect] ?? PetSprite.image(of: effect.art)
        // Kept.
        effects[effect] = image
        // None.
        guard let image else { return 0 }
        // Two thirds of a pet's pixels are enough, except for things on the floor.
        let isOnFloor = effect == .bowl || effect == .ball
        // Its size.
        let size = CGSize(
            width: CGFloat(image.width) * scale * (isOnFloor ? 1 : 0.7),
            height: CGFloat(image.height) * scale * (isOnFloor ? 1 : 0.7))
        // At once.
        atOnce {
            // The picture.
            self.effect.contents = image
            // Its size.
            self.effect.bounds = CGRect(origin: .zero, size: size)
            // On the floor in front of it, or above its head.
            self.effect.position =
                isOnFloor
                ? CGPoint(x: petWidth + size.width * 0.3, y: size.height / 2)
                : CGPoint(x: petWidth * 0.8, y: petHeight * 0.8)
        }
        // There for a moment.
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        // In and out.
        fade.values = [0, 1, 1, 0]
        // Mostly there.
        fade.keyTimes = [0, 0.15, 0.75, 1]
        // Upwards, unless it lies on the floor.
        let rise = CABasicAnimation(keyPath: "position.y")
        // From there on.
        rise.isAdditive = true
        // From here.
        rise.fromValue = 0
        // A few pixels, unless the user doesn't want movement.
        rise.toValue = isOnFloor || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 6 * scale
        // Both together.
        let both = CAAnimationGroup()
        // In one.
        both.animations = [fade, rise]
        // Longer on the floor.
        both.duration = isOnFloor ? 2.6 : 1.5
        // Again.
        both.repeatCount = Float(max(times, 1))
        // Appearing.
        self.effect.add(both, forKey: "effect")
        // That long.
        return both.duration * Double(max(times, 1))
    }

    /// The movement is over.
    func settle() {
        // Not there.
        guard let ground, strip.isVisible else { return }
        // Around the pet, without the room for its hat.
        let frame = CGRect(
            x: ground.x + x(for: place) - petWidth / 2, y: ground.y, width: petWidth, height: petHeight * 0.75)
        // There.
        handle.setFrame(frame, display: true)
        // Clickable.
        handle.orderFrontRegardless()
    }

    /// Stops every movement.
    func freeze() {
        // The three layers.
        for layer in [mover, sprite, effect] { layer.removeAllAnimations() }
    }

    /// Says why the pet does what it does.
    func explain(_ text: String) {
        // Shown when the pointer rests on it.
        handleView.toolTip = text
    }

    /// Takes it away.
    func leave() {
        // Nothing moves.
        freeze()
        // No ground.
        ground = nil
        // Gone.
        handle.orderOut(nil)
        // Gone.
        strip.orderOut(nil)
    }

    /// Closes the windows for good.
    func close() {
        // Gone.
        leave()
        // Nobody listens.
        strip.delegate = nil
        // For good.
        handle.close()
        // Both.
        strip.close()
    }

    /// Something covers it, or doesn't any more.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        // Passed on.
        delegate?.petVisibilityChanged()
    }

    /// The pointer carries the pet.
    /// - Parameter point: Where the pointer is, in AppKit's coordinates.
    fileprivate func carry(to point: CGPoint) {
        // Something to stand on.
        guard let ground else { return }
        // Nothing else moves it.
        freeze()
        // On its feet.
        pose(.stand)
        // Under the pointer, as far as the ground goes.
        let room = max(ground.width - petWidth, 1)
        // From 0 to 1.
        place = min(max(Double((point.x - ground.x - petWidth / 2) / room), 0), 1)
        // There.
        atOnce { mover.position.x = x(for: place) }
    }

    /// The pointer let go.
    /// - Parameter point: Where.
    fileprivate func drop(at point: CGPoint) {
        // Clickable again.
        settle()
        // Passed on.
        delegate?.petWasDropped(at: point)
    }
}

/// A panel that never takes the keyboard and stays where it's put.
private final class PetPanel: NSPanel {
    /// Never.
    override var canBecomeKey: Bool { false }
    /// Never.
    override var canBecomeMain: Bool { false }

    /// Stays where it's put.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // As asked.
        frameRect
    }
}

/// Takes clicks for the pet: one pats it, dragging carries it, and a right-click shows its menu.
private final class PetHandleView: NSView {
    /// Where the pet is.
    weak var stage: PetStage?
    /// Where the button went down.
    private var start: CGPoint?
    /// Whether the pointer moved far enough to carry it.
    private var isCarrying = false

    /// The first click counts, since the window is never the key one.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Always.
        true
    }

    /// The button went down.
    override func mouseDown(with event: NSEvent) {
        // Here.
        (start, isCarrying) = (NSEvent.mouseLocation, false)
    }

    /// The pointer moves with the button down.
    override func mouseDragged(with event: NSEvent) {
        // Since it went down here.
        guard let start else { return }
        // Where it is now.
        let point = NSEvent.mouseLocation
        // A shaky hand isn't a drag.
        if hypot(point.x - start.x, point.y - start.y) > 4 { isCarrying = true }
        // Carried.
        if isCarrying { stage?.carry(to: point) }
    }

    /// The button went up.
    override func mouseUp(with event: NSEvent) {
        // Since it went down here.
        guard start != nil else { return }
        // Let go, or patted.
        if isCarrying { stage?.drop(at: NSEvent.mouseLocation) } else { stage?.delegate?.petWasPatted() }
        // Over.
        (start, isCarrying) = (nil, false)
    }

    /// The menu of a right-click.
    override func menu(for event: NSEvent) -> NSMenu? {
        // The feature's.
        stage?.delegate?.petMenu()
    }

    /// For VoiceOver.
    override func isAccessibilityElement() -> Bool { true }
    /// It can be pressed.
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    /// What it is.
    override func accessibilityLabel() -> String? { DesktopPetFeature.displayName }
    /// Why it does what it does.
    override func accessibilityHelp() -> String? { toolTip }

    /// Pressing it with VoiceOver.
    override func accessibilityPerformPress() -> Bool {
        // The same as a click.
        stage?.delegate?.petWasPatted()
        // Done.
        return true
    }
}

extension ResourceLedger {
    /// Closes the stage when the feature stops.
    /// - Parameter stage: The stage.
    @discardableResult
    func own(_ stage: any PetStaging) -> Token {
        // Its windows.
        track(.window) {
            // The real one is closed, others only have to be empty.
            if let stage = stage as? PetStage { stage.close() } else { stage.leave() }
        }
    }
}
