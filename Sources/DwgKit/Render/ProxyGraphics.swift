import Foundation

/// An entity's proxy graphics: what the program that made it (Civil 3D, MEP, AutoCAD itself for a multileader)
/// drew it as, kept with it so that a program without its code can show it. A list of chunks, each its size and
/// type and then its data, little-endian, padded to four bytes: lines, polygons, circles and arcs, text, and the
/// colour, layer, lineweight and fill they're drawn with, under transforms pushed and popped. Read from the Open
/// Design Specification's description of them.
struct DwgProxyGraphics {
    enum Primitive {
        /// Points in the entity's world, a polyline or (closed) a polygon.
        case path([DwgPoint3], closed: Bool, style: Style)
        case text(Text, style: Style)
    }

    struct Style {
        /// ACI 0 by block, 256 by layer; or true colour; nil the entity's own, as it starts.
        var colorIndex: Int?
        var rgb: UInt32?
        /// An index into the drawing's layer table, in its order.
        var layer: Int?
        var lineweight: Int16?
        var fill = false
    }

    struct Text {
        var string: String
        var position: DwgPoint3
        var normal: DwgPoint3
        var direction: DwgPoint3
        var height: Double
        var widthFactor: Double
        var oblique: Double
        var font: String
        var backwards = false
        var upsideDown = false
        var underline = false
    }

    var primitives: [Primitive] = []

    /// Reads them; nil where they aren't proxy graphics (a size or count that doesn't fit).
    init?(_ bytes: [UInt8]) {
        var r = Reader(bytes: bytes, offset: 0)
        guard let total = r.int32(), let count = r.int32(), total >= 8, count >= 0, count < 1 << 20 else { return nil }
        var style = Style()
        var transforms: [DwgAffine] = []
        var transform = DwgAffine.identity
        for _ in 0..<count {
            let start = r.offset
            guard let size = r.int32(), let type = r.int32(), size >= 8, start + size <= bytes.count else { break }
            var c = Reader(bytes: Array(bytes[(start + 8)..<(start + size)]), offset: 0)
            r.offset = start + size
            func points(_ n: Int) -> [DwgPoint3]? {
                guard n >= 0, n < 1 << 20 else { return nil }
                var out: [DwgPoint3] = []
                for _ in 0..<n { guard let p = c.point() else { return nil }; out.append(transform.apply(p)) }
                return out
            }
            func arc(center: DwgPoint3, radius: Double, normal: DwgPoint3, start: DwgPoint3, sweep: Double) -> [DwgPoint3] {
                // In the arc's plane: the start vector, and normal × start square to it.
                let n = Self.unit(normal), s = Self.unit(start)
                let t = DwgPoint3(x: n.y * s.z - n.z * s.y, y: n.z * s.x - n.x * s.z, z: n.x * s.y - n.y * s.x)
                let steps = max(4, Int((abs(sweep) / (.pi / 32)).rounded(.up)))
                return (0...steps).map { i in
                    let a = sweep * Double(i) / Double(steps)
                    let p = DwgPoint3(x: center.x + radius * (s.x * cos(a) + t.x * sin(a)),
                                      y: center.y + radius * (s.y * cos(a) + t.y * sin(a)),
                                      z: center.z + radius * (s.z * cos(a) + t.z * sin(a)))
                    return transform.apply(p)
                }
            }
            switch type {
            case 2: // Circle: centre, radius, normal.
                guard let center = c.point(), let radius = c.double(), let normal = c.point() else { continue }
                let start = Self.perpendicular(normal)
                primitives.append(.path(arc(center: center, radius: radius, normal: normal, start: start, sweep: 2 * .pi),
                                        closed: true, style: style))
            case 3: // Circle through three points.
                guard let a = c.point(), let b = c.point(), let d = c.point(),
                      let (center, radius, normal) = Self.circle(a, b, d) else { continue }
                let start = DwgPoint3(x: a.x - center.x, y: a.y - center.y, z: a.z - center.z)
                primitives.append(.path(arc(center: center, radius: radius, normal: normal, start: start, sweep: 2 * .pi),
                                        closed: true, style: style))
            case 4: // Arc: centre, radius, normal, start vector, sweep, type.
                guard let center = c.point(), let radius = c.double(), let normal = c.point(), let start = c.point(),
                      let sweep = c.double() else { continue }
                let kind = c.int32() ?? 0
                var points = arc(center: center, radius: radius, normal: normal, start: start, sweep: sweep)
                // 1 a sector (to the centre), 2 a chord.
                if kind == 1 { points.append(transform.apply(center)) }
                primitives.append(.path(points, closed: kind != 0, style: style))
            case 5: // Arc through three points.
                guard let a = c.point(), let b = c.point(), let d = c.point() else { continue }
                if let (center, radius, normal) = Self.circle(a, b, d) {
                    let va = Self.minus(a, center), vd = Self.minus(d, center), vb = Self.minus(b, center)
                    let s = Self.unit(va), n = Self.unit(normal)
                    let t = DwgPoint3(x: n.y * s.z - n.z * s.y, y: n.z * s.x - n.x * s.z, z: n.x * s.y - n.y * s.x)
                    func angle(_ v: DwgPoint3) -> Double {
                        let a = atan2(Self.dot(v, t), Self.dot(v, s))
                        return a < 0 ? a + 2 * .pi : a
                    }
                    var sweep = angle(vd)
                    // Through b: the other way round if b isn't on this way.
                    if angle(vb) > sweep { sweep -= 2 * .pi }
                    primitives.append(.path(arc(center: center, radius: radius, normal: normal, start: va, sweep: sweep),
                                            closed: false, style: style))
                } else {
                    primitives.append(.path([a, d].map(transform.apply), closed: false, style: style))
                }
            case 6, 7, 32: // Polyline, polygon, polyline with normals.
                guard let n = c.int32(), let ps = points(n) else { continue }
                primitives.append(.path(ps, closed: type == 7, style: style))
            case 12, 13: // Xline, ray: a line between their points.
                guard let ps = points(2) else { continue }
                primitives.append(.path(ps, closed: false, style: style))
            case 10, 36: // Text: position, normal, direction, height, width factor, slant, string.
                guard let p = c.point(), let n = c.point(), let d = c.point(), let h = c.double(), let w = c.double(),
                      let o = c.double(), let s = type == 36 ? c.unicode() : c.string() else { continue }
                primitives.append(.text(Self.placed(Text(string: s, position: p, normal: n, direction: d, height: h,
                                                         widthFactor: w, oblique: o, font: ""), transform), style: style))
            case 11, 38: // Text with its style: position, normal, direction, string, lengths, height, width factor,
                // slant, tracking, five flags, font and big font.
                guard let p = c.point(), let n = c.point(), let d = c.point(),
                      let s = type == 38 ? c.unicode() : c.string(), let _ = c.int32(), let _ = c.int32(),
                      let h = c.double(), let w = c.double(), let o = c.double(), let _ = c.double() else { continue }
                var text = Text(string: s, position: p, normal: n, direction: d, height: h, widthFactor: w, oblique: o,
                                font: "")
                if let backwards = c.int32(), let upsideDown = c.int32(), let _ = c.int32(), let underline = c.int32(),
                   let _ = c.int32() {
                    text.backwards = backwards != 0
                    text.upsideDown = upsideDown != 0
                    text.underline = underline != 0
                    text.font = (type == 38 ? c.unicode() : c.string()) ?? ""
                }
                primitives.append(.text(Self.placed(text, transform), style: style))
            case 14:
                if let v = c.int32() { style.colorIndex = v; style.rgb = nil }
            case 16:
                if let v = c.int32() { style.layer = v }
            case 20:
                if let v = c.int32() { style.fill = v != 0 }
            case 22:
                // True colour: its method in the top byte (C2 RGB, C3 an index, C0 by layer, C1 by block).
                if let v = c.int32() {
                    let u = UInt32(bitPattern: Int32(truncatingIfNeeded: v))
                    switch u >> 24 {
                    case 0xC2: style.rgb = u & 0xFF_FFFF
                    case 0xC3: style.colorIndex = Int(u & 0xFF); style.rgb = nil
                    case 0xC0: style.colorIndex = 256; style.rgb = nil
                    case 0xC1: style.colorIndex = 0; style.rgb = nil
                    default: break
                    }
                }
            case 23:
                if let v = c.int32() { style.lineweight = Int16(truncatingIfNeeded: v) }
            case 29, 30: // A transform pushed: 16 doubles.
                var m: [Double] = []
                for _ in 0..<16 { guard let v = c.double() else { break }; m.append(v) }
                guard m.count == 16 else { continue }
                // Rows, the translation in the last column; or columns, it in the last row.
                let rows = abs(m[12]) + abs(m[13]) + abs(m[14]) < 1e-12
                let a = rows
                    ? DwgAffine(x: DwgPoint3(x: m[0], y: m[4], z: m[8]), y: DwgPoint3(x: m[1], y: m[5], z: m[9]),
                                z: DwgPoint3(x: m[2], y: m[6], z: m[10]), t: DwgPoint3(x: m[3], y: m[7], z: m[11]))
                    : DwgAffine(x: DwgPoint3(x: m[0], y: m[1], z: m[2]), y: DwgPoint3(x: m[4], y: m[5], z: m[6]),
                                z: DwgPoint3(x: m[8], y: m[9], z: m[10]), t: DwgPoint3(x: m[12], y: m[13], z: m[14]))
                transforms.append(transform)
                transform = transform.concatenating(a)
            case 31:
                transform = transforms.popLast() ?? .identity
            case 33: // A lightweight polyline, as DWG codes it.
                guard let _ = c.int32() else { continue }
                if let ps = Self.lwpolyline(Array(c.bytes[c.offset...])) {
                    primitives.append(.path(ps.points.map(transform.apply), closed: ps.closed, style: style))
                }
            default:
                // Extents, meshes, shells, clips, linetypes, markers, plot styles, materials: not drawn.
                continue
            }
        }
    }

    static func placed(_ text: Text, _ m: DwgAffine) -> Text {
        var t = text
        t.position = m.apply(text.position)
        t.direction = m.vector(text.direction)
        t.normal = m.vector(text.normal)
        // A uniform scale's: the cube root of how much it scales volume.
        let det = m.x.x * (m.y.y * m.z.z - m.y.z * m.z.y) - m.y.x * (m.x.y * m.z.z - m.x.z * m.z.y)
            + m.z.x * (m.x.y * m.y.z - m.x.z * m.y.y)
        let k = cbrt(abs(det))
        if k.isFinite, k > 0 { t.height *= k }
        return t
    }

    static func minus(_ a: DwgPoint3, _ b: DwgPoint3) -> DwgPoint3 { DwgPoint3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    static func dot(_ a: DwgPoint3, _ b: DwgPoint3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
    static func unit(_ v: DwgPoint3) -> DwgPoint3 {
        let l = (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
        return l > 0 ? DwgPoint3(x: v.x / l, y: v.y / l, z: v.z / l) : DwgPoint3(x: 1, y: 0, z: 0)
    }
    static func perpendicular(_ normal: DwgPoint3) -> DwgPoint3 {
        DwgAffine.ocs(unit(normal)).vector(DwgPoint3(x: 1, y: 0, z: 0))
    }

    /// The circle through three points: its centre, radius and normal.
    static func circle(_ a: DwgPoint3, _ b: DwgPoint3, _ c: DwgPoint3) -> (DwgPoint3, Double, DwgPoint3)? {
        let ab = minus(b, a), ac = minus(c, a)
        let n = DwgPoint3(x: ab.y * ac.z - ab.z * ac.y, y: ab.z * ac.x - ab.x * ac.z, z: ab.x * ac.y - ab.y * ac.x)
        let nn = dot(n, n)
        guard nn > 1e-24 else { return nil }
        let abab = dot(ab, ab), acac = dot(ac, ac)
        // a + ((|ac|² (n × ab)) + (|ab|² (ac × n))) / (2 |n|²)
        let nab = DwgPoint3(x: n.y * ab.z - n.z * ab.y, y: n.z * ab.x - n.x * ab.z, z: n.x * ab.y - n.y * ab.x)
        let acn = DwgPoint3(x: ac.y * n.z - ac.z * n.y, y: ac.z * n.x - ac.x * n.z, z: ac.x * n.y - ac.y * n.x)
        let center = DwgPoint3(x: a.x + (acac * nab.x + abab * acn.x) / (2 * nn),
                               y: a.y + (acac * nab.y + abab * acn.y) / (2 * nn),
                               z: a.z + (acac * nab.z + abab * acn.z) / (2 * nn))
        let r = minus(a, center)
        return (center, dot(r, r).squareRoot(), n)
    }

    /// An LWPOLYLINE as DWG codes it (from R2000): its flags, widths, elevation, thickness, normal, then its points
    /// (the first raw, the rest by their difference from the one before), bulges and widths.
    static func lwpolyline(_ bytes: [UInt8]) -> (points: [DwgPoint3], closed: Bool)? {
        var r = DwgBitReader(bytes, version: .r2000)
        do {
            let flags = Int(try r.bitShort())
            if flags & 4 != 0 { _ = try r.bitDouble() }
            let elevation = flags & 8 != 0 ? try r.bitDouble() : 0
            if flags & 2 != 0 { _ = try r.bitDouble() }
            var normal = DwgPoint3.zAxis
            if flags & 1 != 0 { normal = DwgPoint3(x: try r.bitDouble(), y: try r.bitDouble(), z: try r.bitDouble()) }
            let count = Int(try r.bitLong())
            let bulges = flags & 16 != 0 ? Int(try r.bitLong()) : 0
            _ = flags & 0x400 != 0 ? Int(try r.bitLong()) : 0
            _ = flags & 32 != 0 ? Int(try r.bitLong()) : 0
            guard count > 0, count < 1 << 20, bulges >= 0, bulges <= count else { return nil }
            var points: [DwgPoint2] = []
            points.append(try r.point2RD())
            for _ in 1..<count { points.append(try r.point2DD(default: points.last!)) }
            var bulge: [Double] = []
            for _ in 0..<bulges { bulge.append(try r.bitDouble()) }
            let ocs = DwgAffine.ocs(normal)
            var out: [DwgPoint3] = []
            let closed = flags & 512 != 0
            for (i, p) in points.enumerated() {
                out.append(ocs.apply(DwgPoint3(x: p.x, y: p.y, z: elevation)))
                let b = i < bulge.count ? bulge[i] : 0
                guard abs(b) > 1e-12, i + 1 < points.count || closed else { continue }
                let q = points[(i + 1) % points.count]
                var builder = DwgPathBuilder(.identity)
                builder.move(p)
                builder.bulge(from: p, to: q, bulge: b)
                for line in builder.path.polylines(steps: 8) {
                    for v in line.dropFirst().dropLast() { out.append(ocs.apply(DwgPoint3(x: v.x, y: v.y, z: elevation))) }
                }
            }
            return (out, closed)
        } catch {
            return nil
        }
    }

    struct Reader {
        let bytes: [UInt8]
        var offset: Int

        mutating func int32() -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            defer { offset += 4 }
            return Int(Int32(bitPattern: UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24))
        }

        mutating func double() -> Double? {
            guard offset + 8 <= bytes.count else { return nil }
            var v: UInt64 = 0
            for k in 0..<8 { v |= UInt64(bytes[offset + k]) << (8 * UInt64(k)) }
            offset += 8
            let d = Double(bitPattern: v)
            return d.isFinite ? d : nil
        }

        mutating func point() -> DwgPoint3? {
            guard let x = double(), let y = double(), let z = double() else { return nil }
            return DwgPoint3(x: x, y: y, z: z)
        }

        /// A string ending in a 0, padded to four bytes.
        mutating func string() -> String? {
            guard let end = bytes[offset...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: bytes[offset..<end], as: UTF8.self)
            offset = (end + 1 + 3) & ~3
            return s
        }

        /// UTF-16, ending in a 0, padded to four bytes.
        mutating func unicode() -> String? {
            var units: [UInt16] = []
            var i = offset
            while i + 1 < bytes.count {
                let u = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
                i += 2
                if u == 0 { break }
                units.append(u)
            }
            guard i <= bytes.count else { return nil }
            offset = (i + 3) & ~3
            return String(decoding: units, as: UTF16.self)
        }
    }
}

extension DwgEntity {
    /// What its proxy graphics draw, as plain entities in the world (a heavy 3D polyline for each line, polygon,
    /// circle and arc; a TEXT for each text), on its layer and in its colour where they don't say otherwise, each
    /// with its handle; and whether each is filled. Empty where it has none, or where it's of a kind DwgKit draws
    /// itself.
    public func proxyEntities(layers: [DwgLayer]) -> [(entity: DwgEntity, fill: Bool)] {
        guard case .other = kind, let bytes = graphics, let graphics = DwgProxyGraphics(bytes) else { return [] }
        return graphics.primitives.compactMap { primitive in
            var e = self
            e.graphics = nil
            e.extendedData = [:]
            let style: DwgProxyGraphics.Style
            switch primitive {
            case .path(let points, let closed, let s):
                guard !points.isEmpty else { return nil }
                style = s
                e.type = "POLYLINE"
                e.kind = .polyline(.init(flags: (closed ? 1 : 0) | 8, vertices: points.map { .init(point: $0) },
                                         constantWidth: 0, elevation: 0, thickness: 0, extrusion: .zAxis,
                                         isHeavy: true))
            case .text(let t, let s):
                guard !t.string.isEmpty, t.height > 0 else { return nil }
                style = s
                let normal = DwgProxyGraphics.unit(t.normal)
                let ocs = DwgAffine.ocs(normal)
                let dot = DwgProxyGraphics.dot
                let at = DwgPoint3(x: dot(t.position, ocs.x), y: dot(t.position, ocs.y), z: dot(t.position, ocs.z))
                e.type = "TEXT"
                e.kind = .text(.init(string: t.string, insertion: at, height: t.height,
                                     rotation: atan2(dot(t.direction, ocs.y), dot(t.direction, ocs.x)),
                                     widthFactor: t.widthFactor > 0 ? t.widthFactor : 1, oblique: t.oblique,
                                     generation: (t.backwards ? 2 : 0) | (t.upsideDown ? 4 : 0), extrusion: normal))
            }
            if let rgb = style.rgb {
                e.color = DwgColor(index: 256, rgb: rgb)
            } else if let index = style.colorIndex, index != 0 {
                e.color = DwgColor(index: Int16(clamping: index))
            }
            if let index = style.layer, layers.indices.contains(index) { e.layer = layers[index].name }
            if let weight = style.lineweight { e.lineweight = DwgLineweight(rawValue: weight) }
            let filled: Bool
            if case .path(_, let closed, _) = primitive { filled = closed && style.fill } else { filled = false }
            return (e, filled)
        }
    }
}
