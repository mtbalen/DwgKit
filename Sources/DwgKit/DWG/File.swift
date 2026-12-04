import Foundation

/// A DWG file's layout: where its sections are. R13 to R2000 keep a list of them at the start of the file (ACadSharp's
/// readFileHeaderAC15; see NOTICE.md); 2004 and later keep them in pages, compressed, listed in maps found from a file
/// header that's encrypted (`DwgPagedLayout`); 2007 keeps them in its own way (`DwgR2007Layout`).
struct DwgFileLayout {
    var version: DwgVersion
    /// ACADMAINTVER, at 0x0B.
    var maintenanceVersion: Int
    /// The drawing's codepage number, at 0x13: the codepage of its text before R2007.
    var codepage: Int
    var previewAddress: Int
    /// R13 to R2000: the sections, by their numbers: 0 the header, 1 the classes, 2 the object map, 3 free space,
    /// 4 the template, 5 the auxiliary header.
    var sections: [Int: (offset: Int, size: Int)] = [:]
    /// 2004 and later.
    var paged: DwgPagedLayout?
    /// 2007.
    var paged2007: DwgR2007Layout?

    enum Section: String {
        case header = "AcDb:Header", classes = "AcDb:Classes", objectMap = "AcDb:Handles"
        case objects = "AcDb:AcDbObjects", preview = "AcDb:Preview", summary = "AcDb:SummaryInfo"
        case appInfo = "AcDb:AppInfo"

        /// Its number, R13 to R2000.
        var number: Int? {
            switch self {
            case .header: 0
            case .classes: 1
            case .objectMap: 2
            case .objects, .preview, .summary, .appInfo: nil
            }
        }
    }

    static let endSentinel: [UInt8] = [0x95, 0xA0, 0x4E, 0x28, 0x99, 0x82, 0x1A, 0xE5, 0x5E, 0x41, 0xE0, 0x5F,
                                       0x9D, 0x3A, 0x4D, 0x00]

    init(_ bytes: [UInt8], version: DwgVersion) throws {
        self.version = version
        var reader = DwgBitReader(bytes, version: version)
        try reader.seek(bit: 0x0B * 8)
        maintenanceVersion = Int(try reader.rawByte())
        try reader.seek(bit: 0x0D * 8)
        previewAddress = Int(try reader.rawLong())
        try reader.seek(bit: 0x13 * 8)
        codepage = Int(try reader.rawShort())
        if version == .r2007 {
            paged2007 = try DwgR2007Layout(bytes)
            return
        }
        if version >= .r2004 {
            paged = try DwgPagedLayout(bytes)
            return
        }
        let count = Int(try reader.rawULong())
        guard count < 64 else { throw DwgError.invalid("\(count) sections") }
        for _ in 0..<count {
            let number = Int(try reader.rawByte())
            let offset = Int(try reader.rawULong())
            let size = Int(try reader.rawULong())
            sections[number] = (offset, size)
        }
    }

    var encoding: String.Encoding { DwgCodepages.encoding(number: codepage) }

    /// A section's bytes; nil where the file has none, or it isn't all there. R13 to R2000 keep objects and the
    /// preview at addresses in the file: for them, the whole file.
    func section(_ section: Section, in bytes: [UInt8]) throws -> [UInt8]? {
        if let paged { return try paged.section(section.rawValue, in: bytes) }
        if let paged2007 { return try paged2007.section(section.rawValue, in: bytes) }
        if section == .summary || section == .appInfo { return nil }
        guard let number = section.number else { return bytes }
        guard let (offset, size) = sections[number], offset >= 0, size > 0, offset + size <= bytes.count else {
            return nil
        }
        return Array(bytes[offset..<(offset + size)])
    }
}

/// The classes section: what each object type number from 500 stands for. As ACadSharp's DwgClassesReader reads it.
enum DwgClassesReader {
    static let startSentinel: [UInt8] = [0x8D, 0xA1, 0xC4, 0xB8, 0xC4, 0xA9, 0xF8, 0xC5, 0xC0, 0xDC, 0xF4, 0x5F,
                                         0xE7, 0xCF, 0xB6, 0x8A]

    static func read(_ section: [UInt8], version: DwgVersion, maintenanceVersion: Int,
                     encoding: String.Encoding) throws -> [Int: DwgClass] {
        var main = DwgBitReader(section, version: version)
        guard try main.sentinel(startSentinel) else { throw DwgError.invalid("classes section has no sentinel") }
        let size = Int(try main.rawULong())
        if version >= .r2010 && maintenanceVersion > 3 || version >= .r2018 { _ = try main.rawULong() }
        var end = main.position + size * 8
        var streams = DwgStreams(main, encoding: encoding)
        if version >= .r2007 {
            let flag = streams.main.position + Int(try streams.main.rawULong()) - 1
            if let text = try DwgStreams.textStart(in: streams.main, endBit: flag) {
                end = text
                var reader = streams.main
                try reader.seek(bit: text)
                streams.textReader = reader
            } else {
                end = flag
            }
            _ = try streams.main.bitLong()
            _ = try streams.main.bit()
        }
        if version == .r2004 {
            _ = try streams.main.bitShort()
            _ = try streams.main.rawByte()
            _ = try streams.main.rawByte()
            _ = try streams.main.bit()
        }
        end = min(end, section.count * 8)
        var classes = [Int: DwgClass]()
        // The area ends on a byte: the bits after the last class, fewer than 8, are padding.
        while end - streams.main.position >= 8 {
            let number = Int(try streams.main.bitShort())
            let proxyFlags = Int(try streams.main.bitShort())
            let application = try streams.text()
            let className = try streams.text()
            let dxfName = try streams.text()
            _ = try streams.main.bit()
            let itemClass = Int(try streams.main.bitShort())
            var instances = 0
            if version >= .r2004 {
                instances = Int(try streams.main.bitLong())
                _ = try streams.main.bitLong()
                _ = try streams.main.bitLong()
                _ = try streams.main.bitLong()
                _ = try streams.main.bitLong()
            }
            classes[number] = DwgClass(dxfName: dxfName, className: className, application: application,
                                       proxyFlags: proxyFlags, instanceCount: instances, isEntity: itemClass == 0x1F2)
        }
        return classes
    }
}

/// The object map: where in the file each object is, by handle. As ACadSharp's DwgHandleReader reads it.
enum DwgObjectMapReader {
    static func read(_ section: [UInt8], version: DwgVersion) throws -> [UInt64: Int] {
        var reader = DwgBitReader(section, version: version)
        var map = [UInt64: Int]()
        while reader.remaining >= 16 {
            let size = Int(try reader.bigEndianShort())
            if size <= 2 { break }
            let start = reader.position / 8
            let end = start + min(size - 2, 2032)
            var handle: UInt64 = 0
            var location: Int64 = 0
            while reader.position / 8 < end {
                let offset = UInt64(bitPattern: try reader.modularChar(signed: false))
                handle &+= offset
                location &+= try reader.modularChar(signed: true)
                if offset > 0 { map[handle] = Int(location) }
            }
            _ = try reader.rawBytes(2)
        }
        return map
    }
}
