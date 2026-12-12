import SystemBridge

/// A trackpad edge.
enum TrackpadEdge: String, CaseIterable, Sendable {
    /// The left edge; slide up and down.
    case left
    /// The right edge; slide up and down.
    case right
    /// The far edge; slide left and right.
    case top
    /// The near edge; slide left and right.
    case bottom

    /// Whether sliding along it is up and down (rather than left and right).
    var isVertical: Bool {
        // Left and right edges.
        self == .left || self == .right
    }
}

/// Steps along an edge: positive up (or right), negative down (or left).
struct EdgeSteps: Sendable, Equatable {
    /// Which edge.
    let edge: TrackpadEdge
    /// How many steps.
    let count: Int
}

/// Recognizes one finger sliding along a trackpad edge, frame by frame.
///
/// A slide must start inside an edge, move along it before moving across it, and stay near it;
/// a second finger, or a move inward, ends it. Each `stepDistance` of travel is one step.
struct EdgeRecognizer: Sendable {
    /// How close to an edge a slide must start (a share of the pad).
    static let startZone: Float = 0.07
    /// How far from the edge a slide may wander.
    static let stayZone: Float = 0.15
    /// Travel before a slide counts (filters taps and resting fingers).
    static let commitDistance: Float = 0.03
    /// Travel per step.
    static let stepDistance: Float = 0.04

    /// Where the recognizer is.
    private enum Phase: Sendable {
        /// No finger, or waiting for the next one.
        case idle
        /// A finger started in an edge; not yet sliding.
        case candidate(edge: TrackpadEdge, id: Int32, startX: Float, startY: Float)
        /// Sliding; `anchor` is the position of the last step.
        case sliding(edge: TrackpadEdge, id: Int32, anchor: Float)
        /// This finger isn't a slide; wait for it to lift.
        case ignored(id: Int32)
    }

    /// The edges in use.
    var edges: Set<TrackpadEdge>
    /// Where the recognizer is.
    private var phase = Phase.idle

    /// Creates a recognizer.
    /// - Parameter edges: The edges in use.
    init(edges: Set<TrackpadEdge>) {
        // Kept.
        self.edges = edges
    }

    /// Takes one frame of fingers.
    /// - Parameter touches: The fingers down.
    /// - Returns: Steps made in this frame, if any.
    mutating func feed(_ touches: [TouchPoint]) -> EdgeSteps? {
        // No fingers: ready for the next.
        guard let touch = touches.first else {
            // Reset.
            phase = .idle
            // Nothing.
            return nil
        }
        // Two or more fingers are other gestures: ignore until they lift.
        guard touches.count == 1 else {
            // Ignored.
            phase = .ignored(id: -1)
            // Nothing.
            return nil
        }
        // By phase.
        switch phase {
        // A new finger.
        case .idle:
            // Begins.
            begin(touch)
            // Nothing yet.
            return nil
        // A finger being ignored.
        case .ignored(let id):
            // A different finger starts afresh.
            if touch.id != id { begin(touch) }
            // Nothing.
            return nil
        // A finger in an edge.
        case .candidate(let edge, let id, let startX, let startY):
            // A different finger starts afresh.
            guard touch.id == id else {
                // Begins.
                begin(touch)
                // Nothing.
                return nil
            }
            // Travel along and across the edge.
            let along = edge.isVertical ? touch.y - startY : touch.x - startX
            // Across.
            let across = edge.isVertical ? touch.x - startX : touch.y - startY
            // Moved across first: it's the pointer, not a slide.
            if abs(across) >= Self.commitDistance && abs(across) >= abs(along) {
                // Ignored.
                phase = .ignored(id: id)
                // Nothing.
                return nil
            }
            // Not yet clearly along.
            guard abs(along) >= Self.commitDistance, abs(along) > 2 * abs(across) else { return nil }
            // Sliding from where it started.
            phase = .sliding(edge: edge, id: id, anchor: edge.isVertical ? startY : startX)
            // Steps so far.
            return slide(touch)
        // Sliding.
        case .sliding(_, let id, _):
            // A different finger starts afresh.
            guard touch.id == id else {
                // Begins.
                begin(touch)
                // Nothing.
                return nil
            }
            // Steps.
            return slide(touch)
        }
    }

    /// Starts tracking a new finger.
    /// - Parameter touch: The finger.
    private mutating func begin(_ touch: TouchPoint) {
        // In an edge in use, or ignored.
        if let edge = Self.edge(at: touch, within: Self.startZone), edges.contains(edge) {
            // A candidate.
            phase = .candidate(edge: edge, id: touch.id, startX: touch.x, startY: touch.y)
        } else {
            // Not a slide.
            phase = .ignored(id: touch.id)
        }
    }

    /// Moves a slide on and returns whole steps.
    /// - Parameter touch: The finger.
    private mutating func slide(_ touch: TouchPoint) -> EdgeSteps? {
        // Only while sliding.
        guard case .sliding(let edge, let id, let anchor) = phase else { return nil }
        // Wandered too far from the edge: the slide ends.
        guard Self.isNear(edge, touch) else {
            // Ignored until it lifts.
            phase = .ignored(id: id)
            // Nothing.
            return nil
        }
        // Where along the edge.
        let position = edge.isVertical ? touch.y : touch.x
        // Travel since the last step, in steps.
        let travel = (position - anchor) / Self.stepDistance
        // Whole steps, with a little tolerance so rounding never loses one at a boundary.
        let count = Int(travel + (travel > 0 ? 0.001 : -0.001))
        // None yet.
        guard count != 0 else { return nil }
        // The anchor moves by the steps taken.
        phase = .sliding(edge: edge, id: id, anchor: anchor + Float(count) * Self.stepDistance)
        // The steps.
        return EdgeSteps(edge: edge, count: count)
    }

    /// The edge a finger is in, preferring the side edges in corners.
    /// - Parameters:
    ///   - touch: The finger.
    ///   - zone: How close counts.
    static func edge(at touch: TouchPoint, within zone: Float) -> TrackpadEdge? {
        // Left.
        if touch.x < zone { return .left }
        // Right.
        if touch.x > 1 - zone { return .right }
        // Near (bottom).
        if touch.y < zone { return .bottom }
        // Far (top).
        if touch.y > 1 - zone { return .top }
        // None.
        return nil
    }

    /// Whether a finger is still near an edge.
    /// - Parameters:
    ///   - edge: The edge.
    ///   - touch: The finger.
    static func isNear(_ edge: TrackpadEdge, _ touch: TouchPoint) -> Bool {
        // By edge.
        switch edge {
        // Left.
        case .left: touch.x < stayZone
        // Right.
        case .right: touch.x > 1 - stayZone
        // Near.
        case .bottom: touch.y < stayZone
        // Far.
        case .top: touch.y > 1 - stayZone
        }
    }
}
