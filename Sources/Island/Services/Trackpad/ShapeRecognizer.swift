import CoreGraphics
import Foundation

/// The shapes you can draw in the middle of the trackpad.
enum EdgeShape: String, CaseIterable, Codable, Identifiable, Sendable {
    case circle, check, triangle, square, zigzag

    var id: String { rawValue }

    var title: String {
        switch self {
        case .circle: "Circle"
        case .check: "Tick"
        case .triangle: "Triangle"
        case .square: "Square"
        case .zigzag: "Z"
        }
    }

    var symbol: String {
        switch self {
        case .circle: "circle"
        case .check: "checkmark"
        case .triangle: "triangle"
        case .square: "square"
        case .zigzag: "bolt"
        }
    }

    /// How to draw it, for Settings.
    var hint: String {
        switch self {
        case .circle: "Round in either direction"
        case .check: "Down, then up to the right"
        case .triangle: "Three sides, back to the start"
        case .square: "Four sides, back to the start"
        case .zigzag: "Across, back down to the left, across"
        }
    }
}

/// Recognises a drawn path with the $1 unistroke recogniser (Wobbrock, Wilson and Li, 2007):
/// the path is resampled, turned to a standard angle, scaled into a square and compared point by
/// point with each shape's templates. Templates are drawn in both directions and from each corner,
/// so a square started anywhere still matches.
enum ShapeRecognizer {
    struct Match: Equatable {
        let shape: EdgeShape
        /// 0…1, where 1 is a perfect copy of a template.
        let score: Double
    }

    /// Below this a drawing isn't trusted to be any shape.
    static let threshold = 0.78

    static func recognize(_ path: [CGPoint]) -> Match? {
        guard path.count >= 5 else { return nil }
        let turned = normalize(path, turned: true)
        let upright = normalize(path, turned: false)
        guard turned.count == samples, upright.count == samples else { return nil }
        var best: Match?
        for template in templates {
            let distance = template.turned
                ? distanceAtBestAngle(turned, template.points, range: angleRange)
                : distanceAtBestAngle(upright, template.points, range: uprightRange)
            let score = 1 - distance / halfDiagonal
            if score > (best?.score ?? -1) { best = Match(shape: template.shape, score: score) }
        }
        guard let best, best.score >= threshold else { return nil }
        return best
    }

    // MARK: $1

    private static let samples = 64
    private static let squareSize = 250.0
    private static let halfDiagonal = 0.5 * (2 * squareSize * squareSize).squareRoot()
    private static let angleRange = Double.pi / 4
    /// Open strokes (a tick, a Z) keep their orientation, so an L isn't a tick turned sideways.
    private static let uprightRange = Double.pi / 10
    private static let anglePrecision = Double.pi / 90
    private static let phi = 0.5 * (-1 + 5.0.squareRoot())

    private struct Template {
        let shape: EdgeShape
        let points: [CGPoint]
        /// Closed shapes match at any angle; open ones only near upright.
        let turned: Bool
    }

    private static let templates: [Template] = {
        var list: [Template] = []
        func add(_ shape: EdgeShape, _ corners: [CGPoint], closed: Bool, bothWays: Bool, everyStart: Bool) {
            var outlines: [[CGPoint]] = []
            if everyStart {
                // A closed shape can start at any corner: rotate the corner list.
                for offset in 0..<corners.count {
                    outlines.append(Array(corners[offset...] + corners[..<offset]))
                }
            } else {
                outlines.append(corners)
            }
            for outline in outlines {
                let path = closed ? outline + [outline[0]] : outline
                let ways = bothWays ? [path, path.reversed()] : [path]
                for way in ways {
                    let points = normalize(densify(way), turned: closed)
                    if points.count == samples { list.append(Template(shape: shape, points: points, turned: closed)) }
                }
            }
        }
        let circle = (0..<48).map { index -> CGPoint in
            let angle = Double.pi / 2 + Double(index) / 48 * 2 * .pi
            return CGPoint(x: cos(angle), y: sin(angle))
        }
        add(.circle, circle, closed: true, bothWays: true, everyStart: false)
        add(.check, [CGPoint(x: 0, y: 0.45), CGPoint(x: 0.35, y: 0), CGPoint(x: 1, y: 1)], closed: false, bothWays: false, everyStart: false)
        add(.triangle, [CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)], closed: true, bothWays: true, everyStart: true)
        add(.square, [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 0)], closed: true, bothWays: true, everyStart: true)
        add(.zigzag, [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)], closed: false, bothWays: false, everyStart: false)
        return list
    }()

    /// Straight template segments become many points, so resampling follows them evenly.
    private static func densify(_ corners: [CGPoint]) -> [CGPoint] {
        var points: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for step in 0..<16 {
                let t = Double(step) / 16
                points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        if let last = corners.last { points.append(last) }
        return points
    }

    private static func normalize(_ path: [CGPoint], turned: Bool) -> [CGPoint] {
        var points = resample(path, count: samples)
        guard points.count == samples else { return [] }
        if turned { points = rotate(points, by: -indicativeAngle(points)) }
        points = scaleToSquare(points)
        return translateToOrigin(points)
    }

    private static func resample(_ path: [CGPoint], count: Int) -> [CGPoint] {
        let interval = EdgeGestureEngine.length(path) / Double(count - 1)
        guard interval > 0 else { return [] }
        var points = path
        var result = [points[0]]
        var travelled = 0.0
        var index = 1
        while index < points.count {
            let a = points[index - 1], b = points[index]
            let segment = hypot(b.x - a.x, b.y - a.y)
            if travelled + segment >= interval, segment > 0 {
                let t = (interval - travelled) / segment
                let q = CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))
                result.append(q)
                points.insert(q, at: index)
                travelled = 0
            } else {
                travelled += segment
            }
            index += 1
        }
        // Rounding can leave the last point off.
        while result.count < count { result.append(path[path.count - 1]) }
        return Array(result.prefix(count))
    }

    private static func centroid(_ points: [CGPoint]) -> CGPoint {
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / Double(points.count), y: sum.y / Double(points.count))
    }

    private static func indicativeAngle(_ points: [CGPoint]) -> Double {
        let c = centroid(points)
        return atan2(c.y - points[0].y, c.x - points[0].x)
    }

    private static func rotate(_ points: [CGPoint], by angle: Double) -> [CGPoint] {
        let c = centroid(points)
        let cosA = cos(angle), sinA = sin(angle)
        return points.map { p in
            CGPoint(x: (p.x - c.x) * cosA - (p.y - c.y) * sinA + c.x,
                    y: (p.x - c.x) * sinA + (p.y - c.y) * cosA + c.y)
        }
    }

    private static func scaleToSquare(_ points: [CGPoint]) -> [CGPoint] {
        let xs = points.map(\.x), ys = points.map(\.y)
        // A nearly straight stroke has no height (or width) to scale up: keep that side as it is.
        let width = max(xs.max()! - xs.min()!, 1e-6), height = max(ys.max()! - ys.min()!, 1e-6)
        let longest = max(width, height)
        let sx = squareSize / max(width, longest * 0.05)
        let sy = squareSize / max(height, longest * 0.05)
        return points.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
    }

    private static func translateToOrigin(_ points: [CGPoint]) -> [CGPoint] {
        let c = centroid(points)
        return points.map { CGPoint(x: $0.x - c.x, y: $0.y - c.y) }
    }

    private static func pathDistance(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        zip(a, b).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) } / Double(a.count)
    }

    /// Golden-section search for the rotation (within ±`range`) that brings the drawing closest to the template.
    private static func distanceAtBestAngle(_ points: [CGPoint], _ template: [CGPoint], range: Double) -> Double {
        var a = -range, b = range
        var x1 = phi * a + (1 - phi) * b
        var f1 = pathDistance(rotate(points, by: x1), template)
        var x2 = (1 - phi) * a + phi * b
        var f2 = pathDistance(rotate(points, by: x2), template)
        while abs(b - a) > anglePrecision {
            if f1 < f2 {
                b = x2; x2 = x1; f2 = f1
                x1 = phi * a + (1 - phi) * b
                f1 = pathDistance(rotate(points, by: x1), template)
            } else {
                a = x1; x1 = x2; f1 = f2
                x2 = (1 - phi) * a + phi * b
                f2 = pathDistance(rotate(points, by: x2), template)
            }
        }
        return min(f1, f2)
    }
}
