import Foundation

/// Reads a DXF, text or binary, R12 to 2018, into a `DwgDrawing`.
public enum DxfReader {
    public static func read(contentsOf url: URL) throws -> DwgDrawing {
        var drawing = try read(Data(contentsOf: url, options: .mappedIfSafe))
        drawing.fileName = url.lastPathComponent
        return drawing
    }

    public static func read(_ data: Data) throws -> DwgDrawing {
        let format = try DrawingFormat.detect(data)
        guard case .dxf = format else { throw DwgError.notDrawing }
        var reader = DxfSectionReader(groups: try DxfGroupReader(Array(data)), format: format)
        return try reader.read()
    }
}

struct DxfSectionReader {
    var groups: DxfGroupReader
    var builder: DwgDrawingBuilder

    init(groups: DxfGroupReader, format: DrawingFormat) {
        self.groups = groups
        self.builder = DwgDrawingBuilder(format: format)
    }

    var drawing: DwgDrawing {
        get { builder.drawing }
        _modify { yield &builder.drawing }
    }

    mutating func read() throws -> DwgDrawing {
        while let group = try groups.next() {
            guard group.code == 0 else { continue }
            switch group.value.string {
            case "SECTION":
                guard let name = try groups.next(), name.code == 2, let section = name.value.string else {
                    throw DwgError.invalid("a SECTION with no name")
                }
                try readSection(section)
            case "EOF":
                return builder.finish()
            default:
                continue
            }
        }
        return builder.finish()
    }

    mutating func readSection(_ name: String) throws {
        switch name {
        case "HEADER": try readHeader()
        case "CLASSES": try readRecords { reader, record in reader.builder.readClass(record) }
        case "TABLES": try readTables()
        case "BLOCKS": try readBlocks()
        case "ENTITIES": try readEntities()
        case "OBJECTS": try readRecords { reader, record in reader.builder.readObject(record) }
        case "THUMBNAILIMAGE": try readThumbnail()
        default: try skipSection()
        }
    }

    // MARK: Records

    /// The record starting at the next group (a group 0), and its groups to the next group 0.
    mutating func nextRecord() throws -> DxfRecord? {
        guard let start = try groups.next() else { return nil }
        guard start.code == 0, let type = start.value.string else {
            throw DwgError.invalid("group \(start.code) where a record should start, line \(groups.line)")
        }
        let line = groups.line
        var raw = [DwgGroup]()
        while let group = try groups.peek(), group.code != 0 {
            raw.append(group)
            _ = try groups.next()
        }
        return DxfRecord(type: type, raw: raw, line: line)
    }

    /// The type of the next record, without reading it; nil if the next group doesn't start one.
    mutating func peekType() throws -> String? {
        guard let group = try groups.peek(), group.code == 0 else { return nil }
        return group.value.string
    }

    /// The type of the next record, passing over groups that don't start one (a damaged file's), or nil at the end.
    mutating func nextType() throws -> String? {
        var skipped = 0
        while let group = try groups.peek() {
            if group.code == 0 {
                if skipped > 0 { drawing.warnings.append("\(skipped) groups outside any record, near line \(groups.line)") }
                return group.value.string ?? ""
            }
            _ = try groups.next()
            skipped += 1
        }
        return nil
    }

    /// The thumbnail: a bitmap (a DIB) in groups 310, its size in group 90.
    mutating func readThumbnail() throws {
        var dib = [UInt8]()
        while let group = try groups.next() {
            if group.code == 0, group.value.string == "ENDSEC" { break }
            if group.code == 310, case .bytes(let bytes) = group.value { dib += bytes }
        }
        builder.drawing.thumbnail = DwgThumbnail.bitmap(dib: dib)
    }

    mutating func skipSection() throws {
        while let group = try groups.next() {
            if group.code == 0, group.value.string == "ENDSEC" { return }
        }
    }

    /// Each record of a section to its end.
    mutating func readRecords(_ body: (inout DxfSectionReader, DxfRecord) throws -> Void) throws {
        while let type = try nextType() {
            if type == "ENDSEC" { _ = try groups.next(); return }
            if type == "EOF" || type == "SECTION" { return }
            guard let record = try nextRecord() else { return }
            try body(&self, record)
        }
    }

    // MARK: Header

    mutating func readHeader() throws {
        var name: String?
        var values = [DwgGroup]()
        func store(_ drawing: inout DwgDrawing) {
            guard let name else { return }
            if drawing.header.variables[name] == nil { drawing.header.names.append(name) }
            drawing.header.variables[name] = values
        }
        while let group = try groups.next() {
            if group.code == 0 {
                store(&drawing)
                if group.value.string == "ENDSEC" { return }
                continue
            }
            if group.code == 9 {
                store(&drawing)
                name = group.value.string
                values = []
                continue
            }
            values.append(DxfRecord.unescaped(group, type: "HEADER"))
            if name == "$ACADVER", let version = group.value.string {
                drawing.versionName = version
                // From R2007, a DXF's text is UTF-8.
                if version >= "AC1021" { groups.encoding = .utf8 }
            }
            if name == "$DWGCODEPAGE", let codepage = group.value.string, drawing.versionName < "AC1021",
               let encoding = DxfGroupReader.encoding(codepage: codepage) {
                groups.encoding = encoding
            }
        }
    }

    // MARK: Tables

    mutating func readTables() throws {
        while let type = try nextType() {
            if type == "ENDSEC" { _ = try groups.next(); return }
            if type == "EOF" || type == "SECTION" { return }
            guard let record = try nextRecord() else { return }
            guard record.type == "TABLE" else { continue }
            let table = record.string(2) ?? ""
            while let next = try nextType(), next != "ENDTAB", next != "ENDSEC", next != "EOF", next != "TABLE", next != "SECTION" {
                guard let entry = try nextRecord() else { break }
                builder.readTableEntry(table, entry)
            }
            if try peekType() == "ENDTAB" { _ = try nextRecord() }
        }
    }

    // MARK: Blocks and entities

    mutating func readBlocks() throws {
        while let type = try nextType() {
            if type == "ENDSEC" { _ = try groups.next(); return }
            if type == "EOF" || type == "SECTION" { return }
            guard let record = try nextRecord() else { return }
            guard record.type == "BLOCK" else { continue }
            var block = DwgBlock(
                name: record.string(2) ?? "", recordHandle: record.owner, handle: record.handle,
                basePoint: record.point(10) ?? .zero, flags: record.int(70) ?? 0, xrefPath: record.string(1) ?? "",
                description: record.string(4) ?? "", layout: nil, entities: [])
            while let next = try nextType(), next != "ENDBLK", next != "ENDSEC", next != "EOF", next != "BLOCK", next != "SECTION" {
                if let entity = try readEntity() { block.entities.append(entity) }
            }
            if try peekType() == "ENDBLK" { _ = try nextRecord() }
            drawing.blocks.append(block)
        }
    }

    mutating func readEntities() throws {
        while let type = try nextType() {
            if type == "ENDSEC" { _ = try groups.next(); return }
            if type == "EOF" || type == "SECTION" { return }
            if let entity = try readEntity() { builder.looseEntities.append(entity) }
        }
    }

    /// The next entity, with the records that belong to it: an INSERT's attributes, a POLYLINE's vertices, each to
    /// their SEQEND. Nil for a record that isn't one (a stray SEQEND or VERTEX).
    mutating func readEntity() throws -> DwgEntity? {
        guard let record = try nextRecord() else { return nil }
        if record.type == "SEQEND" || record.type == "VERTEX" { return nil }
        var children = [DxfRecord]()
        switch record.type {
        case "INSERT", "MINSERT":
            while try peekType() == "ATTRIB" {
                if let attribute = try nextRecord() { children.append(attribute) }
            }
            if !children.isEmpty || (record.int(66) ?? 0) == 1, try peekType() == "SEQEND" { _ = try nextRecord() }
        case "POLYLINE":
            while try peekType() == "VERTEX" {
                if let vertex = try nextRecord() { children.append(vertex) }
            }
            if try peekType() == "SEQEND" { _ = try nextRecord() }
        default:
            break
        }
        return DxfEntities.entity(record, children: children)
    }


}
