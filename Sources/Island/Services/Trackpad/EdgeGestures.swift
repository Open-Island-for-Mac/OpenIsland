import CoreGraphics
import Foundation

/// One finger touching the trackpad. `x` runs 0…1 from the left edge, `y` 0…1 up from the
/// bottom edge.
struct TouchPoint: Sendable, Equatable {
    let id: Int32
    let x: Double
    let y: Double
}

/// What the trackpad reported at one moment: the fingers on it, and whether the edge key was held.
struct TouchFrame: Sendable {
    let time: Double
    let touches: [TouchPoint]
    let keyHeld: Bool
}

/// Turns trackpad frames into edge gestures. It is pure (no timers, no system calls), so it can be
/// tested by feeding it frames.
///
/// A gesture starts when one finger touches while the key is held (or the key goes down while one
/// finger rests). Where it touched and which way it first moves decides what it is:
/// - the left or right edge, moving up or down: a slider (brightness, volume)
/// - the bottom edge, moving sideways: scrubbing
/// - the top edge: a row of buttons, chosen by lifting the finger; a quick tap there is play or
///   pause, and a tap in a top corner is mute
/// - anywhere else: a drawn shape, recognised when the finger lifts
/// A second finger cancels whatever was happening, until every finger has lifted. So does letting
/// go of the key with the finger still down: after a moment's grace, the touch is the pointer's again.
struct EdgeGestureEngine {
    enum Zone: String, Equatable, Sendable { case left, right, top, bottom, middle }

    enum Tap: Equatable, Sendable { case top, corner }

    enum Event: Equatable, Sendable {
        /// One finger touched with the key held. Nothing is decided yet, but the pointer should keep still.
        case touched
        /// The touch became this zone's gesture.
        case began(Zone)
        /// Left and right edges: how far the finger moved up, as a fraction of the trackpad's height
        /// (down is negative). Bottom edge: how far it moved right, as a fraction of its width.
        case slid(Zone, Double)
        /// The finger's place along the top edge, 0…1 from the left.
        case pointed(Double)
        /// The finger lifted on the top edge, here.
        case chose(Double)
        case tapped(Tap)
        /// The finger lifted after drawing in the middle. The path is in millimetres, y up.
        case drew([CGPoint])
        /// The gesture is over. Every `touched` is followed by exactly one `ended`.
        case ended(Zone?)
    }

    struct Config: Equatable {
        /// The trackpad's surface (this MacBook Air's is 142.7 × 85.1 mm).
        var widthMM: Double = 142.7
        var heightMM: Double = 85.1
        /// How far in from each edge counts as that edge.
        var sideMM: Double = 12
        var topMM: Double = 12
        var bottomMM: Double = 12
        /// How far in from the left and right edges a top tap counts as a corner.
        var cornerMM: Double = 22
        /// Movement that decides a touch is a slide rather than a tap.
        var decideMM: Double = 2.5
        var tapSeconds: Double = 0.3
        /// Resting this long on the top edge shows its buttons without moving.
        var holdSeconds: Double = 0.35
        /// Moving this far down from the top edge puts the buttons away without choosing one.
        var cancelBelowMM: Double = 34
        /// A drawing shorter than this is a slip, not a shape.
        var minShapeMM: Double = 20
        /// Letting go of the key a moment before the finger still counts as one gesture.
        var releaseGraceSeconds: Double = 0.2
    }

    var config = Config()

    private enum State {
        case idle
        case pending(id: Int32, start: TouchPoint, startTime: Double)
        case active(Zone, id: Int32, last: TouchPoint, path: [CGPoint])
        /// Waiting for every finger to lift.
        case blocked
    }

    private var state: State = .idle
    /// When the key went up during this gesture, if it did.
    private var keyUpAt: Double?

    /// True between gestures, when only a held key can start one.
    var isIdle: Bool {
        if case .idle = state { return true }
        return false
    }

    private var inGesture: Bool {
        switch state {
        case .pending, .active: true
        case .idle, .blocked: false
        }
    }

    mutating func reset() {
        state = .idle
        keyUpAt = nil
    }

    /// Ends the gesture under way without running anything: no choice, no shape. For when frames
    /// stop, the Mac locks or the feature turns off.
    mutating func cancel() -> [Event] {
        defer { reset() }
        switch state {
        case .pending: return [.ended(nil)]
        case .active(let zone, _, _, _): return [.ended(zone)]
        case .idle, .blocked: return []
        }
    }

    mutating func feed(_ frame: TouchFrame) -> [Event] {
        if !inGesture || frame.keyHeld { keyUpAt = nil } else if keyUpAt == nil { keyUpAt = frame.time }
        let letGo = keyUpAt.map { frame.time - $0 >= config.releaseGraceSeconds } ?? false
        switch state {
        case .idle:
            guard frame.keyHeld, !frame.touches.isEmpty else { return [] }
            guard frame.touches.count == 1 else {
                // Two fingers are scrolling or pinching: leave them alone until they lift.
                state = .blocked
                return []
            }
            let touch = frame.touches[0]
            state = .pending(id: touch.id, start: touch, startTime: frame.time)
            return [.touched]

        case .pending(let id, let start, let startTime):
            if frame.touches.count > 1 {
                state = .blocked
                return [.ended(nil)]
            }
            guard let touch = frame.touches.first(where: { $0.id == id }) else {
                state = frame.touches.isEmpty ? .idle : .blocked
                if frame.time - startTime <= config.tapSeconds, inTop(start) {
                    return [.tapped(inCorner(start) ? .corner : .top), .ended(nil)]
                }
                return [.ended(nil)]
            }
            if letGo {
                state = .blocked
                return [.ended(nil)]
            }
            // The key is up: wait out the grace without deciding anything.
            if keyUpAt != nil { return [] }
            let dx = (touch.x - start.x) * config.widthMM
            let dy = (touch.y - start.y) * config.heightMM
            guard hypot(dx, dy) >= config.decideMM else {
                if inTop(start), frame.time - startTime >= config.holdSeconds {
                    state = .active(.top, id: id, last: touch, path: [])
                    return [.began(.top), .pointed(touch.x)]
                }
                return []
            }
            let zone = decide(start: start, dx: dx, dy: dy)
            switch zone {
            case .top:
                state = .active(.top, id: id, last: touch, path: [])
                return [.began(.top), .pointed(touch.x)]
            case .left, .right:
                state = .active(zone, id: id, last: touch, path: [])
                return [.began(zone), .slid(zone, touch.y - start.y)]
            case .bottom:
                state = .active(.bottom, id: id, last: touch, path: [])
                return [.began(.bottom), .slid(.bottom, touch.x - start.x)]
            case .middle:
                state = .active(.middle, id: id, last: touch, path: [millimetres(start), millimetres(touch)])
                return [.began(.middle)]
            }

        case .active(let zone, let id, let last, var path):
            if frame.touches.count > 1 {
                state = .blocked
                return [.ended(zone)]
            }
            guard let touch = frame.touches.first(where: { $0.id == id }) else {
                state = frame.touches.isEmpty ? .idle : .blocked
                switch zone {
                case .top:
                    return [.chose(last.x), .ended(.top)]
                case .middle:
                    return Self.length(path) >= config.minShapeMM ? [.drew(path), .ended(.middle)] : [.ended(.middle)]
                case .left, .right, .bottom:
                    return [.ended(zone)]
                }
            }
            if letGo {
                state = .blocked
                return [.ended(zone)]
            }
            switch zone {
            case .left, .right:
                state = .active(zone, id: id, last: touch, path: [])
                let delta = touch.y - last.y
                return delta == 0 ? [] : [.slid(zone, delta)]
            case .bottom:
                state = .active(zone, id: id, last: touch, path: [])
                let delta = touch.x - last.x
                return delta == 0 ? [] : [.slid(zone, delta)]
            case .top:
                if (1 - touch.y) * config.heightMM > config.cancelBelowMM {
                    state = .blocked
                    return [.ended(.top)]
                }
                state = .active(.top, id: id, last: touch, path: [])
                return touch.x == last.x ? [] : [.pointed(touch.x)]
            case .middle:
                let point = millimetres(touch)
                if let previous = path.last, hypot(point.x - previous.x, point.y - previous.y) >= 0.5 {
                    path.append(point)
                }
                state = .active(.middle, id: id, last: touch, path: path)
                return []
            }

        case .blocked:
            if frame.touches.isEmpty { state = .idle }
            return []
        }
    }

    // MARK: Regions

    private func inTop(_ point: TouchPoint) -> Bool { (1 - point.y) * config.heightMM <= config.topMM }
    private func inBottom(_ point: TouchPoint) -> Bool { point.y * config.heightMM <= config.bottomMM }
    private func inLeft(_ point: TouchPoint) -> Bool { point.x * config.widthMM <= config.sideMM }
    private func inRight(_ point: TouchPoint) -> Bool { (1 - point.x) * config.widthMM <= config.sideMM }
    private func inCorner(_ point: TouchPoint) -> Bool {
        point.x * config.widthMM <= config.cornerMM || (1 - point.x) * config.widthMM <= config.cornerMM
    }

    /// The touch's zone, from where it started and which way it first moved. A side edge wins over
    /// the top or bottom edge when the finger moves along it, so brightness and volume reach their
    /// ends from the corners too.
    private func decide(start: TouchPoint, dx: Double, dy: Double) -> Zone {
        let vertical = abs(dy) >= abs(dx)
        if vertical, inLeft(start) { return .left }
        if vertical, inRight(start) { return .right }
        if inTop(start) { return .top }
        if !vertical, inBottom(start) { return .bottom }
        return .middle
    }

    private func millimetres(_ point: TouchPoint) -> CGPoint {
        CGPoint(x: point.x * config.widthMM, y: point.y * config.heightMM)
    }

    static func length(_ path: [CGPoint]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
}
