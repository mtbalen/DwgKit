import Foundation

/// A piece of text as a layout shows it: its string, where it is on the layout, and where it came from.
public struct DwgText: Equatable, Sendable, Codable {
    public enum Kind: String, Equatable, Sendable, Codable {
        case text, mtext, attribute, constantAttribute, dimension, other
    }

    /// The string as shown, its formatting codes read: an MTEXT's paragraphs as new lines.
    public var string: String
    public var kind: Kind
    /// Where it's put (its insertion point), in the layout's units, after every block it's inside is placed.
    public var position: DwgPoint2
    /// Its height on the layout, and its turn (radians, anticlockwise).
    public var height: Double
    public var rotation: Double
    /// About where it lies on the layout: its glyphs' widths are guessed from its height, as no fonts are read.
    public var bounds: DwgRect
    /// Its layer, as it's shown (an entity on layer 0 in a block takes its block reference's).
    public var layer: String
    /// The entity it came from.
    public var handle: UInt64
    /// The block reference (outermost) it's in, and that block's name; nil where it's on the layout itself.
    public var insert: UInt64?
    public var blockName: String?
    /// An attribute's tag.
    public var tag: String?
}

/// A rectangle, its sides along the axes.
public struct DwgRect: Equatable, Hashable, Sendable, Codable {
    public var minX: Double, minY: Double, maxX: Double, maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        (self.minX, self.minY, self.maxX, self.maxY) = (minX, minY, maxX, maxY)
    }

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public var center: DwgPoint2 { DwgPoint2(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }

    func union(_ other: DwgRect) -> DwgRect {
        DwgRect(minX: min(minX, other.minX), minY: min(minY, other.minY), maxX: max(maxX, other.maxX),
                maxY: max(maxY, other.maxY))
    }

    /// Bounding rectangle of points.
    static func around(_ points: [DwgPoint2]) -> DwgRect {
        DwgRect(minX: points.map(\.x).min() ?? 0, minY: points.map(\.y).min() ?? 0,
                maxX: points.map(\.x).max() ?? 0, maxY: points.map(\.y).max() ?? 0)
    }
}

extension DwgPoint2: Codable {
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        self.init(x: try c.decode(Double.self), y: try c.decode(Double.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x)
        try c.encode(y)
    }
}

/// A 2D affine transform: x' = a x + c y + tx, y' = b x + d y + ty.
struct DwgTransform: Equatable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0

    static let identity = DwgTransform()

    func apply(_ p: DwgPoint2) -> DwgPoint2 {
        DwgPoint2(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty)
    }

    /// This after `inner`: inner applied first.
    func concatenating(_ inner: DwgTransform) -> DwgTransform {
        DwgTransform(a: a * inner.a + c * inner.b, b: b * inner.a + d * inner.b,
                     c: a * inner.c + c * inner.d, d: b * inner.c + d * inner.d,
                     tx: a * inner.tx + c * inner.ty + tx, ty: b * inner.tx + d * inner.ty + ty)
    }

    /// How much it scales lengths (its determinant's square root), and the turn it gives the X axis.
    var scale: Double { sqrt(abs(a * d - b * c)) }
    var rotation: Double { atan2(b, a) }
    var isMirrored: Bool { a * d - b * c < 0 }

    /// From an object's coordinate system (its extrusion), by AutoCAD's arbitrary axis rule, to the plane's X and Y.
    static func ocs(_ extrusion: DwgPoint3) -> DwgTransform {
        let n = extrusion
        let length = sqrt(n.x * n.x + n.y * n.y + n.z * n.z)
        guard length > 0, abs(n.z / length - 1) > 1e-9 else { return .identity }
        let nx = n.x / length, ny = n.y / length, nz = n.z / length
        // Ax = (Wy or Wz) × N.
        var ax: (Double, Double, Double)
        if abs(nx) < 1.0 / 64 && abs(ny) < 1.0 / 64 {
            ax = (nz, 0, -nx)              // (0,1,0) × N
        } else {
            ax = (-ny, nx, 0)              // (0,0,1) × N
        }
        let al = sqrt(ax.0 * ax.0 + ax.1 * ax.1 + ax.2 * ax.2)
        ax = (ax.0 / al, ax.1 / al, ax.2 / al)
        let ay = (ny * ax.2 - nz * ax.1, nz * ax.0 - nx * ax.2, nx * ax.1 - ny * ax.0)
        return DwgTransform(a: ax.0, b: ax.1, c: ay.0, d: ay.1, tx: 0, ty: 0)
    }

    static func placing(at point: DwgPoint2, rotation: Double, scaleX: Double, scaleY: Double,
                        base: DwgPoint2) -> DwgTransform {
        let cosine = cos(rotation), sine = sin(rotation)
        var t = DwgTransform(a: cosine * scaleX, b: sine * scaleX, c: -sine * scaleY, d: cosine * scaleY)
        let shifted = t.apply(DwgPoint2(x: -base.x, y: -base.y))
        t.tx = point.x + shifted.x
        t.ty = point.y + shifted.y
        return t
    }
}

extension DwgDrawing {
    /// The text a layout shows, in reading order: top to bottom, left to right. Text on layers that are off or
    /// frozen, and invisible attributes, are left out unless `includeHidden`.
    public func text(in layout: DwgLayout, includeHidden: Bool = false) -> [DwgText] {
        var walker = DwgTextWalker(drawing: self, includeHidden: includeHidden)
        walker.walk(entities(in: layout), transform: .identity, layer: nil, insert: nil, blockName: nil, depth: 0)
        return DwgTextWalker.readingOrder(walker.found)
    }

    /// The text of every layout, Model first.
    public func text(includeHidden: Bool = false) -> [DwgText] {
        layouts.flatMap { text(in: $0, includeHidden: includeHidden) }
    }
}

/// Walks a layout's entities, and the blocks they place, collecting their text.
struct DwgTextWalker {
    let drawing: DwgDrawing
    let includeHidden: Bool
    var blocks: [String: DwgBlock] = [:]
    var layersShown: [String: Bool] = [:]
    var found: [DwgText] = []
    /// Placed block references in all, held to a limit so no drawing can make the walk endless.
    var placed = 0
    static let maxDepth = 64, maxPlaced = 200_000

    init(drawing: DwgDrawing, includeHidden: Bool) {
        self.drawing = drawing
        self.includeHidden = includeHidden
        for block in drawing.blocks { blocks[block.name.uppercased()] = block }
        for layer in drawing.layers { layersShown[layer.name.uppercased()] = layer.isOn && !layer.isFrozen }
    }

    func shown(_ layer: String) -> Bool { includeHidden || layersShown[layer.uppercased()] ?? true }

    mutating func walk(_ entities: [DwgEntity], transform: DwgTransform, layer parentLayer: String?, insert: UInt64?,
                       blockName: String?, depth: Int) {
        guard depth <= Self.maxDepth else { return }
        for entity in entities {
            guard entity.isVisible || includeHidden else { continue }
            let layer = parentLayer != nil && entity.layer == "0" ? parentLayer! : entity.layer
            // A block reference on a layer that's off still shows what's in it on other layers; frozen hides all.
            let layerShown = shown(layer)
            switch entity.kind {
            case .other where entity.graphics != nil:
                // Proxy graphics: their text, as plain text (a multileader's note).
                guard layerShown else { continue }
                let parts = entity.proxyEntities(layers: drawing.layers).map(\.entity)
                walk(parts, transform: transform, layer: parentLayer, insert: insert, blockName: blockName,
                     depth: depth + 1)
            case .text(let text):
                guard layerShown else { continue }
                add(text, string: DwgTextFormat.plainText(text.string), kind: .text, entity: entity, layer: layer,
                    transform: transform, insert: insert, blockName: blockName, tag: nil)
            case .mtext(let mtext):
                guard layerShown else { continue }
                add(mtext, entity: entity, layer: layer, transform: transform, insert: insert, blockName: blockName)
            case .attributeDefinition(let definition):
                // Inside a block only a constant one shows (the others show as its references' attributes).
                guard layerShown, definition.isConstant, insert != nil else { continue }
                add(definition.text, string: DwgTextFormat.plainText(definition.text.string), kind: .constantAttribute,
                    entity: entity, layer: layer, transform: transform, insert: insert, blockName: blockName,
                    tag: definition.tag)
            case .insert(let reference):
                guard let block = blocks[reference.blockName.uppercased()], !block.isXref || !block.entities.isEmpty
                else { continue }
                let frozen = !includeHidden && drawing.layer(named: layer).map { $0.isFrozen } == true
                if frozen { continue }
                let ocs = DwgTransform.ocs(reference.extrusion)
                let base = DwgPoint2(x: block.basePoint.x, y: block.basePoint.y)
                let cells = min(max(reference.columns, 1) * max(reference.rows, 1), 1000)
                for cell in 0..<cells {
                    guard placed < Self.maxPlaced else { return }
                    placed += 1
                    let column = cell % max(reference.columns, 1), row = cell / max(reference.columns, 1)
                    // MINSERT's cells are spaced along the reference's own turned axes.
                    let cosine = cos(reference.rotation), sine = sin(reference.rotation)
                    let dx = Double(column) * reference.columnSpacing, dy = Double(row) * reference.rowSpacing
                    let at = DwgPoint2(x: reference.insertion.x + dx * cosine - dy * sine,
                                       y: reference.insertion.y + dx * sine + dy * cosine)
                    let placing = DwgTransform.placing(at: at, rotation: reference.rotation, scaleX: reference.scale.x,
                                                       scaleY: reference.scale.y, base: base)
                    let inner = transform.concatenating(ocs.concatenating(placing))
                    walk(block.entities, transform: inner, layer: layer, insert: insert ?? entity.handle,
                         blockName: blockName ?? block.name, depth: depth + 1)
                }
                // Attributes are where they are in the reference's own space, not the block's.
                for attribute in reference.attributes {
                    guard case .attribute(let value) = attribute.kind else { continue }
                    let attributeLayer = attribute.layer
                    guard includeHidden || (!value.isInvisible && attribute.isVisible && shown(attributeLayer)) else {
                        continue
                    }
                    add(value.text, string: DwgTextFormat.plainText(value.text.string), kind: .attribute,
                        entity: attribute, layer: attributeLayer, transform: transform,
                        insert: insert ?? entity.handle, blockName: blockName ?? block.name, tag: value.tag)
                }
            case .dimension(let dimension):
                // Drawn from its block, as AutoCAD keeps it; its text is there.
                guard let block = blocks[dimension.blockName.uppercased()] else { continue }
                var inner = DwgTextWalker(drawing: drawing, includeHidden: includeHidden)
                inner.blocks = blocks
                inner.layersShown = layersShown
                inner.placed = placed
                inner.walk(block.entities, transform: transform, layer: layer, insert: insert,
                           blockName: blockName, depth: depth + 1)
                placed = inner.placed
                for var text in inner.found {
                    if text.insert == nil { text.kind = .dimension; text.handle = entity.handle }
                    found.append(text)
                }
            default:
                continue
            }
        }
    }

    mutating func add(_ text: DwgEntity.Text, string: String, kind: DwgText.Kind, entity: DwgEntity, layer: String,
                      transform: DwgTransform, insert: UInt64?, blockName: String?, tag: String?) {
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Its box in its own frame, from its anchor: widths guessed at 0.6 of the height a character. Left on the
        // baseline it's placed at its insertion; aligned otherwise, at its alignment point; aligned and fit, between
        // the two.
        var width = Double(string.count) * text.height * 0.6 * max(text.widthFactor, 0.01)
        let horizontal = text.horizontalAlignment, vertical = text.verticalAlignment
        var anchorPoint = horizontal == 0 && vertical == 0 ? text.insertion : (text.alignmentPoint ?? text.insertion)
        var x0 = 0.0, y0 = 0.0
        switch horizontal {
        case 1: x0 = -width / 2
        case 2: x0 = -width
        case 3, 5:
            anchorPoint = text.insertion
            if let end = text.alignmentPoint {
                width = hypot(end.x - text.insertion.x, end.y - text.insertion.y)
            }
        case 4:
            x0 = -width / 2
            y0 = -text.height / 2
        default: break
        }
        if horizontal != 4 {
            switch vertical {
            case 2: y0 = -text.height / 2
            case 3: y0 = -text.height
            default: break
            }
        }
        place(string: string, kind: kind, entity: entity, layer: layer, transform: transform, insert: insert,
              blockName: blockName, tag: tag, anchor: anchorPoint, extrusion: text.extrusion, rotation: text.rotation,
              height: text.height, box: (x0, y0, x0 + width, y0 + text.height))
    }

    mutating func add(_ mtext: DwgEntity.MText, entity: DwgEntity, layer: String, transform: DwgTransform,
                      insert: UInt64?, blockName: String?) {
        let string = DwgTextFormat.plainMText(mtext.string)
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let lines = string.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = Double(lines.map(\.count).max() ?? 0)
        var width = longest * mtext.height * 0.6
        if mtext.width > 0 { width = min(width, mtext.width) }
        let total = mtext.height * (1 + Double(lines.count - 1) * 1.666 * max(mtext.lineSpacingFactor, 0.25))
        // Attachment: 1–3 top, 4–6 middle, 7–9 bottom; left, centre, right.
        let column = (max(mtext.attachment, 1) - 1) % 3, row = (max(mtext.attachment, 1) - 1) / 3
        let x0 = column == 0 ? 0 : column == 1 ? -width / 2 : -width
        let y1 = row == 0 ? 0 : row == 1 ? total / 2 : total
        // MTEXT's insertion and direction are in world coordinates, not its OCS.
        place(string: string, kind: .mtext, entity: entity, layer: layer, transform: transform, insert: insert,
              blockName: blockName, tag: nil, anchor: mtext.insertion, extrusion: DwgPoint3(x: 0, y: 0, z: 1),
              rotation: mtext.rotation, height: mtext.height, box: (x0, y1 - total, x0 + width, y1))
    }

    mutating func place(string: String, kind: DwgText.Kind, entity: DwgEntity, layer: String, transform: DwgTransform,
                        insert: UInt64?, blockName: String?, tag: String?, anchor: DwgPoint3, extrusion: DwgPoint3,
                        rotation: Double, height: Double, box: (Double, Double, Double, Double)) {
        let ocs = DwgTransform.ocs(extrusion)
        let local = DwgTransform.placing(at: DwgPoint2(x: anchor.x, y: anchor.y), rotation: rotation, scaleX: 1,
                                         scaleY: 1, base: DwgPoint2(x: 0, y: 0))
        let whole = transform.concatenating(ocs.concatenating(local))
        let corners = [DwgPoint2(x: box.0, y: box.1), DwgPoint2(x: box.2, y: box.1), DwgPoint2(x: box.2, y: box.3),
                       DwgPoint2(x: box.0, y: box.3)].map { whole.apply($0) }
        let position = whole.apply(DwgPoint2(x: 0, y: 0))
        let rotated = whole.rotation
        found.append(DwgText(string: string, kind: kind, position: position, height: height * whole.scale,
                             rotation: rotated < 0 ? rotated + 2 * .pi : rotated, bounds: DwgRect.around(corners),
                             layer: layer, handle: entity.handle, insert: insert, blockName: blockName, tag: tag))
    }

    /// Top to bottom, then left to right; text whose tops are within half a line of each other is one line.
    static func readingOrder(_ texts: [DwgText]) -> [DwgText] {
        let sorted = texts.sorted { $0.bounds.maxY != $1.bounds.maxY ? $0.bounds.maxY > $1.bounds.maxY
                                                                     : $0.bounds.minX < $1.bounds.minX }
        var lines: [[DwgText]] = []
        var lineTop = Double.infinity, lineHeight = 0.0
        for text in sorted {
            let h = max(text.height, 1e-9)
            if let last = lines.indices.last, lineTop - text.bounds.maxY <= 0.5 * min(lineHeight, h) {
                lines[last].append(text)
            } else {
                lines.append([text])
                lineTop = text.bounds.maxY
                lineHeight = h
            }
        }
        return lines.flatMap { $0.sorted { $0.bounds.minX < $1.bounds.minX } }
    }
}
