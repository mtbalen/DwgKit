import Foundation

/// Builds a sheet path from geometry in a plane: lines, arcs, elliptical arcs, bulged polyline segments and splines,
/// each point mapped through `map` (the plane at `elevation`). Arcs are cubic curves, a quarter turn at most each,
/// which an affine map keeps exact.
struct DwgPathBuilder {
    var map: DwgAffine
    var elevation: Double = 0
    var path = DwgPath()

    init(_ map: DwgAffine, elevation: Double = 0) {
        self.map = map
        self.elevation = elevation
    }

    func sheet(_ p: DwgPoint2) -> DwgPoint2 { map.apply(p, z: elevation) }

    mutating func move(_ p: DwgPoint2) { path.move(sheet(p)) }
    mutating func line(_ p: DwgPoint2) { path.line(sheet(p)) }
    mutating func close() { path.close() }

    /// A 3D point, mapped as it is (3D polylines, lines, splines).
    mutating func move3(_ p: DwgPoint3) { path.move(map.apply(p).xy) }
    mutating func line3(_ p: DwgPoint3) { path.line(map.apply(p).xy) }

    /// An elliptical arc: center, its axes (where parameter 0 and π/2 are), from `start` to `end` parameter
    /// anticlockwise (`end` > `start`). Moves to its start where `move`, else draws a line to it.
    mutating func ellipticalArc(center: DwgPoint2, major: DwgPoint2, minor: DwgPoint2, start: Double, end: Double,
                                move: Bool) {
        var sweep = end - start
        guard sweep.isFinite, start.isFinite else { return }
        if sweep > 2 * .pi + 1e-9 { sweep = 2 * .pi }
        func point(_ t: Double) -> DwgPoint2 {
            DwgPoint2(x: center.x + major.x * cos(t) + minor.x * sin(t), y: center.y + major.y * cos(t) + minor.y * sin(t))
        }
        func tangent(_ t: Double) -> DwgPoint2 {
            DwgPoint2(x: -major.x * sin(t) + minor.x * cos(t), y: -major.y * sin(t) + minor.y * cos(t))
        }
        let first = point(start)
        if move || path.current == nil { self.move(first) } else { line(first) }
        let pieces = max(1, Int((abs(sweep) / (.pi / 2)).rounded(.up)))
        let step = sweep / Double(pieces)
        let k = 4.0 / 3.0 * tan(step / 4)
        for i in 0..<pieces {
            let a = start + Double(i) * step, b = a + step
            let pa = point(a), pb = point(b), ta = tangent(a), tb = tangent(b)
            path.curve(sheet(DwgPoint2(x: pa.x + k * ta.x, y: pa.y + k * ta.y)),
                       sheet(DwgPoint2(x: pb.x - k * tb.x, y: pb.y - k * tb.y)), sheet(pb))
        }
    }

    /// A circular arc from `start` to `end` angle, anticlockwise.
    mutating func arc(center: DwgPoint2, radius: Double, start: Double, end: Double, move: Bool) {
        var end = end
        while end <= start { end += 2 * .pi }
        ellipticalArc(center: center, major: DwgPoint2(x: radius, y: 0), minor: DwgPoint2(x: 0, y: radius),
                      start: start, end: end, move: move)
    }

    /// A polyline segment from the current point to `to`, bulged: the tangent of a quarter of its arc's angle,
    /// positive anticlockwise.
    mutating func bulge(from: DwgPoint2, to: DwgPoint2, bulge: Double) {
        guard abs(bulge) > 1e-9 else { line(to); return }
        let dx = to.x - from.x, dy = to.y - from.y
        let chord = (dx * dx + dy * dy).squareRoot()
        guard chord > 0 else { return }
        let angle = 4 * atan(bulge)
        let radius = chord / (2 * sin(angle / 2))
        // The center: from the chord's middle, along its normal.
        let mid = DwgPoint2(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let h = radius * cos(angle / 2)
        let center = DwgPoint2(x: mid.x - dy / chord * h, y: mid.y + dx / chord * h)
        let a0 = atan2(from.y - center.y, from.x - center.x)
        let r = abs(radius)
        // Anticlockwise from a0 by `angle` (clockwise where it's negative).
        let minor = angle > 0 ? DwgPoint2(x: 0, y: r) : DwgPoint2(x: 0, y: -r)
        let start = angle > 0 ? a0 : -a0
        ellipticalArc(center: center, major: DwgPoint2(x: r, y: 0), minor: minor, start: start,
                      end: start + abs(angle), move: false)
    }

    /// A polyline's vertices, with bulges, closed or not.
    mutating func polyline(_ vertices: [DwgEntity.Polyline.Vertex], closed: Bool) {
        guard let first = vertices.first else { return }
        move(first.point.xy)
        for i in 0..<vertices.count {
            guard i + 1 < vertices.count || closed else { break }
            let next = vertices[(i + 1) % vertices.count]
            bulge(from: vertices[i].point.xy, to: next.point.xy, bulge: vertices[i].bulge)
        }
        if closed { close() }
    }
}

/// Points along a NURBS: its control points and knots (and weights, where it's rational), sampled evenly in its
/// parameter; or through its fit points, where it has no control points.
enum DwgSpline {
    static func points(degree: Int, knots: [Double], controlPoints: [DwgPoint3], weights: [Double],
                       fitPoints: [DwgPoint3], closed: Bool = false) -> [DwgPoint3] {
        let n = controlPoints.count
        guard n >= 2, degree >= 1, knots.count >= n + degree + 1 else {
            return fitPoints.count >= 2 ? throughFitPoints(fitPoints, closed: closed) : controlPoints
        }
        let p = min(degree, n - 1)
        let low = knots[p], high = knots[n]
        guard high > low else { return controlPoints }
        let samples = min(max(n * 8, 16), 4000)
        var result: [DwgPoint3] = []
        result.reserveCapacity(samples + 1)
        let w = weights.count == n ? weights : [Double](repeating: 1, count: n)
        for s in 0...samples {
            let u = low + (high - low) * Double(s) / Double(samples)
            result.append(deBoor(u, p: p, knots: knots, points: controlPoints, weights: w))
        }
        return result
    }

    static func deBoor(_ u: Double, p: Int, knots: [Double], points: [DwgPoint3], weights: [Double]) -> DwgPoint3 {
        let n = points.count
        // The span: knots[k] <= u < knots[k+1], p <= k < n.
        var k = p
        while k < n - 1 && u >= knots[k + 1] { k += 1 }
        var d: [(Double, Double, Double, Double)] = (0...p).map { j in
            let q = points[j + k - p], wt = weights[j + k - p]
            return (q.x * wt, q.y * wt, q.z * wt, wt)
        }
        if p > 0 {
            for r in 1...p {
                for j in stride(from: p, through: r, by: -1) {
                    let i = j + k - p
                    let denominator = knots[i + p - r + 1] - knots[i]
                    let alpha = denominator == 0 ? 0 : (u - knots[i]) / denominator
                    let a = d[j - 1], b = d[j]
                    d[j] = ((1 - alpha) * a.0 + alpha * b.0, (1 - alpha) * a.1 + alpha * b.1,
                            (1 - alpha) * a.2 + alpha * b.2, (1 - alpha) * a.3 + alpha * b.3)
                }
            }
        }
        let r = d[p]
        let wt = r.3 == 0 ? 1 : r.3
        return DwgPoint3(x: r.0 / wt, y: r.1 / wt, z: r.2 / wt)
    }

    /// A smooth curve through fit points (Catmull–Rom), for splines kept only as them.
    static func throughFitPoints(_ points: [DwgPoint3], closed: Bool) -> [DwgPoint3] {
        guard points.count >= 3 else { return points }
        var result: [DwgPoint3] = []
        let count = points.count
        func at(_ i: Int) -> DwgPoint3 {
            if closed { return points[(i % count + count) % count] }
            return points[min(max(i, 0), count - 1)]
        }
        let segments = closed ? count : count - 1
        for i in 0..<segments {
            let p0 = at(i - 1), p1 = at(i), p2 = at(i + 1), p3 = at(i + 2)
            for s in 0..<8 {
                let t = Double(s) / 8, t2 = t * t, t3 = t2 * t
                func c(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                    0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
                }
                result.append(DwgPoint3(x: c(p0.x, p1.x, p2.x, p3.x), y: c(p0.y, p1.y, p2.y, p3.y),
                                        z: c(p0.z, p1.z, p2.z, p3.z)))
            }
        }
        result.append(closed ? points[0] : points[count - 1])
        return result
    }
}
