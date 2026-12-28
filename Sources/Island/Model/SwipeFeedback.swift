import Observation
import SwiftUI

/// What the island shows while it is being swiped or pressed, so it follows the fingers instead of
/// waiting for a threshold: it stretches when pulled down, squeezes when pushed up, leans and
/// fades sideways, resists when that direction does nothing, and springs back when let go.
///
/// It is its own small observable object so that a swipe's stream of events redraws only the
/// modifiers that read it, never the island's whole view tree.
///
/// Travel is measured in "commits": 1 is the distance at which the swipe takes effect. It is eased
/// (1.5p / (0.5 + p), as jackson-storm's notch does), so it keeps moving up to the commit point and
/// then only creeps, which is the rubber band when a direction has no action.
@MainActor
@Observable
final class SwipeFeedback {
    /// Eased travel to the right (+) or left (-), and down (+) or up (-).
    private(set) var x: CGFloat = 0
    private(set) var y: CGFloat = 0
    /// Full strength when the swipe will do something, a fraction when it won't.
    private(set) var amplitude: CGFloat = 1
    /// The pointer button is down on the island.
    private(set) var pressed = false

    // MARK: What the views read

    /// Points added to (or taken from) the island's height. It never goes below the notch cover,
    /// because `IslandFrame` floors it.
    var stretch: CGFloat {
        guard !Motion.reduceMotion else { return 0 }
        return (y >= 0 ? y * 6 : y * 10) * amplitude
    }

    /// How far the content leans with the fingers.
    var contentX: CGFloat { Motion.reduceMotion ? 0 : x * 14 * amplitude }
    /// Pushing up lifts the content; pulling down leaves it where it is while the outline grows.
    var contentY: CGFloat { Motion.reduceMotion ? 0 : min(0, y) * 5 * amplitude }
    /// The island's body follows a little too.
    var bodyX: CGFloat { Motion.reduceMotion ? 0 : x * 5 * amplitude }
    /// Content fades as the commit point nears (the only effect Reduce Motion keeps).
    var fade: CGFloat { min(0.6, (abs(x) * 0.4 + max(0, -y) * 0.35 + max(0, y) * 0.12) * amplitude) }
    var blur: CGFloat { Motion.reduceMotion ? 0 : (abs(x) * 3 + abs(y) * 2.5) * amplitude }

    // MARK: Updates

    /// The fingers have moved. `dx` and `dy` are points travelled along each axis (only the locked
    /// axis is non-zero), `commit` the distance at which the swipe takes effect.
    func track(dx: CGFloat, dy: CGFloat, commit: CGFloat, hasAction: Bool) {
        let nextX = Self.eased(dx / commit)
        let nextY = Self.eased(dy / commit)
        // A short interactive spring smooths the event stream and keeps velocity for the release.
        withAnimation(Motion.swipeTrack) {
            x = nextX
            y = nextY
            amplitude = hasAction ? 1 : 0.4
        }
    }

    /// The fingers lifted, or the swipe took effect: spring back to rest.
    func release() {
        guard x != 0 || y != 0 else { return }
        withAnimation(Motion.resolved(Motion.swipeRelease)) {
            x = 0
            y = 0
        }
    }

    func setPressed(_ down: Bool) {
        guard pressed != down else { return }
        pressed = down
    }

    /// Signed ease: quick at first, then slowing towards the limit.
    static func eased(_ progress: CGFloat) -> CGFloat {
        let p = min(abs(progress), 3)
        guard p > 0.02 else { return 0 }
        let value = 1.5 * p / (0.5 + p)
        return progress < 0 ? -value : value
    }
}
