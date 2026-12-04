import Foundation

/// Entities from DXF records.
enum DxfEntities {
    static let degrees = Double.pi / 180

    /// The entity a record is, with its common properties.
    static func entity(_ record: DxfRecord) -> DwgEntity {
        let common = record.common
        var color = DwgColor(index: Int16(clamping: common.int(62) ?? 256))
        if let rgb = common.int(420) { color.rgb = UInt32(truncatingIfNeeded: rgb) & 0xFF_FFFF }
        color.name = common.string(430)
        return DwgEntity(
            type: record.type,
            handle: record.handle,
            owner: record.owner,
            layer: common.string(8) ?? "0",
            linetype: common.string(6) ?? "BYLAYER",
            color: color,
            lineweight: DwgLineweight(rawValue: Int16(clamping: common.int(370) ?? -1)),
            linetypeScale: common.double(48) ?? 1,
            isVisible: (common.int(60) ?? 0) == 0,
            isInPaperSpace: (common.int(67) ?? 0) == 1,
            transparency: common.int(440).map { Int32(truncatingIfNeeded: $0) },
            extendedData: record.extendedData,
            graphics: graphics(common),
            kind: kind(record.type, record.body)
        )
    }

    /// Proxy graphics, from the common groups: their chunks (310), after their size (92, or 160 from 2010).
    static func graphics(_ common: DxfRecord) -> [UInt8]? {
        guard let i = common.groups.firstIndex(where: { $0.code == 92 || $0.code == 160 }) else { return nil }
        var bytes: [UInt8] = []
        for group in common.groups[(i + 1)...] {
            guard group.code == 310, case .bytes(let chunk) = group.value else { break }
            bytes += chunk
        }
        return bytes.isEmpty ? nil : bytes
    }

    /// The entity a record is, with the records that belong to it: an INSERT's attributes, or a POLYLINE's
    /// vertices.
    static func entity(_ record: DxfRecord, children: [DxfRecord]) -> DwgEntity {
        var entity = Self.entity(record)
        switch entity.kind {
        case .insert(var insert):
            insert.attributes = children.filter { $0.type == "ATTRIB" }.map { Self.entity($0) }
            entity.kind = .insert(insert)
        case .polyline(var polyline) where polyline.isHeavy:
            for child in children where child.type == "VERTEX" {
                if var point = vertex(child) {
                    if !polyline.is3D, !polyline.isMesh { point.point.z = polyline.elevation }
                    polyline.vertices.append(point)
                }
            }
            // A polyline's default widths are its vertices' where they give none.
            let start = record.body.double(40) ?? 0, end = record.body.double(41) ?? 0
            if start != 0 || end != 0 {
                for index in polyline.vertices.indices where polyline.vertices[index].startWidth == 0
                    && polyline.vertices[index].endWidth == 0 {
                    polyline.vertices[index].startWidth = start
                    polyline.vertices[index].endWidth = end
                }
            }
            entity.kind = .polyline(polyline)
        default:
            break
        }
        return entity
    }

    static func kind(_ type: String, _ r: DxfRecord) -> DwgEntity.Kind {
        let extrusion = r.point(210) ?? .zAxis
        let thickness = r.double(39) ?? 0
        switch type {
        case "LINE":
            return .line(.init(start: r.point(10) ?? .zero, end: r.point(11) ?? .zero, thickness: thickness,
                               extrusion: extrusion))
        case "RAY", "XLINE":
            return .ray(.init(start: r.point(10) ?? .zero, direction: r.point(11) ?? DwgPoint3(x: 1, y: 0, z: 0),
                              isInfinite: type == "XLINE"))
        case "POINT":
            return .point(.init(location: r.point(10) ?? .zero, thickness: thickness, extrusion: extrusion))
        case "CIRCLE":
            return .circle(.init(center: r.point(10) ?? .zero, radius: r.double(40) ?? 0, thickness: thickness,
                                 extrusion: extrusion))
        case "ARC":
            return .arc(.init(center: r.point(10) ?? .zero, radius: r.double(40) ?? 0,
                              startAngle: (r.double(50) ?? 0) * degrees, endAngle: (r.double(51) ?? 360) * degrees,
                              thickness: thickness, extrusion: extrusion))
        case "ELLIPSE":
            return .ellipse(.init(center: r.point(10) ?? .zero, majorAxis: r.point(11) ?? DwgPoint3(x: 1, y: 0, z: 0),
                                  ratio: r.double(40) ?? 1, startParameter: r.double(41) ?? 0,
                                  endParameter: r.double(42) ?? 2 * .pi, extrusion: extrusion))
        case "SPLINE":
            return .spline(spline(r, extrusion: extrusion))
        case "LWPOLYLINE":
            return .polyline(lightweightPolyline(r, extrusion: extrusion))
        case "POLYLINE":
            // Its vertices are the VERTEX records after it; the section reader adds them.
            let base = r.point(10) ?? .zero
            return .polyline(.init(flags: r.int(70) ?? 0, vertices: [], constantWidth: 0, elevation: base.z,
                                   thickness: thickness, extrusion: extrusion, isHeavy: true))
        case "SOLID", "TRACE", "3DFACE":
            var corners = [r.point(10) ?? .zero, r.point(11) ?? .zero, r.point(12) ?? .zero]
            corners.append(r.point(13) ?? corners[2])
            return .solid(.init(corners: corners, thickness: thickness, extrusion: extrusion,
                                invisibleEdges: type == "3DFACE" ? r.int(70) ?? 0 : 0))
        case "TEXT":
            return .text(text(r, verticalCode: 73))
        case "ATTRIB":
            let attribute = r.subclass("AcDbAttribute") ?? r
            return .attribute(.init(tag: attribute.string(2) ?? "", text: text(r, verticalCode: 74),
                                    flags: attribute.int(70) ?? 0))
        case "ATTDEF":
            let definition = r.subclass("AcDbAttributeDefinition") ?? r
            return .attributeDefinition(.init(tag: definition.string(2) ?? "", prompt: definition.string(3) ?? "",
                                              text: text(r, verticalCode: 74), flags: definition.int(70) ?? 0))
        case "MTEXT":
            return .mtext(mtext(r, extrusion: extrusion))
        case "INSERT", "MINSERT":
            return .insert(.init(blockName: r.string(2) ?? "", insertion: r.point(10) ?? .zero,
                                 scale: DwgPoint3(x: r.double(41) ?? 1, y: r.double(42) ?? 1, z: r.double(43) ?? 1),
                                 rotation: (r.double(50) ?? 0) * degrees, columns: max(1, r.int(70) ?? 1),
                                 rows: max(1, r.int(71) ?? 1), columnSpacing: r.double(44) ?? 0,
                                 rowSpacing: r.double(45) ?? 0, attributes: [], extrusion: extrusion))
        case "DIMENSION":
            return .dimension(dimension(r, extrusion: extrusion))
        case "LEADER":
            let vertices = r.groups.indices.filter { r.groups[$0].code == 10 }
                .compactMap { DxfRecord.point(in: r.groups, at: $0) }
            return .leader(.init(vertices: vertices, style: r.string(3) ?? "STANDARD",
                                 hasArrowhead: (r.int(71) ?? 1) != 0, pathType: r.int(72) ?? 0,
                                 annotation: r.handle(340), extrusion: extrusion))
        case "HATCH":
            return .hatch(hatch(r, extrusion: extrusion))
        case "IMAGE", "WIPEOUT":
            return .raster(raster(r, isImage: type == "IMAGE"))
        case "VIEWPORT":
            return .viewport(viewport(r))
        default:
            return .other(r.groups)
        }
    }

    static func text(_ record: DxfRecord, verticalCode: Int) -> DwgEntity.Text {
        // An attribute's own subclass, and from 2018 its embedded MTEXT (after a 101), reuse codes of the text's
        // (71, 72, 11): the text's are those before them.
        var r = record
        if let end = record.groups.firstIndex(where: {
            $0.code == 101 || $0.code == 100 && ["AcDbAttribute", "AcDbAttributeDefinition"].contains($0.value.string)
        }) {
            r.groups = Array(record.groups[..<end])
        }
        let horizontal = r.int(72) ?? 0
        let vertical = record.int(verticalCode) ?? 0
        return DwgEntity.Text(
            string: r.string(1) ?? "",
            insertion: r.point(10) ?? .zero,
            alignmentPoint: horizontal == 0 && vertical == 0 ? nil : r.point(11),
            height: r.double(40) ?? 0,
            rotation: (r.double(50) ?? 0) * degrees,
            widthFactor: r.double(41) ?? 1,
            oblique: (r.double(51) ?? 0) * degrees,
            style: r.string(7) ?? "STANDARD",
            generation: r.int(71) ?? 0,
            horizontalAlignment: horizontal,
            verticalAlignment: vertical,
            thickness: r.double(39) ?? 0,
            extrusion: r.point(210) ?? .zAxis
        )
    }

    static func mtext(_ r: DxfRecord, extrusion: DwgPoint3) -> DwgEntity.MText {
        // The text is in 250-character pieces: 3s, then a last 1.
        let string = r.groups.filter { $0.code == 3 || $0.code == 1 }.compactMap { $0.value.string }.joined()
        let direction = r.point(11)
        var rotation = r.double(50) ?? 0
        if let direction, direction.x != 0 || direction.y != 0 { rotation = atan2(direction.y, direction.x) }
        var background: DwgColor?
        if let index = r.int(63) {
            background = DwgColor(index: Int16(clamping: index))
            if let rgb = r.int(421) { background?.rgb = UInt32(truncatingIfNeeded: rgb) & 0xFF_FFFF }
        }
        return DwgEntity.MText(
            string: string, insertion: r.point(10) ?? .zero, height: r.double(40) ?? 0, width: r.double(41) ?? 0,
            attachment: r.int(71) ?? 1, drawingDirection: r.int(72) ?? 1,
            direction: direction ?? DwgPoint3(x: cos(rotation), y: sin(rotation), z: 0), rotation: rotation,
            style: r.string(7) ?? "STANDARD", lineSpacingStyle: r.int(73) ?? 1,
            lineSpacingFactor: r.double(44) ?? 1, backgroundFlags: r.int(90) ?? 0, backgroundColor: background,
            backgroundScale: r.double(45) ?? 1.5, extrusion: extrusion)
    }

    static func spline(_ r: DxfRecord, extrusion: DwgPoint3) -> DwgEntity.Spline {
        var knots = [Double](), weights = [Double]()
        var control = [DwgPoint3](), fit = [DwgPoint3]()
        var startTangent: DwgPoint3?, endTangent: DwgPoint3?
        for (index, group) in r.groups.enumerated() {
            switch group.code {
            case 40: knots.append(group.value.double ?? 0)
            case 41: weights.append(group.value.double ?? 1)
            case 10: if let point = DxfRecord.point(in: r.groups, at: index) { control.append(point) }
            case 11: if let point = DxfRecord.point(in: r.groups, at: index) { fit.append(point) }
            case 12: startTangent = DxfRecord.point(in: r.groups, at: index)
            case 13: endTangent = DxfRecord.point(in: r.groups, at: index)
            default: break
            }
        }
        return DwgEntity.Spline(flags: r.int(70) ?? 0, degree: r.int(71) ?? 3, knots: knots, controlPoints: control,
                                weights: weights, fitPoints: fit, startTangent: startTangent, endTangent: endTangent,
                                extrusion: extrusion)
    }

    static func lightweightPolyline(_ r: DxfRecord, extrusion: DwgPoint3) -> DwgEntity.Polyline {
        let elevation = r.double(38) ?? 0
        var vertices = [DwgEntity.Polyline.Vertex]()
        var cursor = DxfCursor(r.groups)
        while let code = cursor.code {
            switch code {
            case 10:
                let point = cursor.point2(10) ?? .zero
                vertices.append(.init(point: DwgPoint3(x: point.x, y: point.y, z: elevation)))
            case 40 where !vertices.isEmpty: vertices[vertices.count - 1].startWidth = cursor.double(40) ?? 0
            case 41 where !vertices.isEmpty: vertices[vertices.count - 1].endWidth = cursor.double(41) ?? 0
            case 42 where !vertices.isEmpty: vertices[vertices.count - 1].bulge = cursor.double(42) ?? 0
            default: cursor.skip()
            }
        }
        return DwgEntity.Polyline(flags: r.int(70) ?? 0, vertices: vertices, constantWidth: r.double(43) ?? 0,
                                  elevation: elevation, thickness: r.double(39) ?? 0, extrusion: extrusion,
                                  isHeavy: false)
    }

    /// A POLYLINE's vertex, from its VERTEX record; nil for those that aren't on the path (a spline's frame, a
    /// polyface's faces).
    static func vertex(_ record: DxfRecord) -> DwgEntity.Polyline.Vertex? {
        let r = record.body
        let flags = r.int(70) ?? 0
        if flags & 16 != 0 { return nil }
        if flags & 128 != 0 && flags & 64 == 0 { return nil }
        return .init(point: r.point(10) ?? .zero, bulge: r.double(42) ?? 0, startWidth: r.double(40) ?? 0,
                     endWidth: r.double(41) ?? 0)
    }

    static func dimension(_ r: DxfRecord, extrusion: DwgPoint3) -> DwgEntity.Dimension {
        let flags = r.int(70) ?? 0
        var points = [Int: DwgPoint3]()
        for code in [10, 11, 12, 13, 14, 15, 16] { if let point = r.point(code) { points[code] = point } }
        return DwgEntity.Dimension(
            dimensionType: flags & 0x0F, flags: flags, blockName: r.string(2) ?? "", style: r.string(3) ?? "STANDARD",
            text: r.string(1) ?? "", measurement: r.double(42), textPosition: points[11] ?? .zero,
            textRotation: (r.double(53) ?? 0) * degrees, points: points, rotation: (r.double(50) ?? 0) * degrees,
            extrusion: extrusion)
    }

    static func hatch(_ r: DxfRecord, extrusion: DwgPoint3) -> DwgEntity.Hatch {
        var hatch = DwgEntity.Hatch(
            patternName: r.string(2) ?? "", isSolid: (r.int(70) ?? 0) == 1, isAssociative: (r.int(71) ?? 0) == 1,
            elevation: r.point(10)?.z ?? 0, paths: [], style: 0, patternType: 1, patternAngle: 0, patternScale: 1,
            isDouble: false, patternLines: [], isGradient: false, gradientName: "", gradientColors: [],
            extrusion: extrusion)
        var cursor = DxfCursor(r.groups)
        guard cursor.seek(91) else { return hatch }
        let pathCount = cursor.int(91) ?? 0
        for _ in 0..<max(0, min(pathCount, 100_000)) {
            guard cursor.seek(92), let flags = cursor.int(92) else { break }
            var path = DwgEntity.Hatch.Path(flags: flags, vertices: [], isClosed: true, edges: [], sources: [])
            if flags & 2 != 0 {
                let hasBulge = (cursor.int(72) ?? 0) != 0
                path.isClosed = (cursor.int(73) ?? 1) != 0
                let count = cursor.int(93) ?? 0
                for _ in 0..<max(0, count) {
                    guard let point = cursor.point2(10) else { break }
                    let bulge = hasBulge ? cursor.double(42) ?? 0 : 0
                    path.vertices.append(.init(point: DwgPoint3(x: point.x, y: point.y, z: 0), bulge: bulge))
                }
            } else {
                let count = cursor.int(93) ?? 0
                for _ in 0..<max(0, count) {
                    guard let type = cursor.int(72), let edge = hatchEdge(type, &cursor) else { break }
                    path.edges.append(edge)
                }
            }
            if let sources = cursor.int(97) {
                for _ in 0..<max(0, sources) {
                    guard let handle = cursor.take(330)?.handle else { break }
                    path.sources.append(handle)
                }
            }
            hatch.paths.append(path)
        }
        // After the paths: style, pattern and its lines, then seeds and gradient.
        while let code = cursor.code {
            switch code {
            case 75: hatch.style = cursor.int(75) ?? 0
            case 76: hatch.patternType = cursor.int(76) ?? 1
            case 52: hatch.patternAngle = (cursor.double(52) ?? 0) * degrees
            case 41: hatch.patternScale = cursor.double(41) ?? 1
            case 77: hatch.isDouble = (cursor.int(77) ?? 0) != 0
            case 78:
                let count = cursor.int(78) ?? 0
                for _ in 0..<max(0, count) {
                    guard let angle = cursor.double(53) else { break }
                    let base = DwgPoint2(x: cursor.double(43) ?? 0, y: cursor.double(44) ?? 0)
                    let offset = DwgPoint2(x: cursor.double(45) ?? 0, y: cursor.double(46) ?? 0)
                    let dashCount = cursor.int(79) ?? 0
                    var dashes = [Double]()
                    for _ in 0..<max(0, dashCount) {
                        guard let dash = cursor.double(49) else { break }
                        dashes.append(dash)
                    }
                    hatch.patternLines.append(.init(angle: angle * degrees, base: base, offset: offset, dashes: dashes))
                }
            case 450: hatch.isGradient = (cursor.int(450) ?? 0) != 0
            case 470: hatch.gradientName = cursor.take(470)?.string ?? ""
            case 63:
                var color = DwgColor(index: Int16(clamping: cursor.int(63) ?? 0))
                if let rgb = cursor.int(421) { color.rgb = UInt32(truncatingIfNeeded: rgb) & 0xFF_FFFF }
                hatch.gradientColors.append(color)
            case 421:
                hatch.gradientColors.append(DwgColor(index: 0, rgb: UInt32(truncatingIfNeeded: cursor.int(421) ?? 0) & 0xFF_FFFF))
            default: cursor.skip()
            }
        }
        if !hatch.isGradient { hatch.gradientColors = [] }
        return hatch
    }

    static func hatchEdge(_ type: Int, _ cursor: inout DxfCursor) -> DwgEntity.Hatch.Edge? {
        switch type {
        case 1:
            return .line(start: cursor.point2(10) ?? .zero, end: cursor.point2(11) ?? .zero)
        case 2:
            let center = cursor.point2(10) ?? .zero
            let radius = cursor.double(40) ?? 0
            let start = (cursor.double(50) ?? 0) * degrees
            let end = (cursor.double(51) ?? 360) * degrees
            return .arc(center: center, radius: radius, startAngle: start, endAngle: end,
                        isCounterclockwise: (cursor.int(73) ?? 1) != 0)
        case 3:
            let center = cursor.point2(10) ?? .zero
            let major = cursor.point2(11) ?? DwgPoint2(x: 1, y: 0)
            let ratio = cursor.double(40) ?? 1
            let start = (cursor.double(50) ?? 0) * degrees
            let end = (cursor.double(51) ?? 360) * degrees
            return .ellipse(center: center, majorAxis: major, ratio: ratio, startAngle: start, endAngle: end,
                            isCounterclockwise: (cursor.int(73) ?? 1) != 0)
        case 4:
            let degree = cursor.int(94) ?? 3
            let rational = (cursor.int(73) ?? 0) != 0
            _ = cursor.int(74)
            let knotCount = cursor.int(95) ?? 0
            let controlCount = cursor.int(96) ?? 0
            var knots = [Double](), control = [DwgPoint2](), weights = [Double](), fit = [DwgPoint2]()
            for _ in 0..<max(0, knotCount) {
                guard let knot = cursor.double(40) else { break }
                knots.append(knot)
            }
            for _ in 0..<max(0, controlCount) {
                guard let point = cursor.point2(10) else { break }
                control.append(point)
                if rational || cursor.code == 42 { weights.append(cursor.double(42) ?? 1) }
            }
            if let fitCount = cursor.int(97) {
                for _ in 0..<max(0, fitCount) {
                    guard let point = cursor.point2(11) else { break }
                    fit.append(point)
                }
                _ = cursor.point2(12)
                _ = cursor.point2(13)
            }
            return .spline(degree: degree, knots: knots, controlPoints: control, weights: weights, fitPoints: fit)
        default:
            return nil
        }
    }

    static func raster(_ r: DxfRecord, isImage: Bool) -> DwgEntity.Raster {
        var clip = [DwgPoint2]()
        for (index, group) in r.groups.enumerated() where group.code == 14 {
            if let point = DxfRecord.point(in: r.groups, at: index) { clip.append(point.xy) }
        }
        let size = r.point(13) ?? .zero
        return DwgEntity.Raster(
            definition: isImage ? r.handle(340) : nil, insertion: r.point(10) ?? .zero,
            u: r.point(11) ?? DwgPoint3(x: 1, y: 0, z: 0), v: r.point(12) ?? DwgPoint3(x: 0, y: 1, z: 0),
            size: size.xy, displayFlags: r.int(70) ?? 0, isClipped: (r.int(280) ?? 0) != 0, clipBoundary: clip,
            isClipInverted: r.bool(290) ?? false, brightness: r.int(281) ?? 50, contrast: r.int(282) ?? 50,
            fade: r.int(283) ?? 0)
    }

    static func viewport(_ r: DxfRecord) -> DwgEntity.Viewport {
        DwgEntity.Viewport(
            center: r.point(10) ?? .zero, width: r.double(40) ?? 0, height: r.double(41) ?? 0, id: r.int(69) ?? 0,
            status: r.int(68) ?? 0, viewCenter: (r.point(12) ?? .zero).xy, viewHeight: r.double(45) ?? 0,
            viewTarget: r.point(17) ?? .zero, viewDirection: r.point(16) ?? .zAxis,
            twist: (r.double(51) ?? 0) * degrees, flags: r.int(90) ?? 0,
            frozenLayers: r.all(331).compactMap(\.handle), clipBoundary: r.handle(340),
            styleSheet: r.string(1) ?? "")
    }
}
