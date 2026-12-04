import Foundation

/// Puts a drawing together from its records, DXF's or those a DWG's objects are read into: its classes, table
/// entries, blocks, entities and layouts.
struct DwgDrawingBuilder {
    var drawing: DwgDrawing
    /// Entities not in a block's definition (DXF's ENTITIES section), placed in their blocks when all's read.
    var looseEntities: [DwgEntity] = []
    var blockRecords: [(name: String, handle: UInt64, layout: UInt64?)] = []
    var layoutRecords: [DxfRecord] = []

    init(format: DrawingFormat) {
        drawing = DwgDrawing(format: format)
    }

    // MARK: Classes and objects

    mutating func readClass(_ record: DxfRecord) {
        guard record.type == "CLASS" else { return }
        drawing.classes.append(DwgClass(
            dxfName: record.string(1) ?? "", className: record.string(2) ?? "", application: record.string(3) ?? "",
            proxyFlags: record.int(90) ?? 0, instanceCount: record.int(91) ?? 0, isEntity: (record.int(281) ?? 0) != 0))
    }

    mutating func readObject(_ record: DxfRecord) {
        let kind: DwgObject.Kind
        switch record.type {
        case "DICTIONARY", "ACDBDICTIONARYWDFLT":
            var entries = [String: UInt64]()
            var name: String?
            for group in record.groups {
                if group.code == 3 { name = group.value.string }
                if group.code == 350 || group.code == 360, let key = name {
                    entries[key] = group.value.handle
                    name = nil
                }
            }
            kind = .dictionary(entries)
        case "IMAGEDEF":
            kind = .imageDefinition(path: record.string(1) ?? "", size: (record.point(10) ?? .zero).xy)
        case "XRECORD":
            kind = .xrecord((record.subclass("AcDbXrecord") ?? record).groups.filter { $0.code != 280 || false })
        case "LAYOUT":
            layoutRecords.append(record)
            kind = .other
        default:
            kind = .other
        }
        let object = DwgObject(type: record.type, handle: record.handle, owner: record.owner, kind: kind)
        if object.handle != 0 { drawing.objects[object.handle] = object }
    }

    mutating func readTableEntry(_ table: String, _ r: DxfRecord) {
        switch table {
        case "LAYER":
            let index = r.int(62) ?? 7
            var color = DwgColor(index: Int16(clamping: abs(index)))
            if let rgb = r.int(420) { color.rgb = UInt32(truncatingIfNeeded: rgb) & 0xFF_FFFF }
            color.name = r.string(430)
            let transparency = r.extendedData["AcCmTransparency"]?.first { $0.code == 1071 }?.value.integer
            drawing.layers.append(DwgLayer(
                name: r.string(2) ?? "", handle: r.handle, color: color, linetype: r.string(6) ?? "CONTINUOUS",
                lineweight: DwgLineweight(rawValue: Int16(clamping: r.int(370) ?? -3)), isOn: index >= 0,
                flags: r.int(70) ?? 0, isPlotted: r.bool(290) ?? true,
                transparency: transparency.map { Int32(truncatingIfNeeded: $0) }))
        case "LTYPE":
            var elements = [DwgLinetype.Element]()
            var cursor = DxfCursor(r.groups)
            if cursor.seek(49) {
                while let code = cursor.code {
                    switch code {
                    case 49:
                        elements.append(.init(length: cursor.double(49) ?? 0, flags: 0, shape: 0, style: nil,
                                              text: nil, scale: 1, rotation: 0, offset: .zero))
                    case 74 where !elements.isEmpty: elements[elements.count - 1].flags = cursor.int(74) ?? 0
                    case 75 where !elements.isEmpty: elements[elements.count - 1].shape = cursor.int(75) ?? 0
                    case 340 where !elements.isEmpty: elements[elements.count - 1].style = cursor.take(340)?.handle
                    case 46 where !elements.isEmpty: elements[elements.count - 1].scale = cursor.double(46) ?? 1
                    case 50 where !elements.isEmpty:
                        elements[elements.count - 1].rotation = (cursor.double(50) ?? 0) * DxfEntities.degrees
                    case 44 where !elements.isEmpty: elements[elements.count - 1].offset.x = cursor.double(44) ?? 0
                    case 45 where !elements.isEmpty: elements[elements.count - 1].offset.y = cursor.double(45) ?? 0
                    case 9 where !elements.isEmpty: elements[elements.count - 1].text = cursor.take(9)?.string
                    default: cursor.skip()
                    }
                }
            }
            drawing.linetypes.append(DwgLinetype(
                name: r.string(2) ?? "", handle: r.handle, description: r.string(3) ?? "",
                patternLength: r.double(40) ?? 0, elements: elements))
        case "STYLE":
            let family = r.extendedData["ACAD"]?.first { $0.code == 1000 }?.value.string
            drawing.textStyles.append(DwgTextStyle(
                name: r.string(2) ?? "", handle: r.handle, font: r.string(3) ?? "", bigFont: r.string(4) ?? "",
                fontFamily: family.flatMap { $0.isEmpty ? nil : $0 }, height: r.double(40) ?? 0,
                widthFactor: r.double(41) ?? 1, oblique: (r.double(50) ?? 0) * DxfEntities.degrees,
                flags: r.int(70) ?? 0, generation: r.int(71) ?? 0, lastHeight: r.double(42) ?? 0))
        case "DIMSTYLE":
            var values = [Int: DwgValue]()
            for group in r.groups where ![0, 2, 5, 100, 105, 330].contains(group.code) { values[group.code] = group.value }
            drawing.dimensionStyles.append(DwgDimensionStyle(name: r.string(2) ?? "", handle: r.handle, groups: values))
        case "BLOCK_RECORD":
            blockRecords.append((r.string(2) ?? "", r.handle, r.handle(340)))
        default:
            break
        }
    }

    // MARK: Putting it together

    mutating func finish() -> DwgDrawing {
        // Blocks' records: R2000 and later name each block's record; their layouts come from it.
        for index in drawing.blocks.indices {
            if let record = blockRecords.first(where: { $0.handle == drawing.blocks[index].recordHandle }) {
                drawing.blocks[index].layout = record.layout
            }
        }
        // Model and paper space, as blocks, if the file has none (R12).
        for name in ["*Model_Space", "*Paper_Space"] where drawing.block(named: name) == nil {
            let record = blockRecords.first { $0.name.uppercased() == name.uppercased() }
            drawing.blocks.append(DwgBlock(name: name, recordHandle: record?.handle ?? 0, handle: 0, basePoint: .zero,
                                           flags: 0, xrefPath: "", description: "", layout: record?.layout,
                                           entities: []))
        }
        // The ENTITIES section's entities into their blocks: by owner, else by whether they're in paper space.
        var blockIndex = [UInt64: Int]()
        for (index, block) in drawing.blocks.enumerated() where block.recordHandle != 0 {
            blockIndex[block.recordHandle] = index
        }
        let model = drawing.blocks.firstIndex { $0.isModelSpace }!
        let paper = drawing.blocks.firstIndex { $0.name.uppercased() == "*PAPER_SPACE" }!
        for entity in looseEntities {
            let index = blockIndex[entity.owner] ?? (entity.isInPaperSpace ? paper : model)
            drawing.blocks[index].entities.append(entity)
        }
        looseEntities = []
        readLayouts()
        return drawing
    }

    mutating func readLayouts() {
        for record in layoutRecords {
            let layout = record.subclass("AcDbLayout") ?? record
            let plot = record.subclass("AcDbPlotSettings") ?? record
            let blockRecord = layout.handle(330)
            var settings = DwgPlotSettings()
            settings.pageSetupName = plot.string(1) ?? ""
            settings.printer = plot.string(2) ?? ""
            settings.paperName = plot.string(4) ?? ""
            settings.margins = (plot.double(40) ?? 0, plot.double(41) ?? 0, plot.double(42) ?? 0, plot.double(43) ?? 0)
            settings.paperWidth = plot.double(44) ?? 0
            settings.paperHeight = plot.double(45) ?? 0
            settings.plotOrigin = DwgPoint2(x: plot.double(46) ?? 0, y: plot.double(47) ?? 0)
            settings.windowMin = DwgPoint2(x: plot.double(48) ?? 0, y: plot.double(49) ?? 0)
            settings.windowMax = DwgPoint2(x: plot.double(140) ?? 0, y: plot.double(141) ?? 0)
            settings.scaleNumerator = plot.double(142) ?? 1
            settings.scaleDenominator = plot.double(143) ?? 1
            settings.flags = plot.int(70) ?? 0
            settings.paperUnits = plot.int(72) ?? 1
            settings.rotation = plot.int(73) ?? 0
            settings.plotType = plot.int(74) ?? 5
            settings.styleSheet = plot.string(7) ?? ""
            let blockName = drawing.blocks.first { $0.recordHandle == blockRecord && blockRecord != nil }?.name ?? ""
            drawing.layouts.append(DwgLayout(
                name: layout.string(1) ?? "", handle: record.handle, tabOrder: layout.int(71) ?? 0,
                blockRecord: blockRecord, blockName: blockName, plot: settings,
                limits: ((layout.point(10) ?? .zero).xy, (layout.point(11) ?? .zero).xy),
                extents: (layout.point(14) ?? .zero, layout.point(15) ?? .zero),
                insertionBase: layout.point(12) ?? .zero))
        }
        if drawing.layouts.isEmpty {
            // R12: Model, and the one paper space if anything's in it.
            let header = drawing.header
            drawing.layouts.append(DwgLayout(
                name: "Model", handle: 0, tabOrder: 0, blockRecord: nil, blockName: "*Model_Space",
                plot: DwgPlotSettings(),
                limits: ((header.point("$LIMMIN") ?? .zero).xy, (header.point("$LIMMAX") ?? .zero).xy),
                extents: (header.point("$EXTMIN") ?? .zero, header.point("$EXTMAX") ?? .zero),
                insertionBase: header.point("$INSBASE") ?? .zero))
            if let paper = drawing.block(named: "*Paper_Space"), !paper.entities.isEmpty {
                drawing.layouts.append(DwgLayout(
                    name: "Layout1", handle: 0, tabOrder: 1, blockRecord: nil, blockName: "*Paper_Space",
                    plot: DwgPlotSettings(),
                    limits: ((header.point("$PLIMMIN") ?? .zero).xy, (header.point("$PLIMMAX") ?? .zero).xy),
                    extents: (header.point("$PEXTMIN") ?? .zero, header.point("$PEXTMAX") ?? .zero),
                    insertionBase: header.point("$PINSBASE") ?? .zero))
            }
        }
        drawing.layouts.sort { ($0.isModel ? -1 : $0.tabOrder, $0.name) < ($1.isModel ? -1 : $1.tabOrder, $1.name) }
    }}
