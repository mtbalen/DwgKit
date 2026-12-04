import Foundation

/// Reads a DWG, R13 to R2000 (2004 and later from Phase 3), into a `DwgDrawing`: the same model, read the same way,
/// as its DXF would be. Each object is read into the groups DXF writes for it, and those are read as DXF's are.
public enum DwgReader {
    public static func read(contentsOf url: URL) throws -> DwgDrawing {
        var drawing = try read(Data(contentsOf: url, options: .mappedIfSafe))
        drawing.fileName = url.lastPathComponent
        return drawing
    }

    public static func read(_ data: Data) throws -> DwgDrawing {
        guard case .dwg(let version) = try DrawingFormat.detect(data) else { throw DwgError.notDrawing }
        let bytes = Array(data)
        let layout = try DwgFileLayout(bytes, version: version)
        let encoding = layout.encoding
        guard let headerSection = try layout.section(.header, in: bytes) else {
            throw DwgError.invalid("no header section")
        }
        let header = try DwgHeaderReader.read(headerSection, version: version,
                                              maintenanceVersion: layout.maintenanceVersion, encoding: encoding)
        var warnings = [String]()
        var classes = [Int: DwgClass]()
        if let section = try? layout.section(.classes, in: bytes) {
            do {
                classes = try DwgClassesReader.read(section, version: version,
                                                    maintenanceVersion: layout.maintenanceVersion, encoding: encoding)
            } catch {
                warnings.append("the classes couldn't be read: \(error)")
            }
        }
        guard let mapSection = try layout.section(.objectMap, in: bytes) else {
            throw DwgError.invalid("no object map")
        }
        let map = try DwgObjectMapReader.read(mapSection, version: version)
        guard let objectSection = try layout.section(.objects, in: bytes) else {
            throw DwgError.invalid("no objects")
        }
        var reader = DwgObjectReader(bytes: objectSection, version: version, encoding: encoding, classes: classes)
        var objects = [UInt64: DwgRawObject]()
        objects.reserveCapacity(map.count)
        for (handle, offset) in map.sorted(by: { $0.key < $1.key }) {
            do {
                var object = try reader.read(at: offset)
                if object.handle != handle {
                    warnings.append("object \(String(handle, radix: 16, uppercase: true)) says it's "
                                    + String(object.handle, radix: 16, uppercase: true))
                    object.handle = handle
                }
                objects[handle] = object
            } catch {
                warnings.append("object \(String(handle, radix: 16, uppercase: true)) couldn't be read: \(error)")
            }
        }
        var assembler = DwgAssembler(version: version, layout: layout, header: header, classes: classes,
                                     objects: objects)
        assembler.builder.drawing.warnings = warnings
        var drawing = assembler.assemble()
        if version >= .r2004 {
            if let section = try? layout.section(.summary, in: bytes) {
                do {
                    drawing.summary = try DwgSummaryReader.read(section, version: version, encoding: encoding)
                } catch {
                    drawing.warnings.append("the summary info couldn't be read: \(error)")
                }
            }
            if version >= .r2010, let section = try? layout.section(.appInfo, in: bytes) {
                do {
                    drawing.savedBy = try DwgAppInfoReader.read(section)
                } catch {
                    drawing.warnings.append("the app info couldn't be read: \(error)")
                }
            }
            if let section = try? layout.section(.preview, in: bytes) {
                drawing.thumbnail = DwgPreviewReader.read(section, at: 0)
            }
        } else {
            drawing.thumbnail = DwgPreviewReader.read(bytes, at: layout.previewAddress)
        }
        return drawing
    }
}

/// Puts a drawing together from a DWG's objects: names for their handles, their records for the drawing builder,
/// and their entities in each block in order.
struct DwgAssembler {
    let version: DwgVersion
    let layout: DwgFileLayout
    let header: DwgHeaderReader
    let classes: [Int: DwgClass]
    let objects: [UInt64: DwgRawObject]
    var builder: DwgDrawingBuilder
    /// The names of table entries and blocks, by handle.
    var names: [UInt64: String] = [:]

    init(version: DwgVersion, layout: DwgFileLayout, header: DwgHeaderReader, classes: [Int: DwgClass],
         objects: [UInt64: DwgRawObject]) {
        self.version = version
        self.layout = layout
        self.header = header
        self.classes = classes
        self.objects = objects
        builder = DwgDrawingBuilder(format: .dwg(version))
    }

    static let tables: [(control: String, table: String, entry: String)] = [
        ("VPORT_CONTROL_OBJECT", "VPORT", "VPORT"), ("LINETYPE_CONTROL_OBJECT", "LTYPE", "LTYPE"),
        ("LAYER_CONTROL_OBJECT", "LAYER", "LAYER"), ("STYLE_CONTROL_OBJECT", "STYLE", "STYLE"),
        ("VIEW_CONTROL_OBJECT", "VIEW", "VIEW"), ("UCS_CONTROL_OBJECT", "UCS", "UCS"),
        ("APPID_CONTROL_OBJECT", "APPID", "APPID"), ("DIMSTYLE_CONTROL_OBJECT", "DIMSTYLE", "DIMSTYLE"),
        ("BLOCK_CONTROL_OBJECT", "BLOCK_RECORD", "BLOCK_RECORD"),
    ]

    mutating func assemble() -> DwgDrawing {
        builder.drawing.versionName = version.rawValue
        builder.drawing.classes = classes.keys.sorted().map { classes[$0]! }
        nameEntries()
        readHeader()
        readTables()
        readBlocks()
        readObjects()
        return builder.finish()
    }

    // MARK: Names

    mutating func nameEntries() {
        for (handle, object) in objects {
            switch object.type {
            case "LAYER", "LTYPE", "STYLE", "DIMSTYLE", "APPID", "VIEW", "UCS", "VPORT":
                names[handle] = object.name
            case "BLOCK_RECORD":
                // An anonymous block's record keeps only the start of its name; its BLOCK has all of it.
                var name = object.name
                if let begin = object.refs["begin"], let block = objects[begin], !block.name.isEmpty {
                    name = block.name
                }
                names[handle] = name
            default:
                break
            }
        }
    }

    func name(_ handle: UInt64) -> String { names[handle] ?? "" }

    /// The handles of a table's entries, in its order: those its control object lists, or failing that every entry
    /// of its type.
    func entries(_ control: String, type: String) -> [UInt64] {
        if let handle = header.pointers[control], let table = objects[handle], !table.entries.isEmpty {
            var entries = table.entries.filter { objects[$0]?.type == type }
            for key in ["byLayer", "byBlock"] {
                if let extra = table.refs[key], objects[extra] != nil, !entries.contains(extra) {
                    entries.insert(extra, at: key == "byLayer" ? 0 : min(1, entries.count))
                }
            }
            return entries
        }
        return objects.values.filter { $0.type == type }.map(\.handle).sorted()
    }

    // MARK: Header

    mutating func readHeader() {
        var drawingHeader = header.header
        var first: [(String, [DwgGroup])] = [("$ACADVER", [DwgGroup(1, .string(version.rawValue))])]
        if version >= .r14 { first.append(("$ACADMAINTVER", [DwgGroup(version >= .r2018 ? 90 : 70,
                                                                                .integer(Int64(layout.maintenanceVersion)))])) }
        first.append(("$DWGCODEPAGE", [DwgGroup(3, .string(DwgCodepages.name(number: layout.codepage)))]))
        for (name, groups) in first.reversed() where drawingHeader.variables[name] == nil {
            drawingHeader.names.insert(name, at: 0)
            drawingHeader.variables[name] = groups
        }
        let named: [(String, String, Int)] = [
            ("$CLAYER", "CLAYER", 8), ("$CELTYPE", "CELTYPE", 6), ("$TEXTSTYLE", "TEXTSTYLE", 7),
            ("$DIMSTYLE", "DIMSTYLE", 2), ("$DIMTXSTY", "DIMTXSTY", 7), ("$CMLSTYLE", "CMLSTYLE", 2),
            ("$UCSNAME", "UCSNAME_MSPACE", 2), ("$PUCSNAME", "UCSNAME_PSPACE", 2),
        ]
        for (variable, pointer, code) in named {
            guard let handle = header.pointers[pointer], let name = names[handle] else { continue }
            if drawingHeader.variables[variable] == nil { drawingHeader.names.append(variable) }
            drawingHeader.variables[variable] = [DwgGroup(code, .string(name))]
        }
        builder.drawing.header = drawingHeader
    }

    // MARK: Records

    /// An object's groups, its names put in.
    func body(_ object: DwgRawObject) -> [DwgGroup] {
        var groups = object.body.groups
        for (index, handle) in object.names where index < groups.count {
            groups[index].value = .string(name(handle))
        }
        return groups
    }

    /// Its extended data, as DXF's groups: each application's name (1001), then its items.
    func extendedData(_ object: DwgRawObject) -> [DwgGroup] {
        var groups = [DwgGroup]()
        for (application, items, layers) in object.extendedData {
            groups.append(DwgGroup(1001, .string(name(application))))
            var items = items
            for (index, handle) in layers where index < items.count { items[index].value = .string(name(handle)) }
            groups += items
        }
        return groups
    }

    /// The record DXF would write for a non-entity object.
    func record(_ object: DwgRawObject) -> DxfRecord {
        var groups = [DwgGroup(5, .string(String(object.handle, radix: 16, uppercase: true)))]
        groups.append(DwgGroup(330, .string(String(object.owner, radix: 16, uppercase: true))))
        groups += body(object)
        groups += extendedData(object)
        return DxfRecord(type: object.type, raw: groups)
    }

    /// The record DXF would write for an entity, in `block` (its owner where the entity doesn't say).
    func entityRecord(_ object: DwgRawObject, owner: UInt64) -> DxfRecord {
        var g = DwgGroupBuilder()
        g.handle(5, object.handle)
        g.handle(330, object.entityMode == 0 ? object.owner : owner)
        g.add(100, "AcDbEntity")
        if object.entityMode == 1 { g.add(67, 1) }
        g.add(8, name(object.layer))
        switch object.linetypeFlags {
        case 1: g.add(6, "BYBLOCK")
        case 2: g.add(6, "CONTINUOUS")
        case 3: g.add(6, name(object.linetype))
        default: break
        }
        var color = object.color
        if let book = object.refs["color"], let dbColor = objects[book], dbColor.type == "DBCOLOR" { color = dbColor.color }
        g.color(62, color)
        g.add(370, object.lineweight.rawValue)
        if object.linetypeScale != 1 { g.add(48, object.linetypeScale) }
        if object.isInvisible { g.add(60, 1) }
        if let transparency = object.transparency { g.add(440, transparency) }
        if let graphics = object.graphics {
            // As DXF keeps them: their size, then chunks.
            g.add(92, graphics.count)
            for start in stride(from: 0, to: graphics.count, by: 127) {
                g.add(310, .bytes(Array(graphics[start..<min(graphics.count, start + 127)])))
            }
        }
        return DxfRecord(type: object.type, raw: g.groups + body(object) + extendedData(object))
    }

    // MARK: Tables

    mutating func readTables() {
        for (control, table, type) in Self.tables where table != "BLOCK_RECORD" {
            for handle in entries(control, type: type) {
                guard let object = objects[handle] else { continue }
                builder.readTableEntry(table, record(object))
            }
        }
    }

    // MARK: Blocks

    /// Entities from `first` to `last`, each to the next (R13 to R2000).
    func chain(_ first: UInt64, _ last: UInt64) -> [UInt64] {
        var result = [UInt64]()
        var seen = Set<UInt64>()
        var current = first
        while current != 0, !seen.contains(current), let object = objects[current] {
            result.append(current)
            seen.insert(current)
            if current == last { break }
            current = object.next ?? 0
        }
        return result
    }

    /// The entities an object holds: a block's, an insert's attributes, a polyline's vertices.
    func held(_ object: DwgRawObject) -> [UInt64] {
        version >= .r2004 ? object.entries : chain(object.first, object.last)
    }

    func entity(_ handle: UInt64, owner: UInt64) -> DwgEntity? {
        guard let object = objects[handle], object.isEntity else { return nil }
        switch object.type {
        case "SEQEND", "VERTEX", "ATTRIB", "BLOCK", "ENDBLK": return nil
        default: break
        }
        let record = entityRecord(object, owner: owner)
        var children = [DxfRecord]()
        if object.type == "INSERT" || object.type == "MINSERT" || object.type == "POLYLINE" {
            for child in held(object) {
                guard let childObject = objects[child], childObject.isEntity else { continue }
                children.append(entityRecord(childObject, owner: handle))
            }
        }
        return DxfEntities.entity(record, children: children)
    }

    mutating func readBlocks() {
        var records = entries("BLOCK_CONTROL_OBJECT", type: "BLOCK_RECORD")
        if let control = header.pointers["BLOCK_CONTROL_OBJECT"].flatMap({ objects[$0] }) {
            for key in ["paper", "model"] {
                if let handle = control.refs[key], objects[handle] != nil, !records.contains(handle) {
                    records.insert(handle, at: 0)
                }
            }
        }
        for handle in records {
            guard let record = objects[handle], record.type == "BLOCK_RECORD" else { continue }
            let blockName = name(handle)
            let layoutHandle = record.refs["layout"].flatMap { $0 == 0 ? nil : $0 }
            builder.blockRecords.append((blockName, handle, layoutHandle))
            let begin = record.refs["begin"] ?? 0
            var entities = [DwgEntity]()
            for entity in held(record) {
                if let value = self.entity(entity, owner: handle) { entities.append(value) }
            }
            numberViewports(&entities, layout: layoutHandle,
                            isPaper: layoutHandle != nil || blockName.uppercased().hasPrefix("*PAPER_SPACE"))
            let flags = record.flags & ~32
            builder.drawing.blocks.append(DwgBlock(
                name: blockName, recordHandle: handle, handle: begin, basePoint: record.point, flags: flags,
                xrefPath: record.text, description: record.description, layout: layoutHandle, entities: entities))
        }
    }

    /// A layout's viewports' numbers, which DWG doesn't keep (DXF's 69): 1 the layout's last active one (its paper's
    /// own, as a rule), then the rest in order; -1 a viewport in a block.
    func numberViewports(_ entities: inout [DwgEntity], layout: UInt64?, isPaper: Bool) {
        var active: UInt64?
        if let layout, let object = objects[layout] {
            // 2004 and later list a layout's viewports, the sheet's own first; before, its last active one is it.
            active = object.entries.first ?? object.body.groups.first { $0.code == 331 }?.value.handle
        } else if version < .r2000, let current = header.pointers["CURRENT_VIEWPORT_ENTITY_HEADER"] {
            // R13 and R14 have no layouts: the viewport of the header's current viewport entity header.
            active = entities.first { objects[$0.handle]?.refs["header"] == current }?.handle
        }
        let viewports = entities.indices.filter { if case .viewport = entities[$0].kind { true } else { false } }
        guard !viewports.isEmpty else { return }
        let first = viewports.first { entities[$0].handle == active } ?? viewports[0]
        var next = 2
        for index in viewports {
            guard case .viewport(var viewport) = entities[index].kind else { continue }
            if !isPaper {
                // A viewport in a block, not a layout: none.
                viewport.id = -1
            } else if index == first {
                viewport.id = 1
            } else {
                viewport.id = next
                next += 1
            }
            entities[index].kind = .viewport(viewport)
        }
    }

    // MARK: Objects

    mutating func readObjects() {
        let tableTypes: Set<String> = ["LAYER", "LTYPE", "STYLE", "DIMSTYLE", "APPID", "VIEW", "UCS", "VPORT",
                                       "BLOCK_RECORD", "VP_ENT_HDR"]
        for handle in objects.keys.sorted() {
            let object = objects[handle]!
            guard !object.isEntity, !object.type.hasSuffix("_CONTROL"), !tableTypes.contains(object.type) else {
                continue
            }
            // Layouts came with R2000; a converter may write them into an older DWG, but not its DXF.
            if object.type == "LAYOUT" && version < .r2000 { continue }
            builder.readObject(record(object))
        }
    }
}

extension DwgDrawing {
    /// Reads a drawing, DWG or DXF, by what the file holds.
    public static func read(contentsOf url: URL) throws -> DwgDrawing {
        var drawing = try read(Data(contentsOf: url, options: .mappedIfSafe))
        drawing.fileName = url.lastPathComponent
        return drawing
    }

    /// Reads a drawing, DWG or DXF, by what the data holds.
    public static func read(_ data: Data) throws -> DwgDrawing {
        switch try DrawingFormat.detect(data) {
        case .dxf: return try DxfReader.read(data)
        case .dwg: return try DwgReader.read(data)
        }
    }
}
