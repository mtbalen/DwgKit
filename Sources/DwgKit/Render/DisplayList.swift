import Foundation

/// A colour to draw with: red, green, blue and alpha, 0 to 1.
public struct DwgPaint: Equatable, Hashable, Sendable {
    public var red: Double, green: Double, blue: Double, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(rgb: UInt32, alpha: Double = 1) {
        self.init(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, alpha: alpha)
    }

    public static let black = DwgPaint(red: 0, green: 0, blue: 0)
    public static let white = DwgPaint(red: 1, green: 1, blue: 1)

    /// As #RRGGBB.
    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}

/// A path on the sheet: moves, lines and cubic curves, in the sheet's units.
public struct DwgPath: Equatable, Sendable {
    public enum Element: Equatable, Sendable {
        case move(DwgPoint2)
        case line(DwgPoint2)
        case curve(DwgPoint2, DwgPoint2, DwgPoint2)
        case close
    }

    public var elements: [Element] = []

    public init() {}

    var current: DwgPoint2? {
        for element in elements.reversed() {
            switch element {
            case .move(let p), .line(let p), .curve(_, _, let p): return p
            case .close: continue
            }
        }
        return nil
    }

    mutating func move(_ p: DwgPoint2) { elements.append(.move(p)) }
    mutating func line(_ p: DwgPoint2) { elements.append(.line(p)) }
    mutating func curve(_ c1: DwgPoint2, _ c2: DwgPoint2, _ p: DwgPoint2) { elements.append(.curve(c1, c2, p)) }
    mutating func close() { elements.append(.close) }

    public var isEmpty: Bool { elements.isEmpty }

    /// About how long it is: its lines, and its curves' control polygons.
    public var length: Double {
        var total = 0.0, current: DwgPoint2?, start: DwgPoint2?
        func add(_ p: DwgPoint2) {
            if let c = current { total += ((p.x - c.x) * (p.x - c.x) + (p.y - c.y) * (p.y - c.y)).squareRoot() }
            current = p
        }
        for element in elements {
            switch element {
            case .move(let p): current = p; start = p
            case .line(let p): add(p)
            case .curve(let a, let b, let p): add(a); add(b); add(p)
            case .close: if let start { add(start) }
            }
        }
        return total
    }

    /// The box round its points and control points.
    public var bounds: DwgRect? {
        var box: DwgRect?
        func add(_ p: DwgPoint2) {
            guard p.x.isFinite, p.y.isFinite else { return }
            box = box.map { DwgRect(minX: min($0.minX, p.x), minY: min($0.minY, p.y), maxX: max($0.maxX, p.x),
                                    maxY: max($0.maxY, p.y)) } ?? DwgRect(minX: p.x, minY: p.y, maxX: p.x, maxY: p.y)
        }
        for element in elements {
            switch element {
            case .move(let p), .line(let p): add(p)
            case .curve(let a, let b, let p): add(a); add(b); add(p)
            case .close: break
            }
        }
        return box
    }
}

/// How a path's outline is drawn.
public struct DwgStroke: Equatable, Sendable {
    public var paint: DwgPaint
    /// Its width in points (1/72 inch) as plotted, from its lineweight.
    public var points: Double
    /// Or its width in the sheet's units, where it's a polyline's own width (it scales with the sheet).
    public var units: Double?
    /// Dashes and gaps, in the sheet's units, from the path's start: dashes at even places, gaps at odd.
    public var dashes: [Double]?
}

/// Text placed on the sheet: one run, one font.
public struct DwgTextRun: Equatable, Sendable {
    public var string: String
    /// The font's family, as the computer names it.
    public var font: String
    public var bold: Bool
    public var italic: Bool
    /// The font's size, in the sheet's units: its em, not its capitals' height.
    public var size: Double
    /// From the run's own space (its baseline from 0 along X, Y up, in units of the sheet) to the sheet: where it's
    /// placed, turned, stretched and slanted.
    public var transform: DwgTextMatrix
    public var paint: DwgPaint
    public var underline: Bool
    /// Text kept unseen, under strokes that draw it (an SHX font's): there to be searched and selected.
    public var invisible = false
}

/// A 2D affine map: x' = a x + c y + tx, y' = b x + d y + ty.
public struct DwgTextMatrix: Equatable, Sendable {
    public var a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double

    func apply(_ p: DwgPoint2) -> DwgPoint2 { DwgPoint2(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty) }
}

/// What a drawing draws, in order, on the sheet: each item with the entity it's from.
public struct DwgDisplayList: Sendable {
    public enum Item: Sendable {
        case fill(DwgPath, DwgPaint, evenOdd: Bool, entity: UInt64)
        case stroke(DwgPath, DwgStroke, entity: UInt64)
        case text(DwgTextRun, bounds: DwgRect, entity: UInt64)
        /// A raster image, in its frame.
        case image(DwgPicture, entity: UInt64)
        /// What follows, to the matching `endClip`, is drawn only inside the path.
        case clip(DwgPath)
        case endClip
    }

    public var items: [Item] = []
    /// The box round everything drawn (clipped viewports' boxes, not what's clipped away).
    public var bounds: DwgRect?

    mutating func extend(_ box: DwgRect?) {
        guard let box else { return }
        bounds = bounds.map { $0.union(box) } ?? box
    }
}
