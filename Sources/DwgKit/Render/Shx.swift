import Foundation

/// An SHX file: AutoCAD's compiled shape fonts and shape files. Three kinds, told apart by their first line:
/// "AutoCAD-86 shapes 1.0" (or 1.1), shapes numbered by a byte (ASCII, and the drawing's codepage above it);
/// "AutoCAD-86 unifont 1.0", shapes numbered by Unicode; and "AutoCAD-86 bigfont 1.0", shapes numbered by the
/// double-byte codes of an Asian codepage. Each shape is a string of pen moves in the font's own units; a font's
/// shape 0 (or its header) says how far its capitals go above the baseline, and text is scaled to make that its
/// height. Read from the format as Autodesk documents it for shape files.
final class DwgShxFont: Sendable {
    enum Kind: Sendable { case shapes, unifont, bigfont }

    let kind: Kind
    let name: String
    /// How far capitals go above the baseline, and descenders below it, in the font's units.
    let above: Double
    let below: Double
    /// Each shape's specification: the bytes after its name, to its closing 0.
    let shapes: [Int: [UInt8]]
    /// A bigfont's lead bytes: a byte in one of these starts a two-byte code.
    let ranges: [ClosedRange<Int>]

    init?(data: Data) {
        let bytes = [UInt8](data)
        guard let end = bytes.prefix(48).firstIndex(of: 0x1A) else { return nil }
        let signature = String(decoding: bytes[..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        var reader = Reader(bytes: bytes, offset: end + 1)
        var shapes: [Int: [UInt8]] = [:]
        var info: [UInt8]?
        var ranges: [ClosedRange<Int>] = []

        /// A shape's bytes as stored: its name, a 0, its specification.
        func split(_ stored: [UInt8]) -> (String, [UInt8]) {
            guard let zero = stored.firstIndex(of: 0) else { return ("", stored) }
            return (String(decoding: stored[..<zero], as: UTF8.self), Array(stored[(zero + 1)...]))
        }

        if signature.hasPrefix("autocad-86 shapes") {
            kind = .shapes
            guard let _ = reader.u16(), let _ = reader.u16(), let count = reader.u16() else { return nil }
            var index: [(Int, Int)] = []
            for _ in 0..<count {
                guard let number = reader.u16(), let length = reader.u16() else { return nil }
                index.append((number, length))
            }
            for (number, length) in index {
                guard let stored = reader.take(length) else { break }
                if number == 0 { info = stored } else { shapes[number] = split(stored).1 }
            }
        } else if signature.hasPrefix("autocad-86 unifont") {
            kind = .unifont
            guard let _ = reader.u32(), let infoLength = reader.u16(), let stored = reader.take(infoLength) else {
                return nil
            }
            info = stored
            while let number = reader.u16(), let length = reader.u16() {
                guard let stored = reader.take(length) else { break }
                shapes[number] = split(stored).1
            }
        } else if signature.hasPrefix("autocad-86 bigfont") {
            kind = .bigfont
            guard let _ = reader.u16(), let count = reader.u16(), let rangeCount = reader.u16() else { return nil }
            for _ in 0..<rangeCount {
                guard let lo = reader.u16(), let hi = reader.u16() else { return nil }
                if lo <= hi { ranges.append(lo...hi) }
            }
            for _ in 0..<count {
                guard let number = reader.u16(), let length = reader.u16(), let offset = reader.u32() else { break }
                guard offset >= 0, offset + length <= bytes.count, length > 0 else { continue }
                let stored = Array(bytes[offset..<(offset + length)])
                if number == 0 { info = stored } else { shapes[number] = split(stored).1 }
            }
        } else {
            return nil
        }
        guard !shapes.isEmpty else { return nil }
        self.shapes = shapes
        self.ranges = ranges
        // The font's header: its name, then how far above and below the baseline it goes.
        if let info {
            let (name, rest) = split(info)
            self.name = name
            above = rest.count > 0 && rest[0] > 0 ? Double(rest[0]) : 1
            below = rest.count > 1 ? Double(rest[1]) : 0
        } else {
            name = ""
            above = 1
            below = 0
        }
    }

    convenience init?(url: URL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        self.init(data: data)
    }

    struct Reader {
        let bytes: [UInt8]
        var offset: Int

        mutating func u16() -> Int? {
            guard offset + 2 <= bytes.count else { return nil }
            defer { offset += 2 }
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        }

        mutating func u32() -> Int? {
            guard let lo = u16(), let hi = u16() else { return nil }
            return lo | hi << 16
        }

        mutating func take(_ n: Int) -> [UInt8]? {
            guard n >= 0, offset + n <= bytes.count else { return nil }
            defer { offset += n }
            return Array(bytes[offset..<(offset + n)])
        }
    }

    // MARK: Characters

    /// The shape a character is drawn with, where the font has one. `encoding` is the codepage a bigfont's codes
    /// are in.
    func code(for character: Character, encoding: String.Encoding = .shiftJIS) -> Int? {
        let scalars = character.unicodeScalars
        guard let scalar = scalars.first else { return nil }
        let v = Int(scalar.value)
        func has(_ c: Int) -> Int? { shapes[c] != nil ? c : nil }
        switch kind {
        case .unifont:
            if let c = has(v) { return c }
            // Diameter: fonts differ in which they have.
            if v == 0x2300 || v == 0x2205 || v == 0xD8 { return has(0x2300) ?? has(0x2205) ?? has(0xD8) ?? has(129) }
            if v == 0xB0 { return has(127) }
            if v == 0xB1 { return has(128) }
            return nil
        case .shapes:
            // AutoCAD's text fonts draw %%d, %%p and %%c as 127, 128 and 129.
            switch v {
            case 0xB0: return has(127) ?? has(v)
            case 0xB1: return has(128) ?? has(v)
            case 0x2300, 0x2205: return has(129) ?? has(0xD8)
            default: break
            }
            if v < 0x7F { return has(v) }
            if let byte = String(character).data(using: .windowsCP1252), byte.count == 1, let c = has(Int(byte[0])) {
                return c
            }
            return has(v)
        case .bigfont:
            if v < 0x80 { return has(v) }
            guard let data = String(character).data(using: encoding) else { return nil }
            let b = [UInt8](data)
            if b.count == 2, ranges.isEmpty || ranges.contains(where: { $0.contains(Int(b[0])) }) {
                return has(Int(b[0]) << 8 | Int(b[1]))
            }
            return b.count == 1 ? has(Int(b[0])) : nil
        }
    }

    /// A shape drawn: its strokes, and where the pen ends (the next character's start), in the font's units.
    func glyph(_ code: Int) -> DwgShxGlyph? {
        guard shapes[code] != nil else { return nil }
        var pen = Pen(font: self)
        pen.run(code, depth: 0)
        pen.finish()
        return DwgShxGlyph(strokes: pen.strokes, advance: pen.position)
    }

    /// Follows a shape's pen moves.
    struct Pen {
        let font: DwgShxFont
        var position = DwgPoint2(x: 0, y: 0)
        var down = true
        var scale = 1.0
        var stack: [DwgPoint2] = []
        var strokes: [[DwgPoint2]] = []
        var current: [DwgPoint2] = []

        /// The 16 directions a vector byte names: east, then anticlockwise, the ones between on a square.
        static let directions: [(Double, Double)] = [
            (1, 0), (1, 0.5), (1, 1), (0.5, 1), (0, 1), (-0.5, 1), (-1, 1), (-1, 0.5),
            (-1, 0), (-1, -0.5), (-1, -1), (-0.5, -1), (0, -1), (0.5, -1), (1, -1), (1, -0.5),
        ]

        mutating func finish() {
            if current.count > 1 { strokes.append(current) }
            current = []
        }

        mutating func penDown() {
            down = true
            if current.isEmpty { current = [position] }
        }

        mutating func penUp() {
            down = false
            finish()
        }

        /// To a point: drawn if the pen's down.
        mutating func go(_ p: DwgPoint2) {
            if down {
                if current.isEmpty { current = [position] }
                current.append(p)
            }
            position = p
        }

        mutating func moveBy(_ dx: Double, _ dy: Double) {
            go(DwgPoint2(x: position.x + dx * scale, y: position.y + dy * scale))
        }

        /// An arc round a centre, from an angle, through a sweep (anticlockwise if positive).
        mutating func arc(center: DwgPoint2, radius: Double, start: Double, sweep: Double) {
            let steps = max(2, Int((abs(sweep) / (.pi / 16)).rounded(.up)))
            for i in 1...steps {
                let a: Double = start + sweep * Double(i) / Double(steps)
                let x: Double = center.x + radius * cos(a)
                let y: Double = center.y + radius * sin(a)
                go(DwgPoint2(x: x, y: y))
            }
        }

        /// From here to a point, bulged: a bulge of ±127 a half circle, as a polyline's bulge is ±1.
        mutating func bulge(_ dx: Double, _ dy: Double, _ b: Int) {
            let end = DwgPoint2(x: position.x + dx * scale, y: position.y + dy * scale)
            let bulge = Double(b) / 127
            let cx = end.x - position.x, cy = end.y - position.y
            let d = (cx * cx + cy * cy).squareRoot()
            guard abs(bulge) > 1e-9, d > 0 else { go(end); return }
            let k = (1 - bulge * bulge) / (4 * bulge)
            let center = DwgPoint2(x: (position.x + end.x) / 2 - cy * k, y: (position.y + end.y) / 2 + cx * k)
            let radius = hypot(position.x - center.x, position.y - center.y)
            let start = atan2(position.y - center.y, position.x - center.x)
            arc(center: center, radius: radius, start: start, sweep: 4 * atan(bulge))
            position = end
        }

        static func signed(_ b: UInt8) -> Double { Double(Int8(bitPattern: b)) }

        /// The number of bytes the command at `i` takes, so a vertical-only one can be passed over.
        func length(_ s: [UInt8], at i: Int) -> Int {
            guard i < s.count else { return 1 }
            let b = s[i]
            if b >> 4 != 0 { return 1 }
            switch b {
            case 3, 4: return 2
            case 7:
                switch font.kind {
                case .unifont: return 3
                case .bigfont: return i + 1 < s.count && s[i + 1] == 0 ? 8 : 2
                case .shapes: return 2
                }
            case 8: return 3
            case 9, 13:
                var j = i + 1
                while j + 1 < s.count {
                    let zero = s[j] == 0 && s[j + 1] == 0
                    j += zero ? 2 : (b == 9 ? 2 : 3)
                    if zero { break }
                }
                return j - i
            case 10: return 3
            case 11: return 6
            case 12: return 4
            default: return 1
            }
        }

        mutating func run(_ code: Int, depth: Int) {
            guard depth < 16, let s = font.shapes[code] else { return }
            var i = 0
            func byte() -> UInt8? {
                guard i < s.count else { return nil }
                defer { i += 1 }
                return s[i]
            }
            while let b = byte() {
                if b >> 4 != 0 {
                    let (dx, dy) = Self.directions[Int(b & 0xF)]
                    let n = Double(b >> 4)
                    moveBy(dx * n, dy * n)
                    continue
                }
                switch b {
                case 0: return
                case 1: penDown()
                case 2: penUp()
                case 3: if let k = byte(), k > 0 { scale /= Double(k) }
                case 4: if let k = byte(), k > 0 { scale *= Double(k) }
                case 5: if stack.count < 16 { stack.append(position) }
                case 6:
                    if let p = stack.popLast() {
                        finish()
                        position = p
                        if down { current = [p] }
                    }
                case 7:
                    var sub = 0
                    switch font.kind {
                    case .unifont:
                        guard let hi = byte(), let lo = byte() else { return }
                        sub = Int(hi) << 8 | Int(lo)
                    case .shapes:
                        guard let n = byte() else { return }
                        sub = Int(n)
                    case .bigfont:
                        guard let n = byte() else { return }
                        sub = Int(n)
                        if n == 0 {
                            // An extended one: a code, then where and how big to draw it.
                            guard let hi = byte(), let lo = byte(), let ox = byte(), let oy = byte(), let _ = byte(),
                                  let h = byte() else { return }
                            sub = Int(hi) << 8 | Int(lo)
                            let saved = scale
                            position = DwgPoint2(x: position.x + Double(ox) * scale, y: position.y + Double(oy) * scale)
                            if h > 0 { scale *= Double(h) / font.above }
                            run(sub, depth: depth + 1)
                            scale = saved
                            continue
                        }
                    }
                    let saved = scale
                    run(sub, depth: depth + 1)
                    scale = saved
                case 8:
                    guard let x = byte(), let y = byte() else { return }
                    moveBy(Self.signed(x), Self.signed(y))
                case 9:
                    while let x = byte(), let y = byte(), x != 0 || y != 0 { moveBy(Self.signed(x), Self.signed(y)) }
                case 10:
                    guard let r = byte(), let o = byte() else { return }
                    octantArc(radius: Double(r) * scale, octants: o)
                case 11:
                    guard let startOffset = byte(), let endOffset = byte(), let rh = byte(), let rl = byte(),
                          let o = byte() else { return }
                    let radius = Double(Int(rh) << 8 | Int(rl)) * scale
                    let direction = o & 0x80 != 0 ? -1.0 : 1
                    let first = Double(o >> 4 & 7), n = Double(o & 7 == 0 ? 8 : o & 7)
                    let unit = Double.pi / 4
                    let start = first * unit + direction * Double(startOffset) / 256 * unit
                    let end = endOffset == 0 ? (first + direction * n) * unit
                        : (first + direction * (n - 1)) * unit + direction * Double(endOffset) / 256 * unit
                    guard radius > 0 else { continue }
                    let center = DwgPoint2(x: position.x - radius * cos(start), y: position.y - radius * sin(start))
                    arc(center: center, radius: radius, start: start, sweep: end - start)
                case 12:
                    guard let x = byte(), let y = byte(), let h = byte() else { return }
                    bulge(Self.signed(x), Self.signed(y), Int(Int8(bitPattern: h)))
                case 13:
                    while let x = byte(), let y = byte(), x != 0 || y != 0 {
                        guard let h = byte() else { return }
                        bulge(Self.signed(x), Self.signed(y), Int(Int8(bitPattern: h)))
                    }
                case 14:
                    // Only for vertical text: passed over.
                    i += length(s, at: i)
                default: continue
                }
            }
        }

        /// An arc of whole octants: its radius, and a byte of its direction (top bit: clockwise), first octant
        /// (bits 4–6) and number of octants (bits 0–2, 0 for all 8).
        mutating func octantArc(radius: Double, octants o: UInt8) {
            guard radius > 0 else { return }
            let direction = o & 0x80 != 0 ? -1.0 : 1
            let first = Double(o >> 4 & 7), n = Double(o & 7 == 0 ? 8 : o & 7)
            let start = first * .pi / 4
            let center = DwgPoint2(x: position.x - radius * cos(start), y: position.y - radius * sin(start))
            arc(center: center, radius: radius, start: start, sweep: direction * n * .pi / 4)
        }
    }
}

/// A shape drawn, in its font's units: its pen-down strokes, and where the pen ends.
struct DwgShxGlyph: Sendable {
    var strokes: [[DwgPoint2]]
    var advance: DwgPoint2
}
