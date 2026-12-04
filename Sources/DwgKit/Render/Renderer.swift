import Foundation

/// How a layout is drawn.
public struct DwgRenderOptions: Sendable {
    public enum Background: Sendable { case paper, dark }
    public enum Colours: Sendable { case asDrawn, monochrome }

    /// White, as plotted, or dark, as AutoCAD's model space: colour 7 is black on the one, white on the other.
    public var background: Background
    public var colours: Colours
    /// Lines as wide as their lineweights, as plotted; or all thin.
    public var lineweights: Bool
    /// Leave out layers that aren't plotted (and Defpoints), as plotting does.
    public var plottedOnly: Bool
    /// Folders of SHX fonts (AutoCAD's Fonts folder, or a firm's own): text in an SHX font found in them is drawn
    /// in it, stroke by stroke, as AutoCAD draws it, with its text kept, unseen, for searching and selecting.
    /// Without them, or for a font not in them, text is drawn in a computer font of a like look.
    public var fontFolders: [URL]
    /// Folders the drawing's raster images may be in (searched through), found by their files' names where they
    /// aren't where the drawing saved them. An image found is drawn in its frame; one not found, only its frame.
    public var imageFolders: [URL]

    public init(background: Background = .paper, colours: Colours = .asDrawn, lineweights: Bool = true,
                plottedOnly: Bool = true, fontFolders: [URL] = [], imageFolders: [URL] = []) {
        self.background = background
        self.colours = colours
        self.lineweights = lineweights
        self.plottedOnly = plottedOnly
        self.fontFolders = fontFolders
        self.imageFolders = imageFolders
    }

    var backgroundPaint: DwgPaint { background == .paper ? .white : DwgPaint(rgb: 0x212830) }
}

/// Walks a layout's entities, the blocks they place and the viewports onto model space, into a display list.
struct DwgRenderer {
    let drawing: DwgDrawing
    let options: DwgRenderOptions
    let fonts: DwgFonts
    var list = DwgDisplayList()

    var blocks: [String: DwgBlock] = [:]
    var layers: [String: DwgLayer] = [:]
    /// Raster images' files, and their IMAGEDEFs' saved paths by handle.
    let images: DwgImageLibrary
    var imagePaths: [UInt64: String] = [:]
    /// The layers in the table's order, as proxy graphics number them.
    var layerTable: [DwgLayer] = []
    var layerNames: [UInt64: String] = [:]
    var linetypes: [String: DwgLinetype] = [:]
    var styles: [String: DwgTextStyle] = [:]
    var ltscale = 1.0, psltscale = true, lineweightDefault = 0.25, arrowSize = 2.5
    var placed = 0
    /// Tag each item with the outermost entity it's drawn for (its block reference's), not its own.
    var tagOutermost = false
    /// Draw what viewports show (not, where only a layout's own entities are wanted).
    var viewportContents = true
    /// The smallest detail worth drawing, in sheet units: hatch lines closer than it are a tint.
    var detail = 0.0
    static let maxDepth = 64, maxPlaced = 300_000

    /// What an entity inherits from where it is: the map onto the sheet, and from the block reference it's in its
    /// layer (for layer 0), colour, linetype and lineweight (for ByBlock).
    struct Context {
        var map: DwgAffine = .identity
        var layer: String?
        var color = DwgColor(index: 7)
        var linetype = "CONTINUOUS"
        var lineweight = DwgLineweight.standard
        /// Sheet units per linetype unit.
        var linetypeUnit = 1.0
        /// Layers frozen in the viewport being drawn, upper case.
        var frozen: Set<String> = []
        var depth = 0
        /// Whether what's drawn counts in the sheet's bounds (not what a viewport shows: its frame does).
        var bounded = true
        /// A viewport's window on the sheet: what's wholly outside it isn't drawn (nor kept, as hidden text).
        var window: DwgRect?
        /// The entity on the layout (or in model space) what's drawn is part of, where items are to be tagged
        /// with it rather than with their own (a block reference's, for what its block draws).
        var outer: UInt64?
    }

    init(drawing: DwgDrawing, options: DwgRenderOptions, fonts: DwgFonts) {
        self.drawing = drawing
        self.options = options
        self.fonts = fonts
        images = DwgImageLibrary(folders: options.imageFolders)
        for object in drawing.objects.values {
            if case .imageDefinition(let path, _) = object.kind { imagePaths[object.handle] = path }
        }
        for block in drawing.blocks { blocks[block.name.uppercased()] = block }
        layerTable = drawing.layers
        for layer in drawing.layers {
            layers[layer.name.uppercased()] = layer
            layerNames[layer.handle] = layer.name.uppercased()
        }
        for linetype in drawing.linetypes { linetypes[linetype.name.uppercased()] = linetype }
        for style in drawing.textStyles { styles[style.name.uppercased()] = style }
        let header = drawing.header
        if let v = header.double("$LTSCALE"), v > 0 { ltscale = v }
        if let v = header.integer("$PSLTSCALE") { psltscale = v != 0 }
        if let v = header.integer("$LWDEFAULT"), v > 0 { lineweightDefault = Double(v) / 100 }
        let dimscale = header.double("$DIMSCALE").flatMap { $0 > 0 ? $0 : nil } ?? 1
        if let v = header.double("$DIMASZ"), v > 0 { arrowSize = v * dimscale }
    }

    // MARK: Layouts

    mutating func draw(layout: DwgLayout) {
        let entities = drawing.entities(in: layout)
        var context = Context()
        if layout.isModel {
            if let low = drawing.header.point("$EXTMIN"), let high = drawing.header.point("$EXTMAX"),
               high.x > low.x, high.y > low.y, high.x - low.x < 1e12 {
                detail = max(high.x - low.x, high.y - low.y) / 8000
            }
            draw(entities, context)
            return
        }
        // Paper space: its own entities, and each viewport's view of model space, in the order they're in.
        let model = drawing.layouts.first(where: \.isModel).map { drawing.entities(in: $0) }
            ?? drawing.modelSpace?.entities ?? []
        let byHandle = Dictionary(entities.map { ($0.handle, $0) }, uniquingKeysWith: { a, _ in a })
        context.bounded = true
        // Paper in millimetres or inches: a fifth of a millimetre.
        detail = drawing.header.integer("$MEASUREMENT") == 0 ? 0.008 : 0.2
        for entity in entities {
            if case .viewport(let viewport) = entity.kind {
                guard viewport.id != 1 else { continue }
                drawViewport(viewport, entity: entity, model: model, boundary: viewport.clipBoundary.flatMap {
                    byHandle[$0] }, context: context)
            } else {
                draw([entity], context)
            }
        }
    }

    mutating func drawViewport(_ viewport: DwgEntity.Viewport, entity: DwgEntity, model: [DwgEntity],
                               boundary: DwgEntity?, context: Context) {
        // Its layer off or not plotted hides its frame, not what it shows; frozen hides both.
        let layer = layerName(entity, context).uppercased()
        guard viewport.status >= 0, viewport.flags & 0x20000 == 0, viewport.width > 0, viewport.height > 0,
              viewport.viewHeight > 0, entity.isVisible, layers[layer]?.isFrozen != true else { return }
        // Its frame: a rectangle, or the entity it's clipped to.
        var frame = DwgPathBuilder(context.map)
        let c = viewport.center.xy, w = viewport.width / 2, h = viewport.height / 2
        frame.move(DwgPoint2(x: c.x - w, y: c.y - h))
        frame.line(DwgPoint2(x: c.x + w, y: c.y - h))
        frame.line(DwgPoint2(x: c.x + w, y: c.y + h))
        frame.line(DwgPoint2(x: c.x - w, y: c.y + h))
        frame.close()
        var clip = frame.path
        if let boundary, let path = outline(boundary, context), !path.isEmpty { clip = path }
        list.extend(clip.bounds)

        let scale = viewport.height / viewport.viewHeight
        let view = DwgAffine.view(direction: viewport.viewDirection, target: viewport.viewTarget, twist: viewport.twist)
        let placing = DwgAffine.translation(DwgPoint3(x: c.x, y: c.y, z: 0))
            .concatenating(.scaling(scale, scale, scale))
            .concatenating(.translation(DwgPoint3(x: -viewport.viewCenter.x, y: -viewport.viewCenter.y, z: 0)))
        var inner = Context()
        inner.map = context.map.concatenating(placing).concatenating(view)
        inner.linetypeUnit = psltscale ? context.linetypeUnit : context.linetypeUnit * scale
        inner.frozen = Set(viewport.frozenLayers.compactMap { layerNames[$0] })
        inner.bounded = false
        inner.window = clip.bounds
        guard viewportContents else { return }
        list.items.append(.clip(clip))
        draw(model, inner)
        list.items.append(.endClip)
        if visible(entity, context) { emitStroke(clip, stroke(entity, context), entity, context) }
    }

    /// A closed entity's outline, for a viewport clipped to it.
    func outline(_ entity: DwgEntity, _ context: Context) -> DwgPath? {
        switch entity.kind {
        case .polyline(let polyline):
            var builder = DwgPathBuilder(context.map.concatenating(.ocs(polyline.extrusion)),
                                         elevation: polyline.elevation)
            builder.polyline(polyline.vertices, closed: true)
            return builder.path
        case .circle(let circle):
            var builder = DwgPathBuilder(context.map.concatenating(.ocs(circle.extrusion)), elevation: circle.center.z)
            builder.arc(center: circle.center.xy, radius: circle.radius, start: 0, end: 2 * .pi, move: true)
            builder.close()
            return builder.path
        case .ellipse, .spline:
            var copy = self
            copy.list = DwgDisplayList()
            copy.draw([entity], context)
            for item in copy.list.items { if case .stroke(var path, _, _) = item { path.close(); return path } }
            return nil
        default: return nil
        }
    }

    // MARK: Properties

    /// The layer an entity is on, where it's in a block on layer 0: the reference's.
    func layerName(_ entity: DwgEntity, _ context: Context) -> String {
        entity.layer == "0" ? (context.layer ?? "0") : entity.layer
    }

    func visible(_ entity: DwgEntity, _ context: Context) -> Bool {
        guard entity.isVisible else { return false }
        let name = layerName(entity, context).uppercased()
        if context.frozen.contains(name) { return false }
        if options.plottedOnly && name == "DEFPOINTS" { return false }
        guard let layer = layers[name] else { return true }
        return layer.isOn && !layer.isFrozen && (!options.plottedOnly || layer.isPlotted)
    }

    func color(_ entity: DwgEntity, _ context: Context) -> DwgColor {
        if entity.color.isByBlock { return context.color }
        if entity.color.isByLayer {
            return layers[layerName(entity, context).uppercased()]?.color ?? DwgColor(index: 7)
        }
        return entity.color
    }

    func paint(_ color: DwgColor) -> DwgPaint {
        if options.colours == .monochrome {
            return options.background == .paper ? .black : .white
        }
        if color.rgb == nil, color.index == 7 || color.isByBlock || color.isByLayer {
            return options.background == .paper ? .black : .white
        }
        guard let rgb = color.resolvedRGB else { return options.background == .paper ? .black : .white }
        // White on white is drawn black, as plotted.
        if options.background == .paper, rgb == 0xFFFFFF { return .black }
        return DwgPaint(rgb: rgb)
    }

    func lineweight(_ entity: DwgEntity, _ context: Context) -> DwgLineweight {
        switch entity.lineweight {
        case .byBlock: return context.lineweight
        case .byLayer: return layers[layerName(entity, context).uppercased()]?.lineweight ?? .standard
        default: return entity.lineweight
        }
    }

    /// A lineweight's width in points.
    func points(_ weight: DwgLineweight) -> Double {
        guard options.lineweights else { return 0.25 }
        let mm = weight.millimetres ?? lineweightDefault
        return max(mm, 0.05) * 72 / 25.4
    }

    func linetype(_ entity: DwgEntity, _ context: Context) -> String {
        let name = entity.linetype.uppercased()
        if name == "BYBLOCK" { return context.linetype }
        if name == "BYLAYER" || name.isEmpty {
            return layers[layerName(entity, context).uppercased()]?.linetype.uppercased() ?? "CONTINUOUS"
        }
        return name
    }

    /// Dashes and gaps in sheet units, or nil for a continuous line.
    func dashes(_ entity: DwgEntity, _ context: Context, scale: Double) -> [Double]? {
        let name = linetype(entity, context)
        guard name != "CONTINUOUS", let type = linetypes[name], !type.elements.isEmpty else { return nil }
        let factor = ltscale * (entity.linetypeScale > 0 ? entity.linetypeScale : 1) * context.linetypeUnit * scale
        var result: [Double] = []
        for element in type.elements {
            let on = element.length >= 0
            let length = abs(element.length) * factor
            if result.isEmpty && !on { result.append(0) }
            if !result.isEmpty && (result.count % 2 == 1) == on {
                result[result.count - 1] += length          // two of a kind running on: one
            } else {
                result.append(length)
            }
        }
        if result.count % 2 == 1 { result.append(0) }
        guard result.reduce(0, +) > 0 else { return nil }
        return result
    }

    func stroke(_ entity: DwgEntity, _ context: Context, scale: Double = 1) -> DwgStroke {
        DwgStroke(paint: paint(color(entity, context)), points: points(lineweight(entity, context)), units: nil,
                  dashes: dashes(entity, context, scale: scale))
    }

    // MARK: Entities

    func outside(_ box: DwgRect?, _ context: Context) -> Bool {
        guard let window = context.window, let box else { return false }
        return box.maxX < window.minX || box.minX > window.maxX || box.maxY < window.minY || box.minY > window.maxY
    }

    mutating func emitStroke(_ path: DwgPath, _ stroke: DwgStroke, _ entity: DwgEntity, _ context: Context) {
        guard !path.isEmpty, !outside(path.bounds, context) else { return }
        var stroke = stroke
        // A pattern too fine for its length (so many dashes they'd look a line, and take long to draw): a line.
        if let dashes = stroke.dashes {
            let period = dashes.reduce(0, +)
            if period <= 0 || path.length / period > 20_000 || period < detail { stroke.dashes = nil }
        }
        if context.bounded { list.extend(path.bounds) }
        list.items.append(.stroke(path, stroke, entity: context.outer ?? entity.handle))
    }

    mutating func emitFill(_ path: DwgPath, _ paint: DwgPaint, _ entity: DwgEntity, _ context: Context) {
        guard !path.isEmpty, !outside(path.bounds, context) else { return }
        if context.bounded { list.extend(path.bounds) }
        list.items.append(.fill(path, paint, evenOdd: true, entity: context.outer ?? entity.handle))
    }

    mutating func draw(_ entities: [DwgEntity], _ context: Context) {
        guard context.depth <= Self.maxDepth else { return }
        for entity in entities {
            var context = context
            if tagOutermost, context.outer == nil { context.outer = entity.handle }
            switch entity.kind {
            case .insert(let reference): drawInsert(reference, entity, context)
            case .dimension(let dimension):
                guard visible(entity, context), let block = blocks[dimension.blockName.uppercased()] else { continue }
                var inner = context
                inner.layer = layerName(entity, context)
                inner.color = color(entity, context)
                inner.linetype = linetype(entity, context)
                inner.lineweight = lineweight(entity, context)
                inner.depth += 1
                draw(block.entities, inner)
            case .other where entity.graphics != nil:
                guard visible(entity, context) else { continue }
                drawProxy(entity, context)
            default:
                guard visible(entity, context) else { continue }
                drawShape(entity, context)
            }
        }
    }

    /// An entity DwgKit doesn't read, as its proxy graphics draw it.
    mutating func drawProxy(_ entity: DwgEntity, _ context: Context) {
        for (part, fill) in entity.proxyEntities(layers: layerTable) where visible(part, context) {
            guard fill, case .polyline(let polyline) = part.kind, let first = polyline.vertices.first else {
                drawShape(part, context)
                continue
            }
            var b = DwgPathBuilder(context.map)
            b.move3(first.point)
            for v in polyline.vertices.dropFirst() { b.line3(v.point) }
            b.close()
            emitFill(b.path, paint(color(part, context)), part, context)
        }
    }

    mutating func drawInsert(_ reference: DwgEntity.Insert, _ entity: DwgEntity, _ context: Context) {
        let layer = layerName(entity, context)
        // A reference on a frozen layer hides everything in it; on a layer that's off, only what's on it.
        if context.frozen.contains(layer.uppercased()) || layers[layer.uppercased()]?.isFrozen == true { return }
        guard entity.isVisible else { return }
        if let block = blocks[reference.blockName.uppercased()] {
            var inner = context
            inner.layer = layer
            inner.color = color(entity, context)
            inner.linetype = linetype(entity, context)
            inner.lineweight = lineweight(entity, context)
            inner.depth += 1
            let ocs = context.map.concatenating(.ocs(reference.extrusion))
            let base = block.basePoint
            let columns = max(reference.columns, 1), rows = max(reference.rows, 1)
            let cells = min(columns * rows, 10_000)
            let sx = reference.scale.x == 0 ? 1 : reference.scale.x, sy = reference.scale.y == 0 ? 1 : reference.scale.y
            let sz = reference.scale.z == 0 ? 1 : reference.scale.z
            inner.linetypeUnit = context.linetypeUnit * (abs(sx * sy)).squareRoot()
            for cell in 0..<cells {
                guard placed < Self.maxPlaced else { break }
                placed += 1
                let column = cell % columns, row = cell / columns
                let cosine = cos(reference.rotation), sine = sin(reference.rotation)
                let dx = Double(column) * reference.columnSpacing, dy = Double(row) * reference.rowSpacing
                let at = DwgPoint3(x: reference.insertion.x + dx * cosine - dy * sine,
                                   y: reference.insertion.y + dx * sine + dy * cosine, z: reference.insertion.z)
                inner.map = ocs.concatenating(.translation(at)).concatenating(.rotation(reference.rotation))
                    .concatenating(.scaling(sx, sy, sz))
                    .concatenating(.translation(DwgPoint3(x: -base.x, y: -base.y, z: -base.z)))
                draw(block.entities, inner)
            }
        }
        // Its attributes, in the reference's own space.
        for attribute in reference.attributes {
            guard case .attribute(let value) = attribute.kind, !value.isInvisible, visible(attribute, context) else {
                continue
            }
            drawText(value.text, attribute, context)
        }
    }

    mutating func drawShape(_ entity: DwgEntity, _ context: Context) {
        switch entity.kind {
        case .line(let line):
            var b = DwgPathBuilder(context.map)
            b.move3(line.start)
            b.line3(line.end)
            emitStroke(b.path, stroke(entity, context), entity, context)
        case .point(let point):
            var b = DwgPathBuilder(context.map)
            b.move3(point.location)
            b.line3(point.location)
            var s = stroke(entity, context)
            s.dashes = nil
            emitStroke(b.path, s, entity, context)
        case .circle(let circle):
            var b = DwgPathBuilder(context.map.concatenating(.ocs(circle.extrusion)), elevation: circle.center.z)
            b.arc(center: circle.center.xy, radius: circle.radius, start: 0, end: 2 * .pi, move: true)
            b.close()
            emitStroke(b.path, stroke(entity, context), entity, context)
        case .arc(let arc):
            var b = DwgPathBuilder(context.map.concatenating(.ocs(arc.extrusion)), elevation: arc.center.z)
            b.arc(center: arc.center.xy, radius: arc.radius, start: arc.startAngle, end: arc.endAngle, move: true)
            emitStroke(b.path, stroke(entity, context), entity, context)
        case .ellipse(let ellipse):
            let n = ellipse.extrusion, m = ellipse.majorAxis
            let length = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
            let unit = length > 0 ? DwgPoint3(x: n.x / length, y: n.y / length, z: n.z / length) : .zAxis
            let minor = DwgPoint3(x: (unit.y * m.z - unit.z * m.y) * ellipse.ratio,
                                  y: (unit.z * m.x - unit.x * m.z) * ellipse.ratio,
                                  z: (unit.x * m.y - unit.y * m.x) * ellipse.ratio)
            let frame = DwgAffine(x: m, y: minor, z: unit, t: ellipse.center)
            var b = DwgPathBuilder(context.map.concatenating(frame))
            var end = ellipse.endParameter
            while end <= ellipse.startParameter { end += 2 * .pi }
            b.ellipticalArc(center: .zero, major: DwgPoint2(x: 1, y: 0), minor: DwgPoint2(x: 0, y: 1),
                            start: ellipse.startParameter, end: end, move: true)
            emitStroke(b.path, stroke(entity, context), entity, context)
        case .spline(let spline):
            let points = DwgSpline.points(degree: spline.degree, knots: spline.knots,
                                          controlPoints: spline.controlPoints, weights: spline.weights,
                                          fitPoints: spline.fitPoints, closed: spline.isClosed)
            guard let first = points.first else { return }
            var b = DwgPathBuilder(context.map)
            b.move3(first)
            for p in points.dropFirst() { b.line3(p) }
            emitStroke(b.path, stroke(entity, context), entity, context)
        case .polyline(let polyline): drawPolyline(polyline, entity, context)
        case .solid(let solid):
            let corners = solid.corners
            guard corners.count >= 3 else { return }
            if entity.type == "3DFACE" {
                var b = DwgPathBuilder(context.map)
                for (i, corner) in corners.enumerated() {
                    let next = corners[(i + 1) % corners.count]
                    guard solid.invisibleEdges & (1 << i) == 0 else { continue }
                    b.move3(corner)
                    b.line3(next)
                }
                emitStroke(b.path, stroke(entity, context), entity, context)
                return
            }
            // A SOLID's corners go in a Z: first, second, fourth, third round.
            let order = corners.count == 4 ? [0, 1, 3, 2] : [0, 1, 2]
            var b = DwgPathBuilder(context.map.concatenating(.ocs(solid.extrusion)), elevation: corners[0].z)
            b.move(corners[order[0]].xy)
            for i in order.dropFirst() { b.line(corners[i].xy) }
            b.close()
            emitFill(b.path, paint(color(entity, context)), entity, context)
        case .text(let text): drawText(text, entity, context)
        case .attributeDefinition(let definition):
            // Only a constant one, in a block, shows.
            guard definition.isConstant, context.depth > 0 else { return }
            drawText(definition.text, entity, context)
        case .attribute(let attribute):
            guard !attribute.isInvisible else { return }
            drawText(attribute.text, entity, context)
        case .mtext(let mtext): drawMText(mtext, entity, context)
        case .leader(let leader): drawLeader(leader, entity, context)
        case .hatch(let hatch): drawHatch(hatch, entity, context)
        case .raster(let raster): drawRaster(raster, entity, context)
        case .viewport(let viewport):
            // In model space or a block: only its frame.
            guard viewport.id != 1 else { return }
            var b = DwgPathBuilder(context.map)
            let c = viewport.center, w = viewport.width / 2, h = viewport.height / 2
            b.move(DwgPoint2(x: c.x - w, y: c.y - h)); b.line(DwgPoint2(x: c.x + w, y: c.y - h))
            b.line(DwgPoint2(x: c.x + w, y: c.y + h)); b.line(DwgPoint2(x: c.x - w, y: c.y + h)); b.close()
            emitStroke(b.path, stroke(entity, context), entity, context)
        default:
            return
        }
    }

    mutating func drawPolyline(_ polyline: DwgEntity.Polyline, _ entity: DwgEntity, _ context: Context) {
        let vertices = polyline.vertices
        guard vertices.count >= 1 else { return }
        if polyline.isMesh { return }
        if polyline.is3D {
            var b = DwgPathBuilder(context.map)
            b.move3(vertices[0].point)
            for v in vertices.dropFirst() { b.line3(v.point) }
            if polyline.isClosed { b.close() }
            emitStroke(b.path, stroke(entity, context), entity, context)
            return
        }
        let map = context.map.concatenating(.ocs(polyline.extrusion))
        let widths = vertices.flatMap { [$0.startWidth, $0.endWidth] }
        let varying = widths.contains { abs($0 - (widths.first ?? 0)) > 1e-9 }
        var base = stroke(entity, context)
        if !varying {
            let width = polyline.constantWidth > 0 ? polyline.constantWidth : (widths.first ?? 0)
            if width > 0 { base.units = width * map.scale }
            var b = DwgPathBuilder(map, elevation: polyline.elevation)
            b.polyline(vertices, closed: polyline.isClosed)
            emitStroke(b.path, base, entity, context)
            return
        }
        // Widths that change: each straight segment a quadrilateral, each arc a line of its mean width.
        let count = polyline.isClosed ? vertices.count : vertices.count - 1
        for i in 0..<max(count, 0) {
            let a = vertices[i], b = vertices[(i + 1) % vertices.count]
            let p = a.point.xy, q = b.point.xy
            if abs(a.bulge) > 1e-9 {
                var builder = DwgPathBuilder(map, elevation: polyline.elevation)
                builder.move(p)
                builder.bulge(from: p, to: q, bulge: a.bulge)
                var s = base
                s.units = (a.startWidth + a.endWidth) / 2 * map.scale
                emitStroke(builder.path, s, entity, context)
                continue
            }
            let dx = q.x - p.x, dy = q.y - p.y, length = (dx * dx + dy * dy).squareRoot()
            guard length > 0 else { continue }
            let nx = -dy / length, ny = dx / length
            let w0 = a.startWidth / 2, w1 = a.endWidth / 2
            var builder = DwgPathBuilder(map, elevation: polyline.elevation)
            builder.move(DwgPoint2(x: p.x + nx * w0, y: p.y + ny * w0))
            builder.line(DwgPoint2(x: q.x + nx * w1, y: q.y + ny * w1))
            builder.line(DwgPoint2(x: q.x - nx * w1, y: q.y - ny * w1))
            builder.line(DwgPoint2(x: p.x - nx * w0, y: p.y - ny * w0))
            builder.close()
            if w0 + w1 > 0 {
                emitFill(builder.path, base.paint, entity, context)
            } else {
                var line = DwgPathBuilder(map, elevation: polyline.elevation)
                line.move(p); line.line(q)
                emitStroke(line.path, base, entity, context)
            }
        }
    }

    mutating func drawLeader(_ leader: DwgEntity.Leader, _ entity: DwgEntity, _ context: Context) {
        guard leader.vertices.count >= 2 else { return }
        var points = leader.vertices
        if leader.pathType == 1, points.count >= 3 { points = DwgSpline.throughFitPoints(points, closed: false) }
        var b = DwgPathBuilder(context.map)
        b.move3(points[0])
        for p in points.dropFirst() { b.line3(p) }
        let s = stroke(entity, context)
        emitStroke(b.path, s, entity, context)
        guard leader.hasArrowhead else { return }
        let tip = leader.vertices[0], next = leader.vertices[1]
        let dx = next.x - tip.x, dy = next.y - tip.y, length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return }
        let size = min(arrowSize, length)
        let ux = dx / length, uy = dy / length
        var arrow = DwgPathBuilder(context.map)
        arrow.move3(tip)
        arrow.line3(DwgPoint3(x: tip.x + ux * size - uy * size / 6, y: tip.y + uy * size + ux * size / 6, z: tip.z))
        arrow.line3(DwgPoint3(x: tip.x + ux * size + uy * size / 6, y: tip.y + uy * size - ux * size / 6, z: tip.z))
        arrow.close()
        emitFill(arrow.path, s.paint, entity, context)
    }

    mutating func drawRaster(_ raster: DwgEntity.Raster, _ entity: DwgEntity, _ context: Context) {
        // A point in pixels, from the picture's top left corner, on the drawing.
        func place(_ p: DwgPoint2) -> DwgPoint3 {
            let x = p.x + 0.5, y = raster.size.y - (p.y + 0.5)
            return DwgPoint3(x: raster.insertion.x + raster.u.x * x + raster.v.x * y,
                             y: raster.insertion.y + raster.u.y * x + raster.v.y * y,
                             z: raster.insertion.z + raster.u.z * x + raster.v.z * y)
        }
        var corners: [DwgPoint2]
        let size = raster.size
        if raster.isClipped, raster.clipBoundary.count == 2 {
            let a = raster.clipBoundary[0], c = raster.clipBoundary[1]
            corners = [a, DwgPoint2(x: c.x, y: a.y), c, DwgPoint2(x: a.x, y: c.y)]
        } else if raster.isClipped, raster.clipBoundary.count > 2 {
            corners = raster.clipBoundary
        } else {
            corners = [DwgPoint2(x: -0.5, y: -0.5), DwgPoint2(x: size.x - 0.5, y: -0.5),
                       DwgPoint2(x: size.x - 0.5, y: size.y - 0.5), DwgPoint2(x: -0.5, y: size.y - 0.5)]
        }
        var b = DwgPathBuilder(context.map)
        b.move3(place(corners[0]))
        for p in corners.dropFirst() { b.line3(place(p)) }
        b.close()
        if raster.definition == nil {
            // A wipeout: the background, over what's under it.
            emitFill(b.path, options.backgroundPaint, entity, context)
            return
        }
        if raster.displayFlags & 1 != 0, let handle = raster.definition, let path = imagePaths[handle],
           !b.path.isEmpty, !outside(b.path.bounds, context), let data = images.data(for: path) {
            // The picture's corners: its bottom left, bottom right and top left, on the sheet.
            let o = context.map.apply(place(DwgPoint2(x: -0.5, y: size.y - 0.5))).xy
            let x = context.map.apply(place(DwgPoint2(x: size.x - 0.5, y: size.y - 0.5))).xy
            let y = context.map.apply(place(DwgPoint2(x: -0.5, y: -0.5))).xy
            let m = DwgTextMatrix(a: x.x - o.x, b: x.y - o.y, c: y.x - o.x, d: y.y - o.y, tx: o.x, ty: o.y)
            if context.bounded { list.extend(b.path.bounds) }
            list.items.append(.image(DwgPicture(data: data, name: DwgImageLibrary.fileName(path), transform: m,
                                                clip: b.path), entity: context.outer ?? entity.handle))
        }
        emitStroke(b.path, stroke(entity, context), entity, context)
    }

    // MARK: Text

    /// A style's face, or a font a code names.
    func face(style: String, font: String? = nil, isFamily: Bool = false) -> DwgFonts.Face {
        let s = styles[style.uppercased()]
        if let font {
            return isFamily ? fonts.face(font: "", family: font)
                : fonts.face(font: font, family: nil, bigFont: s?.bigFont)
        }
        guard let s else {
            return fonts.face(font: "txt", family: nil)
        }
        return fonts.face(font: s.font, family: s.fontFamily, bigFont: s.bigFont)
    }

    /// A run's box on the sheet: its own box (from its descent to its capitals, along its width) mapped.
    func runBounds(_ m: DwgTextMatrix, width: Double, height: Double) -> DwgRect {
        let corners = [DwgPoint2(x: 0, y: -0.25 * height), DwgPoint2(x: width, y: -0.25 * height),
                       DwgPoint2(x: width, y: height), DwgPoint2(x: 0, y: height)].map(m.apply)
        return DwgRect(minX: corners.map(\.x).min()!, minY: corners.map(\.y).min()!,
                       maxX: corners.map(\.x).max()!, maxY: corners.map(\.y).max()!)
    }

    mutating func emitText(_ run: DwgTextRun, face: DwgFonts.Face, width: Double, capitals: Double,
                           _ entity: DwgEntity, _ context: Context) {
        guard !run.string.trimmingCharacters(in: .whitespaces).isEmpty, run.size > 0, run.size.isFinite else { return }
        let box = runBounds(run.transform, width: width, height: capitals)
        guard !outside(box, context) else { return }
        guard face.shx != nil else {
            if context.bounded { list.extend(box) }
            list.items.append(.text(run, bounds: box, entity: context.outer ?? entity.handle))
            return
        }
        // An SHX font: its strokes, as lines in the entity's colour and lineweight.
        let (strokes, shxWidth) = fonts.shxStrokes(run.string, face, size: run.size)
        var path = DwgPath()
        for stroke in strokes {
            guard let first = stroke.first else { continue }
            path.move(run.transform.apply(first))
            for p in stroke.dropFirst() { path.line(run.transform.apply(p)) }
        }
        if run.underline, shxWidth > 0 {
            path.move(run.transform.apply(DwgPoint2(x: 0, y: -0.2 * run.size)))
            path.line(run.transform.apply(DwgPoint2(x: shxWidth, y: -0.2 * run.size)))
        }
        var lines = stroke(entity, context)
        lines.dashes = nil
        if !path.isEmpty { emitStroke(path, lines, entity, context) }
        if context.bounded { list.extend(box) }
        // Its text, unseen, in a computer font stretched to the same width, for searching and selecting.
        let sans = DwgFonts.Face(family: face.family, bold: false, italic: false)
        let size = fonts.size(sans, capitals: run.size)
        let natural = fonts.width(run.string, sans, size: size)
        var hidden = run
        hidden.font = sans.family
        hidden.size = size
        hidden.invisible = true
        hidden.underline = false
        if natural > 0, shxWidth > 0 {
            let k = shxWidth / natural
            hidden.transform.a *= k
            hidden.transform.b *= k
        }
        list.items.append(.text(hidden, bounds: box, entity: context.outer ?? entity.handle))
    }

    /// The sheet matrix of a frame on the drawing (an origin and X and Y directions, mapped) and, in it, a point,
    /// a stretch along X and a slant.
    static func matrix(_ map: DwgAffine, origin: DwgPoint3, xAxis: DwgPoint3, yAxis: DwgPoint3, at: DwgPoint2,
                       stretch: Double, oblique: Double, flipX: Bool = false, flipY: Bool = false) -> DwgTextMatrix {
        let o = map.apply(origin).xy
        let x = map.vector(xAxis), y = map.vector(yAxis)
        // Frame: p -> o + x p.x + y p.y; inside it: (u, v) -> at + (stretch u + tan(oblique) v, v), flipped.
        let sx = stretch * (flipX ? -1 : 1), sy = flipY ? -1.0 : 1.0
        let shear = tan(oblique) * sy
        let a = x.x * sx, b = x.y * sx
        let c = x.x * shear + y.x * sy, d = x.y * shear + y.y * sy
        let tx = o.x + x.x * at.x + y.x * at.y, ty = o.y + x.y * at.x + y.y * at.y
        return DwgTextMatrix(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
    }

    mutating func drawText(_ text: DwgEntity.Text, _ entity: DwgEntity, _ context: Context) {
        let string = DwgTextFormat.plainText(text.string)
        guard !string.isEmpty, text.height > 0 || styles[text.style.uppercased()]?.height ?? 0 > 0 else { return }
        var height = text.height > 0 ? text.height : styles[text.style.uppercased()]!.height
        let f = face(style: text.style)
        var stretch = text.widthFactor > 0 ? text.widthFactor : 1
        var size = fonts.size(f, capitals: height)
        let natural = fonts.width(string, f, size: size)
        var width = natural * stretch
        let horizontal = text.horizontalAlignment, vertical = text.verticalAlignment
        var anchor = horizontal == 0 && vertical == 0 ? text.insertion : (text.alignmentPoint ?? text.insertion)
        var rotation = text.rotation
        var x0 = 0.0
        switch horizontal {
        case 1, 4: x0 = -width / 2
        case 2: x0 = -width
        case 3, 5:
            // Aligned and fit: between the insertion and the alignment point.
            if let end = text.alignmentPoint {
                let dx = end.x - text.insertion.x, dy = end.y - text.insertion.y
                let span = (dx * dx + dy * dy).squareRoot()
                if span > 0, natural > 0 {
                    rotation = atan2(dy, dx)
                    if horizontal == 3 {
                        let k = span / width
                        height *= k
                        size *= k
                    } else {
                        stretch = span / natural
                    }
                    width = span
                }
                anchor = text.insertion
            }
        default: break
        }
        var y0 = 0.0
        switch horizontal == 4 ? 2 : vertical {
        case 1: y0 = 0.3 * height
        case 2: y0 = -height / 2
        case 3: y0 = -height
        default: break
        }
        let map = context.map.concatenating(.ocs(text.extrusion))
        let cosine = cos(rotation), sine = sin(rotation)
        let flipX = text.generation & 2 != 0, flipY = text.generation & 4 != 0
        let m = Self.matrix(map, origin: DwgPoint3(x: anchor.x, y: anchor.y, z: text.insertion.z),
                            xAxis: DwgPoint3(x: cosine, y: sine, z: 0), yAxis: DwgPoint3(x: -sine, y: cosine, z: 0),
                            at: DwgPoint2(x: flipX ? -x0 : x0, y: flipY ? -y0 : y0), stretch: stretch,
                            oblique: text.oblique, flipX: flipX, flipY: flipY)
        let run = DwgTextRun(string: string, font: f.family, bold: f.bold, italic: f.italic, size: size, transform: m,
                             paint: paint(color(entity, context)), underline: text.string.contains("%%u"))
        emitText(run, face: f, width: natural, capitals: height, entity, context)
    }

    mutating func drawMText(_ mtext: DwgEntity.MText, _ entity: DwgEntity, _ context: Context) {
        let style = styles[mtext.style.uppercased()]
        let base = face(style: mtext.style)
        let layout = DwgMTextLayout(mtext, styleFont: { font, isFamily in
            font == nil ? base : self.face(style: mtext.style, font: font, isFamily: isFamily)
        }, fonts: fonts, string: mtext.string, widthFactor: style?.widthFactor ?? 1)
        guard !layout.pieces.isEmpty else { return }
        // Its frame: X along its direction (or turned by its rotation), Y square to it in its plane.
        let n = mtext.extrusion
        let nl = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
        let normal = nl > 0 ? DwgPoint3(x: n.x / nl, y: n.y / nl, z: n.z / nl) : .zAxis
        var xAxis = mtext.direction
        var xl = (xAxis.x * xAxis.x + xAxis.y * xAxis.y + xAxis.z * xAxis.z).squareRoot()
        if xl < 1e-12 {
            let ocs = DwgAffine.ocs(normal)
            xAxis = ocs.vector(DwgPoint3(x: cos(mtext.rotation), y: sin(mtext.rotation), z: 0))
            xl = 1
        }
        xAxis = DwgPoint3(x: xAxis.x / xl, y: xAxis.y / xl, z: xAxis.z / xl)
        let yAxis = DwgPoint3(x: normal.y * xAxis.z - normal.z * xAxis.y, y: normal.z * xAxis.x - normal.x * xAxis.z,
                              z: normal.x * xAxis.y - normal.y * xAxis.x)
        let defaultPaint = paint(color(entity, context))
        // A background mask behind it, where it has one.
        if mtext.backgroundFlags & 3 != 0 {
            let minX = layout.pieces.map(\.x).min()!, maxX = layout.pieces.map { $0.x + $0.width }.max()!
            let minY = layout.pieces.map(\.baseline).min()! - 0.3 * mtext.height
            let maxY = layout.pieces.map { $0.baseline + $0.run.height }.max()!
            let margin = (max(mtext.backgroundScale, 1) - 1) * mtext.height
            let left = mtext.width > 0 && mtext.attachment % 3 == 1 ? min(minX, 0) : minX
            let frame = DwgAffine(x: xAxis, y: yAxis, z: normal, t: mtext.insertion)
            var b = DwgPathBuilder(context.map.concatenating(frame))
            b.move(DwgPoint2(x: left - margin, y: minY - margin))
            b.line(DwgPoint2(x: maxX + margin, y: minY - margin))
            b.line(DwgPoint2(x: maxX + margin, y: maxY + margin))
            b.line(DwgPoint2(x: left - margin, y: maxY + margin))
            b.close()
            let fill = mtext.backgroundFlags & 2 != 0 ? options.backgroundPaint
                : mtext.backgroundColor.map(paint) ?? options.backgroundPaint
            emitFill(b.path, fill, entity, context)
        }
        for piece in layout.pieces {
            let m = Self.matrix(context.map, origin: mtext.insertion, xAxis: xAxis, yAxis: yAxis,
                                at: DwgPoint2(x: piece.x, y: piece.baseline), stretch: piece.run.widthFactor,
                                oblique: piece.run.oblique)
            let text = piece.run.text.replacingOccurrences(of: "\u{00A0}", with: " ")
            let run = DwgTextRun(string: text, font: piece.face.family, bold: piece.face.bold,
                                 italic: piece.face.italic, size: piece.size, transform: m,
                                 paint: piece.run.color.map { c in
                                     c.isByLayer || c.isByBlock ? defaultPaint : paint(c) } ?? defaultPaint,
                                 underline: piece.run.underline)
            emitText(run, face: piece.face, width: piece.width / max(piece.run.widthFactor, 1e-9),
                     capitals: piece.run.height, entity, context)
        }
    }
}
