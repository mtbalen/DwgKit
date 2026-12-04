import Foundation

/// Reads a DWG's header section: its variables, under their DXF names with the groups DXF writes them with, and the
/// handles of what they name (the current layer, the tables, model and paper space), as ACadSharp's DwgHeaderReader
/// does (see NOTICE.md).
struct DwgHeaderReader {
    var header = DwgHeader()
    /// Handles the header keeps, by ACadSharp's names for them: CLAYER, BLOCK_CONTROL_OBJECT, DICTIONARY_LAYOUTS...
    var pointers: [String: UInt64] = [:]

    static let startSentinel: [UInt8] = [0xCF, 0x7B, 0x1F, 0x23, 0xFD, 0xDE, 0x38, 0xA9, 0x5F, 0x7C, 0x68, 0xB8,
                                         0x4E, 0x6D, 0x33, 0x5F]

    /// Reads the section, from its start sentinel.
    static func read(_ section: [UInt8], version: DwgVersion, maintenanceVersion: Int,
                     encoding: String.Encoding) throws -> DwgHeaderReader {
        var main = DwgBitReader(section, version: version)
        guard try main.sentinel(startSentinel) else { throw DwgError.invalid("header section has no sentinel") }
        let size = Int(try main.rawULong())
        if version >= .r2010 && maintenanceVersion > 3 || version >= .r2018 { _ = try main.rawULong() }
        let start = main.position
        let end = start + size * 8
        if end <= section.count * 8 { main = DwgBitReader(section, version: version, endBit: end); try main.seek(bit: start) }
        var streams = DwgStreams(main, encoding: encoding)
        if version >= .r2007 {
            let bits = Int(try streams.main.rawULong())
            let last = start + bits - 1
            if let text = try DwgStreams.textStart(in: streams.main, endBit: last) {
                var reader = streams.main
                try reader.seek(bit: text)
                streams.textReader = reader
            }
            var handles = DwgBitReader(section, version: version)
            try handles.seek(bit: last + 1)
            streams.handleReader = handles
        }
        var reader = DwgHeaderReader()
        try reader.readVariables(&streams)
        return reader
    }

    mutating func store(_ name: String, _ groups: [DwgGroup]) {
        if header.variables[name] == nil { header.names.append(name) }
        header.variables[name] = groups
    }

    mutating func set(_ name: String, _ codes: [Int], _ value: some BinaryInteger) {
        var builder = DwgGroupBuilder()
        builder.add(codes[0], value)
        store(name, builder.groups)
    }

    mutating func set(_ name: String, _ codes: [Int], _ value: Bool) {
        var builder = DwgGroupBuilder()
        builder.add(codes[0], value)
        store(name, builder.groups)
    }

    mutating func set(_ name: String, _ codes: [Int], _ value: Double) {
        var builder = DwgGroupBuilder()
        builder.add(codes[0], value)
        store(name, builder.groups)
    }

    mutating func set(_ name: String, _ codes: [Int], _ value: String) {
        store(name, [DwgGroup(codes[0], .string(value))])
    }

    mutating func set(_ name: String, _ codes: [Int], _ value: DwgPoint3) {
        let values = [value.x, value.y, value.z]
        store(name, zip(codes, values).map { DwgGroup($0, .double($1)) })
    }

    mutating func set(_ name: String, _ codes: [Int], _ value: DwgPoint2) {
        let values = [value.x, value.y]
        store(name, zip(codes, values).map { DwgGroup($0, .double($1)) })
    }

    mutating func set(_ name: String, _ codes: [Int], _ value: DwgColor) {
        set(name, codes, value.index)
    }

    mutating func setHandle(_ name: String, _ code: Int, _ value: UInt64) {
        store(name, [DwgGroup(code, .string(String(value, radix: 16, uppercase: true)))])
    }
}
