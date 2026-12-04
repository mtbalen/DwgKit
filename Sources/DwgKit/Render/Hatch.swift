import Foundation

extension DwgRenderer {
    /// A hatch's boundary: its paths as one, in its own plane, mapped by `map`.
    static func hatchBoundary(_ hatch: DwgEntity.Hatch, map: DwgAffine) -> DwgPath {
        var b = DwgPathBuilder(map, elevation: hatch.elevation)
        for path in hatch.paths {
            if path.isPolyline {
                guard path.vertices.count >= 2 else { continue }
                b.polyline(path.vertices, closed: true)
                continue
            }
            var started = false
            for edge in path.edges {
                switch edge {
                case .line(let start, let end):
                    if started { b.line(start) } else { b.move(start); started = true }
                    b.line(end)
                case .arc(let center, let radius, let start, let end, let ccw):
                    var stop = end
                    while stop <= start { stop += 2 * .pi }
                    // A clockwise arc keeps its angles mirrored: drawn with its Y axis turned over.
                    b.ellipticalArc(center: center, major: DwgPoint2(x: radius, y: 0),
                                    minor: DwgPoint2(x: 0, y: ccw ? radius : -radius), start: start, end: stop,
                                    move: !started)
                    started = true
                case .ellipse(let center, let major, let ratio, let start, let end, let ccw):
                    var stop = end
                    while stop <= start { stop += 2 * .pi }
                    let minor = DwgPoint2(x: -major.y * ratio, y: major.x * ratio)
                    b.ellipticalArc(center: center, major: major,
                                    minor: ccw ? minor : DwgPoint2(x: -minor.x, y: -minor.y), start: start,
                                    end: stop, move: !started)
                    started = true
                case .spline(let degree, let knots, let controlPoints, let weights, let fitPoints):
                    let points = DwgSpline.points(degree: degree, knots: knots,
                                                  controlPoints: controlPoints.map { DwgPoint3(x: $0.x, y: $0.y, z: 0) },
                                                  weights: weights,
                                                  fitPoints: fitPoints.map { DwgPoint3(x: $0.x, y: $0.y, z: 0) })
                    for (i, p) in points.enumerated() {
                        if i == 0 && !started { b.move(p.xy); started = true } else { b.line(p.xy) }
                    }
                }
            }
            if started { b.close() }
        }
        return b.path
    }

    mutating func drawHatch(_ hatch: DwgEntity.Hatch, _ entity: DwgEntity, _ context: Context) {
        let map = context.map.concatenating(.ocs(hatch.extrusion))
        let boundary = Self.hatchBoundary(hatch, map: map)
        guard !boundary.isEmpty, !outside(boundary.bounds, context) else { return }
        let fill = paint(color(entity, context))
        if hatch.isSolid || hatch.isGradient {
            var colour = fill
            if hatch.isGradient, options.colours == .asDrawn, let first = hatch.gradientColors.first {
                colour = first.isByLayer || first.isByBlock ? fill : paint(first)
            }
            emitFill(boundary, colour, entity, context)
            return
        }
        // Pattern lines, clipped to the boundary: in its own plane, over the boundary's box.
        guard let local = Self.hatchBoundary(hatch, map: .identity).bounds else { return }
        let corners = [DwgPoint2(x: local.minX, y: local.minY), DwgPoint2(x: local.maxX, y: local.minY),
                       DwgPoint2(x: local.maxX, y: local.maxY), DwgPoint2(x: local.minX, y: local.maxY)]
        var segments: [(DwgPoint2, DwgPoint2)] = []
        let maxLines = 20_000, maxSegments = 400_000
        var tooDense = false
        lines: for line in hatch.patternLines {
            let d = DwgPoint2(x: cos(line.angle), y: sin(line.angle))
            let n = DwgPoint2(x: -d.y, y: d.x)
            let spacing = line.offset.x * n.x + line.offset.y * n.y
            guard abs(spacing) > 1e-9 * max(local.width, local.height, 1) else { continue }
            if abs(spacing) * map.scale < detail { tooDense = true; break }
            let across = corners.map { ($0.x - line.base.x) * n.x + ($0.y - line.base.y) * n.y }
            var k0 = Int((across.min()! / spacing).rounded(.down)), k1 = Int((across.max()! / spacing).rounded(.up))
            if k0 > k1 { swap(&k0, &k1) }
            guard k1 - k0 <= maxLines else { tooDense = true; break }
            var period = line.dashes.reduce(0) { $0 + abs($1) }
            // Dashes too short to see: a line.
            let solid = period * map.scale < 2 * detail
            if solid { period = 0 }
            for k in k0...k1 {
                let origin = DwgPoint2(x: line.base.x + Double(k) * line.offset.x,
                                       y: line.base.y + Double(k) * line.offset.y)
                let along = corners.map { ($0.x - origin.x) * d.x + ($0.y - origin.y) * d.y }
                let t0 = along.min()!, t1 = along.max()!
                func point(_ t: Double) -> DwgPoint2 { DwgPoint2(x: origin.x + d.x * t, y: origin.y + d.y * t) }
                guard !line.dashes.isEmpty, period > 0, !solid else {
                    segments.append((point(t0), point(t1)))
                    continue
                }
                guard (t1 - t0) / period * Double(line.dashes.count) < Double(maxSegments) else {
                    tooDense = true; break lines
                }
                var t = (t0 / period).rounded(.down) * period
                while t < t1 {
                    for dash in line.dashes {
                        let length = abs(dash)
                        if dash >= 0, t + length >= t0, t <= t1 {
                            segments.append((point(max(t, t0)), point(min(t + length, t1))))
                        }
                        t += length
                    }
                }
                if segments.count > maxSegments { tooDense = true; break lines }
            }
        }
        // Marks too small to see, or so many they'd cover it: a tint.
        if !tooDense, !segments.isEmpty, detail > 0 {
            let total = segments.reduce(0.0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } * map.scale
            let area = max(local.width * local.height, 1e-12) * map.scale * map.scale
            // Marks shorter than the detail, lines closer than three of it on average, or more than can be drawn
            // quickly.
            if total / Double(segments.count) < detail || total * 3 * detail > area || segments.count > 20_000 {
                tooDense = true
            }
        }
        if tooDense {
            // Lines closer than can be seen: a tint.
            var tint = fill
            tint.alpha = 0.35
            emitFill(boundary, tint, entity, context)
            return
        }
        guard !segments.isEmpty else { return }
        var b = DwgPathBuilder(map, elevation: hatch.elevation)
        for (p, q) in segments { b.move(p); b.line(q) }
        var s = stroke(entity, context)
        s.dashes = nil
        if context.bounded { list.extend(boundary.bounds) }
        list.items.append(.clip(boundary))
        list.items.append(.stroke(b.path, s, entity: context.outer ?? entity.handle))
        list.items.append(.endClip)
    }
}
