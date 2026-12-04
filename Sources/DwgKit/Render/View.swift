import Foundation

/// A layout drawn: what's on it, as a display list, and the sheet it's on. Draws into a Core Graphics context, or
/// as a PNG, a PDF (its text kept as text) or SVG.
public struct DwgView: Sendable {
    public let layout: String
    public let options: DwgRenderOptions
    public let displayList: DwgDisplayList
    /// The part of the sheet drawn, in its units.
    public let frame: DwgRect
    /// Points (1/72 inch) a unit of the sheet is drawn as.
    public let pointsPerUnit: Double
    let fonts: DwgFonts

    /// The size it's drawn at, in points.
    public var width: Double { frame.width * pointsPerUnit }
    public var height: Double { frame.height * pointsPerUnit }

    /// Model space is fitted to this many points on its longer side (an A1 sheet's width).
    public static let modelSize = 2384.0

    public init(_ drawing: DwgDrawing, layout: DwgLayout, options: DwgRenderOptions = .init()) {
        let fonts = DwgFonts(folders: options.fontFolders, bigFontEncoding: Self.encoding(drawing))
        var renderer = DwgRenderer(drawing: drawing, options: options, fonts: fonts)
        renderer.draw(layout: layout)
        self.init(layout: layout.name, isModel: layout.isModel, imperial: drawing.header.integer("$MEASUREMENT") == 0,
                  list: renderer.list, options: options, fonts: fonts)
    }

    /// A display list made some other way (two drawings', overlaid), framed as a layout's is.
    init(layout name: String, isModel: Bool, imperial: Bool, list: DwgDisplayList, options: DwgRenderOptions,
         fonts: DwgFonts) {
        self.layout = name
        self.options = options
        self.fonts = fonts
        self.displayList = list
        var box = list.bounds ?? DwgRect(minX: 0, minY: 0, maxX: 297, maxY: 210)
        if isModel, let focus = Self.focus(list) { box = focus }
        if box.width <= 0 || box.height <= 0 {
            let side = max(box.width, box.height, 1)
            box = DwgRect(minX: box.center.x - side / 2, minY: box.center.y - side / 2, maxX: box.center.x + side / 2,
                          maxY: box.center.y + side / 2)
        }
        // A margin of 1% round it.
        let margin = max(box.width, box.height) * 0.01
        frame = DwgRect(minX: box.minX - margin, minY: box.minY - margin, maxX: box.maxX + margin,
                        maxY: box.maxY + margin)
        if isModel {
            pointsPerUnit = Self.modelSize / max(frame.width, frame.height)
        } else {
            // Paper in millimetres, or in inches where the drawing is imperial.
            pointsPerUnit = imperial ? 72 : 72 / 25.4
        }
    }

    /// The codepage a drawing's big fonts' codes are in, from its own.
    static func encoding(_ drawing: DwgDrawing) -> String.Encoding {
        let page = (drawing.header.string("$DWGCODEPAGE") ?? "").uppercased()
        func cf(_ e: CFStringEncodings) -> String.Encoding {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue)))
        }
        if page.hasSuffix("936") { return cf(.GB_18030_2000) }
        if page.hasSuffix("949") { return cf(.EUC_KR) }
        if page.hasSuffix("950") { return cf(.big5) }
        return .shiftJIS
    }

    /// Where model space's drawing is: what's drawn, but for a few strays far off (a line to nowhere, a frame
    /// round a whole site). The boxes of everything whose centre is among the middle 99% each way.
    static func focus(_ list: DwgDisplayList) -> DwgRect? {
        var boxes: [DwgRect] = []
        for item in list.items {
            switch item {
            case .fill(let path, _, _, _), .stroke(let path, _, _): if let b = path.bounds { boxes.append(b) }
            case .text(_, let bounds, _): boxes.append(bounds)
            case .image(let picture, _): if let b = picture.clip.bounds { boxes.append(b) }
            case .clip, .endClip: continue
            }
        }
        guard boxes.count >= 20 else { return nil }
        let xs = boxes.map(\.center.x).sorted(), ys = boxes.map(\.center.y).sorted()
        let lo = boxes.count / 200, hi = boxes.count - 1 - boxes.count / 200
        let window = DwgRect(minX: xs[lo], minY: ys[lo], maxX: xs[hi], maxY: ys[hi])
        // Those, but not anything much bigger than them all.
        let span = max(window.width, window.height)
        var result: DwgRect?
        for b in boxes where window.contains(b.center) && max(b.width, b.height) <= 3 * span + 1e-9 {
            result = result.map { $0.union(b) } ?? b
        }
        return result
    }

    /// The entity drawn at a point of the sheet (in its units), topmost first: within `tolerance` of a line, or
    /// inside a fill or a text's box.
    public func entity(at point: DwgPoint2, tolerance: Double? = nil) -> UInt64? {
        let tolerance = tolerance ?? 2 / pointsPerUnit
        for item in displayList.items.reversed() {
            switch item {
            case .text(_, let bounds, let entity):
                if bounds.contains(point) { return entity }
            case .fill(let path, _, _, let entity):
                if let b = path.bounds, b.contains(point) { return entity }
            case .stroke(let path, _, let entity):
                if path.distance(to: point) <= tolerance { return entity }
            case .image(let picture, let entity):
                if let b = picture.clip.bounds, b.contains(point) { return entity }
            case .clip, .endClip:
                continue
            }
        }
        return nil
    }

    /// As SVG: the sheet's size in points, its units mapped onto them.
    public func svg() -> String {
        DwgSVGWriter(view: self).write()
    }
}

extension DwgRect {
    func contains(_ p: DwgPoint2) -> Bool { p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY }
}

extension DwgPath {
    /// Its points, curves flattened into lines, as subpaths.
    func polylines(steps: Int = 8) -> [[DwgPoint2]] {
        var result: [[DwgPoint2]] = []
        var current: [DwgPoint2] = []
        for element in elements {
            switch element {
            case .move(let p):
                if current.count > 0 { result.append(current) }
                current = [p]
            case .line(let p): current.append(p)
            case .curve(let c1, let c2, let p):
                guard let p0 = current.last else { current = [p]; continue }
                for s in 1...steps {
                    let t = Double(s) / Double(steps), u = 1 - t
                    current.append(DwgPoint2(
                        x: u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x,
                        y: u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y))
                }
            case .close:
                if let first = current.first { current.append(first) }
            }
        }
        if current.count > 0 { result.append(current) }
        return result
    }

    func distance(to p: DwgPoint2) -> Double {
        var best = Double.infinity
        for line in polylines() {
            if line.count == 1 { best = min(best, hypot(line[0].x - p.x, line[0].y - p.y)) }
            for (a, b) in zip(line, line.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
                let t = length > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length)) : 0
                best = min(best, hypot(a.x + t * dx - p.x, a.y + t * dy - p.y))
            }
        }
        return best
    }
}

extension DwgDrawing {
    /// A layout drawn.
    public func view(of layout: DwgLayout, options: DwgRenderOptions = .init()) -> DwgView {
        DwgView(self, layout: layout, options: options)
    }
}
