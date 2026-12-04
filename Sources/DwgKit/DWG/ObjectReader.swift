import Foundation

/// Reads a DWG's objects, one at a time from where the object map says each is, into `DwgRawObject`s: their common
/// data, and for each type it reads, the DXF groups it's read into. As ACadSharp's DwgObjectReader reads them (see
/// NOTICE.md).
struct DwgObjectReader {
    let bytes: [UInt8]
    let version: DwgVersion
    let encoding: String.Encoding
    let classes: [Int: DwgClass]

    /// The streams of the object being read.
    var s: DwgStreams
    var object: DwgRawObject
    /// Where the object's data starts, in bits, after its size.
    var start = 0
    /// Where its handles start, in bits, where it's known.
    var handlesStart = 0

    init(bytes: [UInt8], version: DwgVersion, encoding: String.Encoding, classes: [Int: DwgClass]) {
        self.bytes = bytes
        self.version = version
        self.encoding = encoding
        self.classes = classes
        s = DwgStreams(DwgBitReader([], version: version), encoding: encoding)
        object = DwgRawObject(type: "", typeNumber: 0)
    }

    var r13to14: Bool { version <= .r14 }
    var r2000Plus: Bool { version >= .r2000 }
    var r2004Plus: Bool { version >= .r2004 }
    var r2007Plus: Bool { version >= .r2007 }
    var r2010Plus: Bool { version >= .r2010 }
    var r2013Plus: Bool { version >= .r2013 }
    var r2018Plus: Bool { version >= .r2018 }

    // MARK: An object

    /// The object at `offset` in the file.
    mutating func read(at offset: Int) throws -> DwgRawObject {
        guard offset >= 0, offset < bytes.count else { throw DwgError.truncated }
        var reader = DwgBitReader(bytes, version: version)
        try reader.seek(bit: offset * 8)
        let size = Int(try reader.modularShort())
        guard size > 0 else { throw DwgError.invalid("an object of no size at \(offset)") }
        var handleSize = 0
        if r2010Plus { handleSize = Int(try reader.modularChar(signed: false)) }
        start = reader.position
        let end = start + size * 8
        guard end <= bytes.count * 8 else { throw DwgError.truncated }
        var main = DwgBitReader(bytes, version: version, endBit: end)
        try main.seek(bit: start)
        s = DwgStreams(main, encoding: encoding)
        handlesStart = 0
        if r2010Plus {
            handlesStart = end - handleSize
            try setHandles(at: handlesStart, end: end)
            try setText(flagAt: handlesStart - 1)
        }
        let number = try s.main.objectType()
        let name: String
        let isEntity: Bool
        if let fixed = DwgObjectTypes.names[number] {
            name = fixed
            isEntity = DwgObjectTypes.isEntity(number)
        } else if let type = classes[number] {
            name = type.dxfName
            isEntity = type.isEntity
        } else {
            name = "UNKNOWN \(number)"
            isEntity = false
        }
        object = DwgRawObject(type: name, typeNumber: number)
        object.isEntity = isEntity
        if isEntity { try readEntity(number) } else { try readNonEntity(number) }
        return object
    }

    mutating func setHandles(at bit: Int, end: Int) throws {
        var handles = DwgBitReader(bytes, version: version, endBit: end)
        try handles.seek(bit: bit)
        s.handleReader = handles
        // The data ends where the handles start.
        if bit <= s.main.end { s.main.end = bit }
    }

    mutating func setText(flagAt bit: Int) throws {
        guard r2007Plus else { return }
        if let text = try DwgStreams.textStart(in: s.main, endBit: bit) {
            var reader = s.main
            try reader.seek(bit: text)
            s.textReader = reader
        } else {
            s.textReader = nil
        }
    }

    /// RL: the size of the object's data in bits, R13 to 2007: where its handles start.
    mutating func readHandleStreamSize() throws {
        let bits = Int(try s.main.rawULong())
        handlesStart = start + bits
        try setHandles(at: handlesStart, end: s.main.end)
        if version == .r2007 { try setText(flagAt: handlesStart - 1) }
    }

    mutating func handle() throws -> UInt64 { try s.handle() }
    mutating func handle(relativeToSelf: Bool) throws -> UInt64 { try s.handle(relativeTo: object.handle) }
    mutating func text() throws -> String { try s.text() }

    // MARK: Common data

    /// The handle and extended data, and R2000 to 2007 the handles' start before them.
    mutating func readCommonData() throws {
        if version >= .r2000 && version < .r2010 { try readHandleStreamSize() }
        object.handle = try s.main.handle().value
        try readExtendedData()
    }

    mutating func readCommonNonEntityData() throws {
        try readCommonData()
        if r13to14 { try readHandleStreamSize() }
        object.owner = try handle(relativeToSelf: true)
        try readReactorsAndDictionary()
    }

    mutating func readReactorsAndDictionary() throws {
        let reactors = Int(try s.main.bitLong())
        guard reactors >= 0, reactors < 100_000 else { throw DwgError.invalid("\(reactors) reactors") }
        for _ in 0..<reactors { _ = try handle() }
        var noDictionary = false
        if r2004Plus { noDictionary = try s.main.bit() }
        if !noDictionary { _ = try handle() }
        if r2013Plus { _ = try s.main.bit() }
    }

    mutating func readCommonEntityData() throws {
        try readCommonData()
        if try s.main.bit() {
            // A graphic: its size, and itself.
            let size = r2010Plus ? Int(truncatingIfNeeded: try s.main.bitLongLong()) : Int(try s.main.rawLong())
            guard size >= 0, size * 8 <= s.main.remaining else { throw DwgError.truncated }
            if size > 0, size < 64 << 20 { object.graphics = try s.main.rawBytes(size) } else {
                try s.main.seek(bit: s.main.position + size * 8)
            }
        }
        if r13to14 { try readHandleStreamSize() }
        try readEntityMode()
    }

    mutating func readEntityMode() throws {
        object.entityMode = Int(try s.main.bitPair())
        if object.entityMode == 0 { object.owner = try handle(relativeToSelf: true) }
        try readReactorsAndDictionary()
        if r13to14 {
            object.layer = try handle()
            if try s.main.bit() {
                object.linetypeFlags = 0
            } else {
                object.linetypeFlags = 3
                object.linetype = try handle()
            }
        }
        if !r2004Plus {
            if try s.main.bit() {
                object.next = object.handle &+ 1
            } else {
                _ = try handle(relativeToSelf: true)
                object.next = try handle(relativeToSelf: true)
            }
        }
        let (color, transparency, isBook) = try entityColor()
        object.color = color
        object.transparency = transparency
        if r2004Plus && isBook { object.refs["color"] = try handle() }
        object.linetypeScale = try s.main.bitDouble()
        guard r2000Plus else {
            object.isInvisible = try s.main.bitShort() & 1 != 0
            return
        }
        object.layer = try handle()
        object.linetypeFlags = Int(try s.main.bitPair())
        if object.linetypeFlags == 3 { object.linetype = try handle() }
        if r2007Plus {
            if try s.main.bitPair() == 3 { _ = try handle() }
            _ = try s.main.rawByte()
        }
        if try s.main.bitPair() == 3 { _ = try handle() }
        if r2010Plus {
            for _ in 0..<3 where try s.main.bit() { _ = try handle() }
        }
        object.isInvisible = try s.main.bitShort() & 1 != 0
        object.lineweight = DwgLineweights.lineweight(index: Int(try s.main.rawByte()))
    }

    /// ENC: an entity's colour, and from 2004 its transparency and whether it's a colour book's.
    mutating func entityColor() throws -> (DwgColor, Int32?, Bool) {
        guard r2004Plus else { return (DwgColor(index: try s.main.bitShort()), nil, false) }
        let size = UInt16(bitPattern: try s.main.bitShort())
        guard size != 0 else { return (.byBlock, nil, false) }
        let flags = size & 0xFF00
        var color = DwgColor(index: Int16(size & 0x0FFF))
        var isBook = false
        if flags & 0x4000 != 0 {
            // A colour book's: its DBCOLOR object, from the handles, says what it is; no RGB here (0x8000 is set too).
            isBook = true
            color = .byBlock
        } else if flags & 0x8000 != 0 {
            let value = UInt32(bitPattern: try s.main.bitLong())
            color = DwgColor(index: Int16(size & 0x00FF), rgb: value & 0xFF_FFFF)
            if value >> 24 == 0xC3 { color = DwgColor(index: Int16(value & 0xFF)) }
        }
        var transparency: Int32?
        if flags & 0x2000 != 0 { transparency = try s.main.bitLong() }
        return (color, transparency, isBook)
    }

    /// Extended data: by application, each its items, as DXF's groups 1000 to 1071.
    mutating func readExtendedData() throws {
        var size = Int(try s.main.bitShort())
        while size != 0 {
            guard size > 0 else { throw DwgError.invalid("extended data of \(size) bytes") }
            let application = try s.main.handle().value
            let end = s.main.position + size * 8
            guard end <= s.main.end else { throw DwgError.truncated }
            var groups = DwgGroupBuilder()
            var layers = [(index: Int, handle: UInt64)]()
            items: while s.main.position < end {
                let code = 1000 + Int(try s.main.rawByte())
                switch code {
                case 1000, 1001:
                    groups.add(code, try extendedText())
                case 1002:
                    groups.add(code, try s.main.rawByte() == 1 ? "}" : "{")
                case 1003:
                    layers.append((groups.groups.count, try bigEndianHandle()))
                    groups.add(code, "")
                case 1004:
                    let count = Int(try s.main.rawByte())
                    groups.add(code, .bytes(try s.main.rawBytes(count)))
                case 1005:
                    groups.handle(code, try bigEndianHandle())
                case 1010...1013:
                    groups.point(code, try s.main.point3RD())
                case 1040...1042:
                    groups.add(code, try s.main.rawDouble())
                case 1070:
                    groups.add(code, try s.main.rawShort())
                case 1071:
                    groups.add(code, try s.main.rawLong())
                default:
                    break items
                }
            }
            try s.main.seek(bit: end)
            object.extendedData.append((application, groups.groups, layers))
            size = Int(try s.main.bitShort())
        }
    }

    /// A string in extended data: before R2007 an RS length and an RC codepage, then bytes; from R2007 an RS length
    /// and UTF-16.
    mutating func extendedText() throws -> String {
        let count = Int(UInt16(bitPattern: try s.main.rawShort()))
        if r2007Plus {
            var units = [UInt16]()
            for _ in 0..<count { units.append(try s.main.rawUShort()) }
            return String(decoding: units, as: UTF16.self).replacingOccurrences(of: "\0", with: "")
        }
        let codepage = Int(try s.main.rawByte())
        var data = try s.main.rawBytes(count)
        while data.last == 0 { data.removeLast() }
        let encoding = codepage == 0 ? encoding : DwgCodepages.encoding(number: codepage)
        return String(bytes: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
    }

    mutating func bigEndianHandle() throws -> UInt64 {
        var value: UInt64 = 0
        for byte in try s.main.rawBytes(8) { value = value << 8 | UInt64(byte) }
        return value
    }

    /// A table entry's flags past its own: 16, from an xref. (Its "referenced" bit, 64, DXF doesn't write.)
    mutating func readXrefDependence() throws -> Int {
        var flags = 0
        if r2007Plus {
            let index = try s.main.bitShort()
            if index & 0x100 != 0 { flags |= 16 }
        } else {
            _ = try s.main.bit()
            _ = try s.main.bitShort()
            if try s.main.bit() { flags |= 16 }
        }
        return flags
    }

    // MARK: Entities

    mutating func readEntity(_ number: Int) throws {
        try readCommonEntityData()
        switch object.type {
        case "TEXT": try readText(attribute: false)
        case "ATTRIB": try readText(attribute: true)
        case "ATTDEF": try readText(attribute: true, definition: true)
        case "BLOCK": object.name = try text()
        case "INSERT", "MINSERT": try readInsert(multiple: object.type == "MINSERT")
        case "VERTEX": try readVertex(number)
        case "POLYLINE": try readPolyline(number)
        case "ARC", "CIRCLE":
            object.subclass("AcDbCircle")
            object.body.point(10, try s.main.point3BD())
            object.body.add(40, try s.main.bitDouble())
            object.body.add(39, try s.main.thickness())
            object.body.extrusion(try s.main.extrusion())
            if object.type == "ARC" {
                object.subclass("AcDbArc")
                object.body.angle(50, try s.main.bitDouble())
                object.body.angle(51, try s.main.bitDouble())
            }
        case "LINE": try readLine()
        case "POINT":
            object.subclass("AcDbPoint")
            object.body.point(10, try s.main.point3BD())
            object.body.add(39, try s.main.thickness())
            object.body.extrusion(try s.main.extrusion())
            object.body.angle(50, try s.main.bitDouble())
        case "3DFACE": try readFace()
        case "SOLID", "TRACE":
            object.subclass("AcDbTrace")
            let thickness = try s.main.thickness()
            let elevation = try s.main.bitDouble()
            for code in 10...13 {
                let corner = try s.main.point2RD()
                object.body.point(code, DwgPoint3(x: corner.x, y: corner.y, z: elevation))
            }
            object.body.add(39, thickness)
            object.body.extrusion(try s.main.extrusion())
        case "ELLIPSE":
            object.subclass("AcDbEllipse")
            object.body.point(10, try s.main.point3BD())
            object.body.point(11, try s.main.point3BD())
            object.body.extrusion(try s.main.point3BD())
            object.body.add(40, try s.main.bitDouble())
            object.body.add(41, try s.main.bitDouble())
            object.body.add(42, try s.main.bitDouble())
        case "LWPOLYLINE": try readLightweightPolyline()
        case "MTEXT": try readMText()
        case "SPLINE": try readSpline()
        case "HATCH": try readHatch()
        case "DIMENSION": try readDimension(number)
        case "LEADER": try readLeader()
        case "VIEWPORT": try readViewport()
        case "IMAGE", "WIPEOUT": try readRaster()
        case "RAY", "XLINE":
            object.subclass(object.type == "RAY" ? "AcDbRay" : "AcDbXline")
            object.body.point(10, try s.main.point3BD())
            object.body.point(11, try s.main.point3BD())
        default:
            try readOtherEntity()
        }
    }

    mutating func readLine() throws {
        object.subclass("AcDbLine")
        var start = DwgPoint3.zero, end = DwgPoint3.zero
        if r13to14 {
            start = try s.main.point3BD()
            end = try s.main.point3BD()
        } else {
            let zIsZero = try s.main.bit()
            start.x = try s.main.rawDouble()
            end.x = try s.main.bitDouble(default: start.x)
            start.y = try s.main.rawDouble()
            end.y = try s.main.bitDouble(default: start.y)
            if !zIsZero {
                start.z = try s.main.rawDouble()
                end.z = try s.main.bitDouble(default: start.z)
            }
        }
        object.body.add(39, try s.main.thickness())
        object.body.point(10, start)
        object.body.point(11, end)
        object.body.extrusion(try s.main.extrusion())
    }

    mutating func readFace() throws {
        object.subclass("AcDbFace")
        var corners = [DwgPoint3]()
        var flags = 0
        if r13to14 {
            for _ in 0..<4 { corners.append(try s.main.point3BD()) }
            flags = Int(try s.main.bitShort())
        } else {
            let noFlags = try s.main.bit()
            let zIsZero = try s.main.bit()
            var first = DwgPoint3(x: try s.main.rawDouble(), y: try s.main.rawDouble(), z: 0)
            if !zIsZero { first.z = try s.main.rawDouble() }
            corners.append(first)
            for _ in 0..<3 {
                let previous = corners.last!
                corners.append(DwgPoint3(x: try s.main.bitDouble(default: previous.x),
                                         y: try s.main.bitDouble(default: previous.y),
                                         z: try s.main.bitDouble(default: previous.z)))
            }
            if !noFlags { flags = Int(try s.main.bitShort()) }
        }
        for (index, corner) in corners.enumerated() { object.body.point(10 + index, corner) }
        object.body.add(70, flags)
    }

    /// TEXT, ATTRIB and ATTDEF.
    mutating func readText(attribute: Bool, definition: Bool = false) throws {
        object.subclass("AcDbText")
        var elevation = 0.0
        var insertion = DwgPoint2.zero
        var alignment: DwgPoint2?
        var extrusion = DwgPoint3.zAxis
        var thickness = 0.0, oblique = 0.0, rotation = 0.0, height = 0.0, width = 1.0
        var value = ""
        var generation = 0, horizontal = 0, vertical = 0
        if r13to14 {
            elevation = try s.main.bitDouble()
            insertion = try s.main.point2RD()
            alignment = try s.main.point2RD()
            extrusion = try s.main.point3BD()
            thickness = try s.main.bitDouble()
            oblique = try s.main.bitDouble()
            rotation = try s.main.bitDouble()
            height = try s.main.bitDouble()
            width = try s.main.bitDouble()
            value = try text()
            generation = Int(try s.main.bitShort())
            horizontal = Int(try s.main.bitShort())
            vertical = Int(try s.main.bitShort())
        } else {
            let flags = try s.main.rawByte()
            if flags & 0x01 == 0 { elevation = try s.main.rawDouble() }
            insertion = try s.main.point2RD()
            if flags & 0x02 == 0 { alignment = try s.main.point2DD(default: insertion) }
            extrusion = try s.main.extrusion()
            thickness = try s.main.thickness()
            if flags & 0x04 == 0 { oblique = try s.main.rawDouble() }
            if flags & 0x08 == 0 { rotation = try s.main.rawDouble() }
            height = try s.main.rawDouble()
            if flags & 0x10 == 0 { width = try s.main.rawDouble() }
            value = try text()
            if flags & 0x20 == 0 { generation = Int(try s.main.bitShort()) }
            if flags & 0x40 == 0 { horizontal = Int(try s.main.bitShort()) }
            if flags & 0x80 == 0 { vertical = Int(try s.main.bitShort()) }
        }
        object.body.add(39, thickness)
        object.body.point(10, DwgPoint3(x: insertion.x, y: insertion.y, z: elevation))
        object.body.add(40, height)
        object.body.add(1, value)
        object.body.angle(50, rotation)
        object.body.add(41, width)
        object.body.angle(51, oblique)
        object.name(7, try handle())
        object.body.add(71, generation)
        object.body.add(72, horizontal)
        if let alignment { object.body.point(11, DwgPoint3(x: alignment.x, y: alignment.y, z: elevation)) }
        object.body.extrusion(extrusion)
        if !attribute {
            object.subclass("AcDbText")
            object.body.add(73, vertical)
            return
        }
        // Attributes: R2010 a version, R2018 a type (multiline ones aren't read yet), then the tag and flags.
        if r2010Plus { _ = try s.main.rawByte() }
        if r2018Plus, try s.main.rawByte() > 1 {
            throw DwgError.invalid("a multiline attribute")
        }
        let tag = try text()
        _ = try s.main.bitShort()
        let flags = Int(try s.main.rawByte())
        if r2007Plus { _ = try s.main.bit() }
        var prompt = ""
        if definition {
            if r2010Plus { _ = try s.main.rawByte() }
            prompt = try text()
        }
        object.subclass(definition ? "AcDbAttributeDefinition" : "AcDbAttribute")
        if definition { object.body.add(3, prompt) }
        object.body.add(2, tag)
        object.body.add(70, flags)
        object.body.add(74, vertical)
    }

    mutating func readInsert(multiple: Bool) throws {
        object.subclass(multiple ? "AcDbMInsertBlock" : "AcDbBlockReference")
        let insertion = try s.main.point3BD()
        var scale = DwgPoint3(x: 1, y: 1, z: 1)
        if r13to14 {
            scale = try s.main.point3BD()
        } else {
            switch try s.main.bitPair() {
            case 0:
                scale.x = try s.main.rawDouble()
                scale.y = try s.main.bitDouble(default: scale.x)
                scale.z = try s.main.bitDouble(default: scale.x)
            case 1:
                scale.y = try s.main.bitDouble(default: 1)
                scale.z = try s.main.bitDouble(default: 1)
            case 2:
                let value = try s.main.rawDouble()
                scale = DwgPoint3(x: value, y: value, z: value)
            default:
                break
            }
        }
        let rotation = try s.main.bitDouble()
        let extrusion = try s.main.point3BD()
        let hasAttributes = try s.main.bit()
        var owned = 0
        if r2004Plus && hasAttributes { owned = Int(try s.main.bitLong()) }
        guard owned >= 0, owned < 10_000_000 else { throw DwgError.invalid("\(owned) attributes") }
        if hasAttributes { object.body.add(66, 1) }
        object.name(2, try handle())
        object.body.point(10, insertion)
        object.body.add(41, scale.x)
        object.body.add(42, scale.y)
        object.body.add(43, scale.z)
        object.body.angle(50, rotation)
        if multiple {
            object.body.add(70, Int(UInt16(bitPattern: try s.main.bitShort())))
            object.body.add(71, Int(UInt16(bitPattern: try s.main.bitShort())))
            object.body.add(44, try s.main.bitDouble())
            object.body.add(45, try s.main.bitDouble())
        }
        object.body.extrusion(extrusion)
        guard hasAttributes else { return }
        if r2004Plus {
            for _ in 0..<owned { object.entries.append(try handle()) }
        } else {
            object.first = try handle()
            object.last = try handle()
        }
        object.refs["seqend"] = try handle()
    }

    /// POLYLINE: 2D, 3D, a polyface or a mesh, by its number.
    mutating func readPolyline(_ number: Int) throws {
        var flags = 0
        var counts: [Int: Int] = [:]
        switch number {
        case 15:
            object.subclass("AcDb2dPolyline")
            flags = Int(try s.main.bitShort())
            let curve = Int(try s.main.bitShort())
            let startWidth = try s.main.bitDouble(), endWidth = try s.main.bitDouble()
            let thickness = try s.main.thickness()
            let elevation = try s.main.bitDouble()
            object.body.point(10, DwgPoint3(x: 0, y: 0, z: elevation))
            object.body.add(39, thickness)
            object.body.add(70, flags)
            object.body.add(40, startWidth)
            object.body.add(41, endWidth)
            object.body.add(75, curve)
            object.body.extrusion(try s.main.extrusion())
        case 16:
            object.subclass("AcDb3dPolyline")
            let curve = try s.main.rawByte()
            flags = 8
            if curve & 3 != 0 { flags |= 4 }
            if try s.main.rawByte() & 1 != 0 { flags |= 1 }
            object.body.point(10, DwgPoint3.zero)
            object.body.add(70, flags)
            if curve & 1 != 0 { object.body.add(75, 5) } else if curve & 2 != 0 { object.body.add(75, 6) }
        case 29:
            object.subclass("AcDbPolyFaceMesh")
            counts[71] = Int(try s.main.bitShort())
            counts[72] = Int(try s.main.bitShort())
            object.body.point(10, DwgPoint3.zero)
            object.body.add(70, 64)
            object.body.add(71, counts[71]!)
            object.body.add(72, counts[72]!)
        default:
            object.subclass("AcDbPolygonMesh")
            flags = Int(try s.main.bitShort()) | 16
            let curve = Int(try s.main.bitShort())
            object.body.point(10, DwgPoint3.zero)
            object.body.add(70, flags)
            for code in 71...74 { object.body.add(code, Int(try s.main.bitShort())) }
            object.body.add(75, curve)
        }
        if r2004Plus {
            let owned = Int(try s.main.bitLong())
            guard owned >= 0, owned < 10_000_000 else { throw DwgError.invalid("\(owned) vertices") }
            for _ in 0..<owned { object.entries.append(try handle()) }
        } else {
            object.first = try handle()
            object.last = try handle()
        }
        object.refs["seqend"] = try handle()
    }

    /// VERTEX: a 2D polyline's, a 3D one's, a mesh's or a polyface's vertex, or a polyface's face.
    mutating func readVertex(_ number: Int) throws {
        object.subclass("AcDbVertex")
        switch number {
        case 10:
            object.subclass("AcDb2dVertex")
            let flags = Int(try s.main.rawByte())
            let point = try s.main.point3BD()
            var startWidth = try s.main.bitDouble(), endWidth = startWidth
            if startWidth < 0 {
                startWidth = -startWidth
                endWidth = startWidth
            } else {
                endWidth = try s.main.bitDouble()
            }
            let bulge = try s.main.bitDouble()
            if r2010Plus { _ = try s.main.bitLong() }
            let tangent = try s.main.bitDouble()
            object.body.point(10, point)
            object.body.add(40, startWidth)
            object.body.add(41, endWidth)
            object.body.add(42, bulge)
            object.body.add(70, flags)
            object.body.angle(50, tangent)
        case 14:
            object.subclass("AcDbFaceRecord")
            object.body.point(10, DwgPoint3.zero)
            object.body.add(70, 128)
            for code in 71...74 { object.body.add(code, Int(try s.main.bitShort())) }
        default:
            object.subclass(number == 11 ? "AcDb3dPolylineVertex" : number == 12 ? "AcDbPolygonMeshVertex"
                                : "AcDbPolyFaceMeshVertex")
            var flags = Int(try s.main.rawByte())
            flags |= number == 11 ? 32 : number == 12 ? 64 : 192
            object.body.point(10, try s.main.point3BD())
            object.body.add(70, flags)
        }
    }

    /// An entity whose own data isn't read: its type and common data only.
    mutating func readOtherEntity() throws {}

    // MARK: Objects

    mutating func readNonEntity(_ number: Int) throws {
        try readCommonNonEntityData()
        switch object.type {
        case "BLOCK_CONTROL", "LAYER_CONTROL", "STYLE_CONTROL", "LTYPE_CONTROL", "VIEW_CONTROL", "UCS_CONTROL",
             "VPORT_CONTROL", "APPID_CONTROL", "DIMSTYLE_CONTROL", "VP_ENT_HDR_CONTROL":
            let count = Int(try s.main.bitLong())
            guard count >= 0, count < 10_000_000 else { throw DwgError.invalid("a table of \(count)") }
            for _ in 0..<count { object.entries.append(try handle()) }
            if object.type == "BLOCK_CONTROL" {
                object.refs["model"] = try handle()
                object.refs["paper"] = try handle()
            } else if object.type == "LTYPE_CONTROL" {
                object.refs["byLayer"] = try handle()
                object.refs["byBlock"] = try handle()
            }
        case "BLOCK_RECORD": try readBlockRecord()
        case "LAYER": try readLayer()
        case "STYLE": try readStyle()
        case "LTYPE": try readLinetype()
        case "DIMSTYLE": try readDimensionStyle()
        case "APPID":
            object.name = try text()
            object.flags = try readXrefDependence()
        case "DICTIONARY", "ACDBDICTIONARYWDFLT": try readDictionary()
        case "LAYOUT": try readLayout()
        case "IMAGEDEF":
            _ = try s.main.bitLong()
            let size = try s.main.point2RD()
            object.subclass("AcDbRasterImageDef")
            object.body.add(1, try text())
            object.body.point(10, size)
            object.body.add(280, try s.main.bit())
            object.body.add(281, Int(try s.main.rawByte()))
            object.body.point(11, try s.main.point2RD())
        case "XRECORD": try readXRecord()
        case "DBCOLOR": object.color = try s.cmColor()
        default:
            break
        }
    }

    mutating func readBlockRecord() throws {
        object.name = try text()
        var flags = try readXrefDependence()
        if try s.main.bit() { flags |= 1 }
        if try s.main.bit() { flags |= 2 }
        if try s.main.bit() { flags |= 4 }
        if try s.main.bit() { flags |= 8 }
        if r2000Plus, try s.main.bit() { flags |= 32 }
        var owned = 0
        if r2004Plus && flags & 12 == 0 { owned = Int(try s.main.bitLong()) }
        object.point = try s.main.point3BD()
        object.text = try text()
        var inserts = 0
        if r2000Plus {
            while try s.main.rawByte() != 0 { inserts += 1 }
            object.description = try text()
            let preview = Int(try s.main.bitLong())
            guard preview >= 0, preview * 8 <= s.main.remaining else { throw DwgError.truncated }
            try s.main.seek(bit: s.main.position + preview * 8)
        }
        if r2007Plus {
            _ = try s.main.bitShort()
            _ = try s.main.bit()
            _ = try s.main.rawByte()
        }
        object.flags = flags
        _ = try handle()
        object.refs["begin"] = try handle()
        if !r2004Plus && flags & 12 == 0 {
            object.first = try handle()
            object.last = try handle()
        }
        if r2004Plus {
            guard owned >= 0, owned < 100_000_000 else { throw DwgError.invalid("\(owned) entities") }
            for _ in 0..<owned { object.entries.append(try handle()) }
        }
        object.refs["end"] = try handle()
        if r2000Plus {
            for _ in 0..<inserts { _ = try handle() }
            object.refs["layout"] = try handle()
        }
    }

    mutating func readLayer() throws {
        object.name = try text()
        var flags = try readXrefDependence()
        var isOn = true
        var isPlotted = true
        var lineweight = DwgLineweight.standard
        if r13to14 {
            if try s.main.bit() { flags |= 1 }
            isOn = !(try s.main.bit())
            if try s.main.bit() { flags |= 2 }
            if try s.main.bit() { flags |= 4 }
        } else {
            let values = Int(try s.main.bitShort())
            if values & 1 != 0 { flags |= 1 }
            isOn = values & 2 == 0
            if values & 4 != 0 { flags |= 2 }
            if values & 8 != 0 { flags |= 4 }
            isPlotted = values & 16 != 0
            lineweight = DwgLineweights.lineweight(index: (values & 0x3E0) >> 5)
        }
        var color = try s.cmColor()
        if color.index < 0 { isOn = false }
        color.index = abs(color.index)
        _ = try handle()
        if r2000Plus { _ = try handle() }
        if r2007Plus { _ = try handle() }
        let linetype = try handle()
        object.subclass("AcDbLayerTableRecord")
        object.body.add(2, object.name)
        object.body.add(70, flags)
        object.body.add(62, isOn ? color.index : -color.index)
        if let rgb = color.rgb { object.body.add(420, Int(rgb)) }
        if let name = color.name { object.body.add(430, name) }
        object.name(6, linetype)
        if r2000Plus {
            object.body.add(290, isPlotted)
            object.body.add(370, lineweight.rawValue)
        }
    }

    mutating func readStyle() throws {
        object.name = try text()
        var flags = try readXrefDependence()
        if try s.main.bit() { flags |= 1 }
        if try s.main.bit() { flags |= 4 }
        let height = try s.main.bitDouble()
        let width = try s.main.bitDouble()
        let oblique = try s.main.bitDouble()
        let generation = Int(try s.main.rawByte())
        let lastHeight = try s.main.bitDouble()
        let font = try text()
        let bigFont = try text()
        object.subclass("AcDbTextStyleTableRecord")
        object.body.add(2, object.name)
        object.body.add(70, flags)
        object.body.add(40, height)
        object.body.add(41, width)
        object.body.angle(50, oblique)
        object.body.add(71, generation)
        object.body.add(42, lastHeight)
        object.body.add(3, font)
        object.body.add(4, bigFont)
    }

    mutating func readLinetype() throws {
        object.name = try text()
        let flags = try readXrefDependence()
        let description = try text()
        let length = try s.main.bitDouble()
        let alignment = Int(try s.main.rawByte())
        let count = Int(try s.main.rawByte())
        var dashes = [(length: Double, shape: Int, offset: DwgPoint2, scale: Double, rotation: Double, flags: Int)]()
        for _ in 0..<count {
            let length = try s.main.bitDouble()
            let shape = Int(try s.main.bitShort())
            let offset = DwgPoint2(x: try s.main.rawDouble(), y: try s.main.rawDouble())
            let scale = try s.main.bitDouble()
            let rotation = try s.main.bitDouble()
            let flags = Int(try s.main.bitShort())
            dashes.append((length, shape, offset, scale, rotation, flags))
        }
        let hasText = dashes.contains { $0.flags & 2 != 0 }
        var area = [UInt8]()
        if version <= .r2004 { area = try s.main.rawBytes(256) }
        if r2007Plus && hasText { area = try s.main.rawBytes(512) }
        _ = try handle()
        object.subclass("AcDbLinetypeTableRecord")
        object.body.add(2, object.name)
        object.body.add(70, flags)
        object.body.add(3, description)
        object.body.add(72, alignment)
        object.body.add(73, count)
        object.body.add(40, length)
        for dash in dashes {
            let style = try handle()
            object.body.add(49, dash.length)
            object.body.add(74, dash.flags)
            guard dash.flags != 0 else { continue }
            let isText = dash.flags & 2 != 0
            object.body.add(75, isText ? 0 : dash.shape)
            object.body.handle(340, style)
            object.body.add(46, dash.scale)
            object.body.angle(50, dash.rotation)
            object.body.add(44, dash.offset.x)
            object.body.add(45, dash.offset.y)
            if isText { object.body.add(9, Self.linetypeText(area, at: dash.shape, encoding: encoding)) }
        }
    }

    /// A linetype's text, from its text area: NUL-ended, in the codepage, or UTF-16 where it looks to be.
    static func linetypeText(_ area: [UInt8], at offset: Int, encoding: String.Encoding) -> String {
        guard offset >= 0, offset < area.count else { return "" }
        var utf16 = offset + 1 < area.count
        var sawText = false
        var index = offset
        while utf16, index + 1 < area.count {
            if area[index] == 0 && area[index + 1] == 0 { break }
            if area[index + 1] != 0 { utf16 = false }
            if area[index] != 0 { sawText = true }
            index += 2
        }
        if utf16 && sawText {
            var units = [UInt16]()
            var i = offset
            while i + 1 < area.count, area[i] != 0 || area[i + 1] != 0 {
                units.append(UInt16(area[i]) | UInt16(area[i + 1]) << 8)
                i += 2
            }
            return String(decoding: units, as: UTF16.self)
        }
        let end = area[offset...].firstIndex(of: 0) ?? area.count
        let bytes = Array(area[offset..<end])
        return String(bytes: bytes, encoding: encoding) ?? String(decoding: bytes, as: UTF8.self)
    }

    mutating func readDictionary() throws {
        let count = Int(try s.main.bitLong())
        guard count >= 0, count < 10_000_000 else { throw DwgError.invalid("a dictionary of \(count)") }
        if version == .r14 { _ = try s.main.rawByte() }
        var cloning = 1, hardOwner = 0
        if r2000Plus {
            cloning = Int(try s.main.bitShort())
            hardOwner = Int(try s.main.rawByte())
        }
        object.subclass("AcDbDictionary")
        if hardOwner != 0 { object.body.add(280, hardOwner) }
        object.body.add(281, cloning)
        for _ in 0..<count {
            let name = try text()
            let entry = try handle()
            guard entry != 0, !name.isEmpty else { continue }
            object.body.add(3, name)
            object.body.handle(hardOwner != 0 ? 360 : 350, entry)
        }
    }

    mutating func readLayout() throws {
        object.subclass("AcDbPlotSettings")
        try readPlotSettings()
        object.subclass("AcDbLayout")
        object.body.add(1, try text())
        let tab = Int(try s.main.bitLong())
        object.body.add(70, Int(try s.main.bitShort()))
        object.body.add(71, tab)
        let origin = try s.main.point3BD()
        let limitsMin = try s.main.point2RD()
        let limitsMax = try s.main.point2RD()
        let base = try s.main.point3BD()
        let xAxis = try s.main.point3BD()
        let yAxis = try s.main.point3BD()
        let elevation = try s.main.bitDouble()
        let orthographic = Int(try s.main.bitShort())
        let extentsMin = try s.main.point3BD()
        let extentsMax = try s.main.point3BD()
        object.body.point(10, limitsMin)
        object.body.point(11, limitsMax)
        object.body.point(12, base)
        object.body.point(14, extentsMin)
        object.body.point(15, extentsMax)
        object.body.add(146, elevation)
        object.body.point(13, origin)
        object.body.point(16, xAxis)
        object.body.point(17, yAxis)
        object.body.add(76, orthographic)
        var viewports = 0
        if r2004Plus { viewports = Int(try s.main.bitLong()) }
        object.body.handle(330, try handle())
        object.body.handle(331, try handle())
        _ = try handle()
        _ = try handle()
        // 2004 and later: its viewports.
        for _ in 0..<max(0, viewports) { object.entries.append(try handle()) }
    }

    mutating func readPlotSettings() throws {
        object.body.add(1, try text())
        object.body.add(2, try text())
        let flags = Int(try s.main.bitShort())
        for code in 40...45 { object.body.add(code, try s.main.bitDouble()) }
        object.body.add(4, try text())
        object.body.add(46, try s.main.bitDouble())
        object.body.add(47, try s.main.bitDouble())
        let units = Int(try s.main.bitShort())
        let rotation = Int(try s.main.bitShort())
        let type = Int(try s.main.bitShort())
        object.body.add(48, try s.main.bitDouble())
        object.body.add(49, try s.main.bitDouble())
        object.body.add(140, try s.main.bitDouble())
        object.body.add(141, try s.main.bitDouble())
        if version <= .r2000 { object.body.add(6, try text()) }
        object.body.add(142, try s.main.bitDouble())
        object.body.add(143, try s.main.bitDouble())
        object.body.add(7, try text())
        object.body.add(70, flags)
        object.body.add(72, units)
        object.body.add(73, rotation)
        object.body.add(74, type)
        object.body.add(75, Int(try s.main.bitShort()))
        object.body.add(147, try s.main.bitDouble())
        object.body.point(148, try s.main.point2BD())
        if r2004Plus {
            object.body.add(76, Int(try s.main.bitShort()))
            object.body.add(77, Int(try s.main.bitShort()))
            object.body.add(78, Int(try s.main.bitShort()))
            _ = try handle()
        }
        if r2007Plus { _ = try handle() }
    }
}

extension DwgObjectReader {
    /// DIMSTYLE: its variables, as DIMSTYLE's DXF groups; its handles (340 to 347) in hex.
    mutating func readDimensionStyle() throws {
        object.name = try text()
        let flags = try readXrefDependence()
        object.subclass("AcDbDimStyleTableRecord")
        object.body.add(2, object.name)
        object.body.add(70, flags)
        var g = DwgGroupBuilder()
        var handles = [Int: UInt64]()
        if s.version <= .r14 {
            g.add(71, try s.main.bitAsShort())  // DIMTOL
            g.add(72, try s.main.bitAsShort())  // DIMLIM
            g.add(73, try s.main.bitAsShort())  // DIMTIH
            g.add(74, try s.main.bitAsShort())  // DIMTOH
            g.add(75, try s.main.bitAsShort())  // DIMSE1
            g.add(76, try s.main.bitAsShort())  // DIMSE2
            g.add(170, try s.main.bitAsShort())  // DIMALT
            g.add(172, try s.main.bitAsShort())  // DIMTOFL
            g.add(173, try s.main.bitAsShort())  // DIMSAH
            g.add(174, try s.main.bitAsShort())  // DIMTIX
            g.add(175, try s.main.bitAsShort())  // DIMSOXD
            g.add(171, try s.main.rawByte())  // DIMALTD
            g.add(78, try s.main.rawByte())  // DIMZIN
            g.add(281, try s.main.bitAsShort())  // DIMSD1
            g.add(282, try s.main.bitAsShort())  // DIMSD2
            g.add(283, try s.main.rawByte())  // DIMTOLJ
            g.add(280, try s.main.rawByte())  // DIMJUST
            g.add(287, try s.main.rawByte())  // DIMFIT
            g.add(288, try s.main.bitAsShort())  // DIMUPT
            g.add(284, try s.main.rawByte())  // DIMTZIN
            g.add(285, try s.main.rawByte())  // DIMALTZ
            g.add(286, try s.main.rawByte())  // DIMALTTZ
            g.add(77, try s.main.rawByte())  // DIMTAD
            g.add(270, try s.main.bitShort())  // DIMUNIT
            g.add(275, try s.main.bitShort())  // DIMAUNIT
            g.add(271, try s.main.bitShort())  // DIMDEC
            g.add(272, try s.main.bitShort())  // DIMTDEC
            g.add(273, try s.main.bitShort())  // DIMALTU
            g.add(274, try s.main.bitShort())  // DIMALTTD
            g.add(40, try s.main.bitDouble())  // DIMSCALE
            g.add(41, try s.main.bitDouble())  // DIMASZ
            g.add(42, try s.main.bitDouble())  // DIMEXO
            g.add(43, try s.main.bitDouble())  // DIMDLI
            g.add(44, try s.main.bitDouble())  // DIMEXE
            g.add(45, try s.main.bitDouble())  // DIMRND
            g.add(46, try s.main.bitDouble())  // DIMDLE
            g.add(47, try s.main.bitDouble())  // DIMTP
            g.add(48, try s.main.bitDouble())  // DIMTM
            g.add(140, try s.main.bitDouble())  // DIMTXT
            g.add(141, try s.main.bitDouble())  // DIMCEN
            g.add(142, try s.main.bitDouble())  // DIMTSZ
            g.add(143, try s.main.bitDouble())  // DIMALTF
            g.add(144, try s.main.bitDouble())  // DIMLFAC
            g.add(145, try s.main.bitDouble())  // DIMTVP
            g.add(146, try s.main.bitDouble())  // DIMTFAC
            g.add(147, try s.main.bitDouble())  // DIMGAP
            g.add(3, try s.text())  // DIMPOST
            g.add(4, try s.text())  // DIMAPOST
            g.add(5, try s.text())  // DIMBLK
            g.add(6, try s.text())  // DIMBLK1
            g.add(7, try s.text())  // DIMBLK2
            g.add(176, try s.main.bitShort())  // DIMCLRD
            g.add(177, try s.main.bitShort())  // DIMCLRE
            g.add(178, try s.main.bitShort())  // DIMCLRT
        }
        if s.version >= .r2000 {
            g.add(3, try s.text())  // DIMPOST
            g.add(4, try s.text())  // DIMAPOST
            g.add(40, try s.main.bitDouble())  // DIMSCALE
            g.add(41, try s.main.bitDouble())  // DIMASZ
            g.add(42, try s.main.bitDouble())  // DIMEXO
            g.add(43, try s.main.bitDouble())  // DIMDLI
            g.add(44, try s.main.bitDouble())  // DIMEXE
            g.add(45, try s.main.bitDouble())  // DIMRND
            g.add(46, try s.main.bitDouble())  // DIMDLE
            g.add(47, try s.main.bitDouble())  // DIMTP
            g.add(48, try s.main.bitDouble())  // DIMTM
        }
        if s.version >= .r2007 {
            g.add(49, try s.main.bitDouble())  // DIMFXL
            g.add(50, try s.main.bitDouble())  // DIMJOGANG
            g.add(69, try s.main.bitShort())  // DIMTFILL
            _ = try s.cmColor().index  // DIMTFILLCLR CMC 70
        }
        if s.version >= .r2000 {
            g.add(71, try s.main.bitAsShort())  // DIMTOL
            g.add(72, try s.main.bitAsShort())  // DIMLIM
            g.add(73, try s.main.bitAsShort())  // DIMTIH
            g.add(74, try s.main.bitAsShort())  // DIMTOH
            g.add(75, try s.main.bitAsShort())  // DIMSE1
            g.add(76, try s.main.bitAsShort())  // DIMSE2
            g.add(77, try s.main.bitShort())  // DIMTAD
            g.add(78, try s.main.bitShort())  // DIMZIN
            g.add(79, try s.main.bitShort())  // DIMAZIN
        }
        if s.version >= .r2007 {
            g.add(90, try s.main.bitShort())  // DIMARCSYM
        }
        if s.version >= .r2000 {
            g.add(140, try s.main.bitDouble())  // DIMTXT
            g.add(141, try s.main.bitDouble())  // DIMCEN
            g.add(142, try s.main.bitDouble())  // DIMTSZ
            g.add(143, try s.main.bitDouble())  // DIMALTF
            g.add(144, try s.main.bitDouble())  // DIMLFAC
            g.add(145, try s.main.bitDouble())  // DIMTVP
            g.add(146, try s.main.bitDouble())  // DIMTFAC
            g.add(147, try s.main.bitDouble())  // DIMGAP
            g.add(148, try s.main.bitDouble())  // DIMALTRND
            g.add(170, try s.main.bitAsShort())  // DIMALT
            g.add(171, try s.main.bitShort())  // DIMALTD
            g.add(172, try s.main.bitAsShort())  // DIMTOFL
            g.add(173, try s.main.bitAsShort())  // DIMSAH
            g.add(174, try s.main.bitAsShort())  // DIMTIX
            g.add(175, try s.main.bitAsShort())  // DIMSOXD
            g.add(176, try s.cmColor().index)  // DIMCLRD
            g.add(177, try s.cmColor().index)  // DIMCLRE
            g.add(178, try s.cmColor().index)  // DIMCLRT
            g.add(179, try s.main.bitShort())  // DIMADEC
            g.add(271, try s.main.bitShort())  // DIMDEC
            g.add(272, try s.main.bitShort())  // DIMTDEC
            g.add(273, try s.main.bitShort())  // DIMALTU
            g.add(274, try s.main.bitShort())  // DIMALTTD
            g.add(275, try s.main.bitShort())  // DIMAUNIT
            g.add(276, try s.main.bitShort())  // DIMFRAC
            g.add(277, try s.main.bitShort())  // DIMLUNIT
            g.add(278, try s.main.bitShort())  // DIMDSEP
            g.add(279, try s.main.bitShort())  // DIMTMOVE
            g.add(280, try s.main.bitShort())  // DIMJUST
            g.add(281, try s.main.bitAsShort())  // DIMSD1
            g.add(282, try s.main.bitAsShort())  // DIMSD2
            g.add(283, try s.main.bitShort())  // DIMTOLJ
            g.add(284, try s.main.bitShort())  // DIMTZIN
            g.add(285, try s.main.bitShort())  // DIMALTZ
            g.add(286, try s.main.bitShort())  // DIMALTTZ
            g.add(288, try s.main.bitAsShort())  // DIMUPT
            g.add(287, try s.main.bitShort())  // DIMFIT
        }
        if s.version >= .r2007 {
            g.add(290, try s.main.bitAsShort())  // DIMFXLON
        }
        if s.version >= .r2010 {
            g.add(295, try s.main.bitAsShort())  // DIMTXTDIRECTION
            _ = try s.main.bitDouble()  // DIMALTMZF BD ?
            _ = try s.text()  // DIMALTMZS T ?
            _ = try s.main.bitDouble()  // DIMMZF BD ?
            _ = try s.text()  // DIMMZS T ?
        }
        if s.version >= .r2000 {
            g.add(371, try s.main.bitShort())  // DIMLWD
            g.add(372, try s.main.bitShort())  // DIMLWE
        }
        _ = try s.main.bitAsShort()  // Unknown B 70 Seems to set the 0 - bit(1) of the 70 - group.
        _ = try s.handle()  // External reference block handle(hard pointer)
        handles[340] = try s.handle()  // 340
        if s.version >= .r2000 {
            handles[341] = try s.handle()  // 341
            handles[342] = try s.handle()  // 342
            handles[343] = try s.handle()  // 343
            handles[344] = try s.handle()  // 344
        }
        if s.version >= .r2007 {
            handles[345] = try s.handle()  // 345
            handles[346] = try s.handle()  // 346
            handles[347] = try s.handle()  // 347
        }
        object.body.groups += g.groups
        for code in handles.keys.sorted() { object.body.handle(code, handles[code]!) }
    }
}

extension DwgObjectReader {
    mutating func readLightweightPolyline() throws {
        object.subclass("AcDbPolyline")
        let flags = Int(try s.main.bitShort())
        var constantWidth = 0.0, elevation = 0.0, thickness = 0.0
        var extrusion = DwgPoint3.zAxis
        if flags & 4 != 0 { constantWidth = try s.main.bitDouble() }
        if flags & 8 != 0 { elevation = try s.main.bitDouble() }
        if flags & 2 != 0 { thickness = try s.main.bitDouble() }
        if flags & 1 != 0 { extrusion = try s.main.point3BD() }
        let count = Int(try s.main.bitLong())
        let bulges = flags & 0x10 != 0 ? Int(try s.main.bitLong()) : 0
        let ids = flags & 0x400 != 0 ? Int(try s.main.bitLong()) : 0
        let widths = flags & 0x20 != 0 ? Int(try s.main.bitLong()) : 0
        for value in [count, bulges, ids, widths] where value < 0 || value * 2 > s.main.remaining {
            throw DwgError.invalid("a polyline of \(value) vertices")
        }
        var points = [DwgPoint2]()
        if r13to14 {
            for _ in 0..<count { points.append(try s.main.point2RD()) }
        } else if count > 0 {
            points.append(try s.main.point2RD())
            for _ in 1..<count { points.append(try s.main.point2DD(default: points.last!)) }
        }
        var bulge = [Double](repeating: 0, count: count)
        var startWidth = [Double](repeating: 0, count: count), endWidth = startWidth
        for index in 0..<bulges {
            let value = try s.main.bitDouble()
            if index < count { bulge[index] = value }
        }
        for _ in 0..<ids { _ = try s.main.bitLong() }
        for index in 0..<widths {
            let start = try s.main.bitDouble(), end = try s.main.bitDouble()
            if index < count {
                startWidth[index] = start
                endWidth[index] = end
            }
        }
        var dxfFlags = 0
        if flags & 0x200 != 0 { dxfFlags |= 1 }
        if flags & 0x100 != 0 { dxfFlags |= 128 }
        object.body.add(90, count)
        object.body.add(70, dxfFlags)
        object.body.add(43, constantWidth)
        object.body.add(38, elevation)
        object.body.add(39, thickness)
        for index in 0..<count {
            object.body.point(10, points[index])
            object.body.add(40, startWidth[index])
            object.body.add(41, endWidth[index])
            object.body.add(42, bulge[index])
        }
        object.body.extrusion(extrusion)
    }

    mutating func readMText() throws {
        object.subclass("AcDbMText")
        let insertion = try s.main.point3BD()
        let extrusion = try s.main.point3BD()
        let direction = try s.main.point3BD()
        let width = try s.main.bitDouble()
        var rectangleHeight: Double?
        if r2007Plus { rectangleHeight = try s.main.bitDouble() }
        let height = try s.main.bitDouble()
        let attachment = Int(try s.main.bitShort())
        let drawingDirection = Int(try s.main.bitShort())
        _ = try s.main.bitDouble()
        _ = try s.main.bitDouble()
        let value = try text()
        object.body.point(10, insertion)
        object.body.add(40, height)
        object.body.add(41, width)
        if let rectangleHeight { object.body.add(46, rectangleHeight) }
        object.body.add(71, attachment)
        object.body.add(72, drawingDirection)
        object.body.add(1, value)
        object.name(7, try handle())
        object.body.extrusion(extrusion)
        object.body.point(11, direction)
        if r2000Plus {
            object.body.add(73, Int(try s.main.bitShort()))
            object.body.add(44, try s.main.bitDouble())
            _ = try s.main.bit()
        }
        if r2004Plus {
            let background = Int(try s.main.bitLong())
            object.body.add(90, background)
            if background & 1 != 0 || version > .r2013 && background & 0x10 != 0 {
                object.body.add(45, try s.main.bitDouble())
                object.body.color(63, try s.cmColor(), rgbCode: 421, nameCode: 431)
                object.body.add(441, try s.main.bitLong())
            }
        }
    }

    mutating func readSpline() throws {
        object.subclass("AcDbSpline")
        var scenario = Int(try s.main.bitLong())
        if r2013Plus {
            let flags1 = Int(try s.main.bitLong())
            let knotParameter = Int(try s.main.bitLong())
            scenario = knotParameter == 15 || flags1 & 8 == 0 ? 1 : 2
        }
        let degree = Int(try s.main.bitLong())
        var flags = 0
        var knots = 0, controls = 0, fits = 0
        var weighted = false
        var tolerances = [Int: Double]()
        var tangents = [Int: DwgPoint3]()
        if scenario == 2 {
            tolerances[44] = try s.main.bitDouble()
            tangents[12] = try s.main.point3BD()
            tangents[13] = try s.main.point3BD()
            fits = Int(try s.main.bitLong())
        } else {
            if try s.main.bit() { flags |= 4 }
            if try s.main.bit() { flags |= 1 }
            if try s.main.bit() { flags |= 2 }
            tolerances[42] = try s.main.bitDouble()
            tolerances[43] = try s.main.bitDouble()
            knots = Int(try s.main.bitLong())
            controls = Int(try s.main.bitLong())
            weighted = try s.main.bit()
        }
        for value in [knots, controls, fits] where value < 0 || value > s.main.remaining {
            throw DwgError.invalid("a spline of \(value) points")
        }
        var knotValues = [Double](), points = [DwgPoint3](), weights = [Double](), fitPoints = [DwgPoint3]()
        for _ in 0..<knots { knotValues.append(try s.main.bitDouble()) }
        for _ in 0..<controls {
            points.append(try s.main.point3BD())
            if weighted { weights.append(try s.main.bitDouble()) }
        }
        for _ in 0..<fits { fitPoints.append(try s.main.point3BD()) }
        if weighted { flags |= 4 }
        // Planar (8): DXF says so of a spline whose points are in a plane, which DWG doesn't keep. (Linear, 16, a
        // DXF says of some splines in a line and not others, so it isn't guessed.)
        if Self.flatness(points.isEmpty ? fitPoints : points) != .neither { flags |= 8 }
        object.body.add(70, flags)
        object.body.add(71, degree)
        object.body.add(72, knots)
        object.body.add(73, controls)
        object.body.add(74, fits)
        for code in [42, 43, 44] { if let value = tolerances[code] { object.body.add(code, value) } }
        for code in [12, 13] { if let value = tangents[code] { object.body.point(code, value) } }
        for knot in knotValues { object.body.add(40, knot) }
        for weight in weights { object.body.add(41, weight) }
        for point in points { object.body.point(10, point) }
        for point in fitPoints { object.body.point(11, point) }
    }

    mutating func readHatch() throws {
        object.subclass("AcDbHatch")
        var gradient = DwgGroupBuilder()
        if r2004Plus {
            let isGradient = Int(try s.main.bitLong())
            let reserved = Int(try s.main.bitLong())
            let angle = try s.main.bitDouble()
            let shift = try s.main.bitDouble()
            let single = Int(try s.main.bitLong())
            let tint = try s.main.bitDouble()
            let count = Int(try s.main.bitLong())
            guard count >= 0, count < 1000 else { throw DwgError.invalid("\(count) gradient colours") }
            var colors = [(Double, DwgColor)]()
            for _ in 0..<count { colors.append((try s.main.bitDouble(), try s.cmColor())) }
            let name = try text()
            gradient.add(450, isGradient)
            gradient.add(451, reserved)
            gradient.add(452, single)
            gradient.add(453, count)
            for (value, color) in colors {
                gradient.add(463, value)
                gradient.add(63, color.index)
                if let rgb = color.rgb { gradient.add(421, Int(rgb)) }
            }
            gradient.add(460, angle)
            gradient.add(461, shift)
            gradient.add(462, tint)
            gradient.add(470, name)
        }
        let elevation = try s.main.bitDouble()
        let extrusion = try s.main.point3BD()
        object.body.point(10, DwgPoint3(x: 0, y: 0, z: elevation))
        object.body.extrusion(extrusion)
        object.body.add(2, try text())
        let solid = try s.main.bit()
        object.body.add(70, solid)
        object.body.add(71, try s.main.bit())
        let paths = Int(try s.main.bitLong())
        guard paths >= 0, paths <= s.main.remaining else { throw DwgError.invalid("\(paths) hatch paths") }
        object.body.add(91, paths)
        var derived = false
        for _ in 0..<paths {
            let flags = Int(try s.main.bitLong())
            if flags & 4 != 0 { derived = true }
            object.body.add(92, flags)
            if flags & 2 == 0 {
                let edges = Int(try s.main.bitLong())
                guard edges >= 0, edges <= s.main.remaining else { throw DwgError.invalid("\(edges) edges") }
                object.body.add(93, edges)
                for _ in 0..<edges { try readHatchEdge() }
            } else {
                let bulges = try s.main.bit()
                let closed = try s.main.bit()
                let count = Int(try s.main.bitLong())
                guard count >= 0, count <= s.main.remaining else { throw DwgError.invalid("\(count) vertices") }
                object.body.add(72, bulges)
                object.body.add(73, closed)
                object.body.add(93, count)
                for _ in 0..<count {
                    object.body.point(10, try s.main.point2RD())
                    if bulges { object.body.add(42, try s.main.bitDouble()) }
                }
            }
            let sources = Int(try s.main.bitLong())
            guard sources >= 0, sources <= s.main.remaining else { throw DwgError.invalid("\(sources) sources") }
            object.body.add(97, sources)
            for _ in 0..<sources { object.body.handle(330, try handle()) }
        }
        object.body.add(75, Int(try s.main.bitShort()))
        object.body.add(76, Int(try s.main.bitShort()))
        if !solid {
            object.body.angle(52, try s.main.bitDouble())
            object.body.add(41, try s.main.bitDouble())
            object.body.add(77, try s.main.bit())
            let lines = Int(try s.main.bitShort())
            object.body.add(78, lines)
            for _ in 0..<max(0, lines) {
                object.body.angle(53, try s.main.bitDouble())
                let base = try s.main.point2BD()
                let offset = try s.main.point2BD()
                object.body.add(43, base.x)
                object.body.add(44, base.y)
                object.body.add(45, offset.x)
                object.body.add(46, offset.y)
                let dashes = Int(try s.main.bitShort())
                object.body.add(79, dashes)
                for _ in 0..<max(0, dashes) { object.body.add(49, try s.main.bitDouble()) }
            }
        }
        if derived { object.body.add(47, try s.main.bitDouble()) }
        let seeds = Int(try s.main.bitLong())
        guard seeds >= 0, seeds <= s.main.remaining else { throw DwgError.invalid("\(seeds) seed points") }
        object.body.add(98, seeds)
        for _ in 0..<seeds { object.body.point(10, try s.main.point2RD()) }
        object.body.groups += gradient.groups
    }

    mutating func readHatchEdge() throws {
        let type = Int(try s.main.rawByte())
        object.body.add(72, type)
        switch type {
        case 1:
            object.body.point(10, try s.main.point2RD())
            object.body.point(11, try s.main.point2RD())
        case 2:
            object.body.point(10, try s.main.point2RD())
            object.body.add(40, try s.main.bitDouble())
            object.body.angle(50, try s.main.bitDouble())
            object.body.angle(51, try s.main.bitDouble())
            object.body.add(73, try s.main.bit())
        case 3:
            object.body.point(10, try s.main.point2RD())
            object.body.point(11, try s.main.point2RD())
            object.body.add(40, try s.main.bitDouble())
            object.body.angle(50, try s.main.bitDouble())
            object.body.angle(51, try s.main.bitDouble())
            object.body.add(73, try s.main.bit())
        case 4:
            let degree = Int(try s.main.bitLong())
            let rational = try s.main.bit()
            let periodic = try s.main.bit()
            let knots = Int(try s.main.bitLong())
            let controls = Int(try s.main.bitLong())
            for value in [knots, controls] where value < 0 || value > s.main.remaining {
                throw DwgError.invalid("a hatch spline of \(value) points")
            }
            object.body.add(94, degree)
            object.body.add(73, rational)
            object.body.add(74, periodic)
            object.body.add(95, knots)
            object.body.add(96, controls)
            for _ in 0..<knots { object.body.add(40, try s.main.bitDouble()) }
            for _ in 0..<controls {
                object.body.point(10, try s.main.point2RD())
                if rational { object.body.add(42, try s.main.bitDouble()) }
            }
            if r2010Plus {
                let fits = Int(try s.main.bitLong())
                guard fits >= 0, fits <= s.main.remaining else { throw DwgError.invalid("\(fits) fit points") }
                object.body.add(97, fits)
                if fits > 0 {
                    for _ in 0..<fits { object.body.point(11, try s.main.point2RD()) }
                    object.body.point(12, try s.main.point2RD())
                    object.body.point(13, try s.main.point2RD())
                }
            }
        default:
            throw DwgError.invalid("a hatch edge of type \(type)")
        }
    }

    /// DIMENSION, of each kind by its number: 20 ordinate, 21 linear, 22 aligned, 23 angular (3 points), 24 angular
    /// (2 lines), 25 radius, 26 diameter.
    mutating func readDimension(_ number: Int) throws {
        object.subclass("AcDbDimension")
        if r2010Plus { _ = try s.main.rawByte() }
        let extrusion = try s.main.point3BD()
        let middle = try s.main.point2RD()
        let elevation = try s.main.bitDouble()
        let flags1 = Int(try s.main.rawByte())
        let userText = try text()
        let textRotation = try s.main.bitDouble()
        let horizontal = try s.main.bitDouble()
        _ = try s.main.point3BD()
        _ = try s.main.bitDouble()
        var attachment = 5, lineSpacingStyle = 1, lineSpacing = 1.0
        var measurement: Double?
        if r2000Plus {
            attachment = Int(try s.main.bitShort())
            lineSpacingStyle = Int(try s.main.bitShort())
            lineSpacing = try s.main.bitDouble()
            measurement = try s.main.bitDouble()
        }
        if r2007Plus {
            _ = try s.main.bit()
            _ = try s.main.bit()
            _ = try s.main.bit()
        }
        let clone = try s.main.point2RD()
        var points = [(Int, DwgPoint3)]()
        var values = DwgGroupBuilder()
        var subclass = ""
        var type = 0
        switch number {
        case 20:
            type = 6
            subclass = "AcDbOrdinateDimension"
            points.append((10, try s.main.point3BD()))
            points.append((13, try s.main.point3BD()))
            points.append((14, try s.main.point3BD()))
            if try s.main.rawByte() & 1 != 0 { type |= 64 }
        case 21, 22:
            type = number == 21 ? 0 : 1
            subclass = "AcDbAlignedDimension"
            points.append((13, try s.main.point3BD()))
            points.append((14, try s.main.point3BD()))
            points.append((10, try s.main.point3BD()))
            let extensionRotation = try s.main.bitDouble()
            if number == 21 { values.angle(50, try s.main.bitDouble()) }
            values.angle(52, extensionRotation)
        case 23:
            type = 5
            subclass = "AcDb3PointAngularDimension"
            points.append((10, try s.main.point3BD()))
            points.append((13, try s.main.point3BD()))
            points.append((14, try s.main.point3BD()))
            points.append((15, try s.main.point3BD()))
        case 24:
            type = 2
            subclass = "AcDb2LineAngularDimension"
            let arc = try s.main.point2RD()
            points.append((16, DwgPoint3(x: arc.x, y: arc.y, z: elevation)))
            points.append((13, try s.main.point3BD()))
            points.append((14, try s.main.point3BD()))
            points.append((15, try s.main.point3BD()))
            points.append((10, try s.main.point3BD()))
        case 25, 26:
            type = number == 25 ? 4 : 3
            subclass = number == 25 ? "AcDbRadialDimension" : "AcDbDiametricDimension"
            if number == 25 {
                points.append((10, try s.main.point3BD()))
                points.append((15, try s.main.point3BD()))
            } else {
                points.append((15, try s.main.point3BD()))
                points.append((10, try s.main.point3BD()))
            }
            values.add(40, try s.main.bitDouble())
        default:
            break
        }
        if flags1 & 2 != 0 { type |= 32 }
        if flags1 & 1 == 0 { type |= 128 }
        let style = try handle()
        let block = try handle()
        object.name(2, block)
        for (code, point) in points where code == 10 { object.body.point(10, point) }
        object.body.point(11, DwgPoint3(x: middle.x, y: middle.y, z: elevation))
        object.body.point(12, DwgPoint3(x: clone.x, y: clone.y, z: elevation))
        object.body.add(70, type)
        object.body.add(71, attachment)
        object.body.add(72, lineSpacingStyle)
        object.body.add(41, lineSpacing)
        if let measurement { object.body.add(42, measurement) }
        object.body.add(1, userText)
        object.body.angle(53, textRotation)
        object.body.angle(51, horizontal)
        object.body.extrusion(extrusion)
        object.name(3, style)
        object.subclass(subclass)
        for (code, point) in points where code != 10 { object.body.point(code, point) }
        object.body.groups += values.groups
    }

    mutating func readLeader() throws {
        object.subclass("AcDbLeader")
        _ = try s.main.bit()
        let annotation = Int(try s.main.bitShort())
        let path = Int(try s.main.bitShort())
        let count = Int(try s.main.bitLong())
        guard count >= 0, count * 6 <= s.main.remaining else { throw DwgError.invalid("a leader of \(count) points") }
        var vertices = [DwgPoint3]()
        for _ in 0..<count { vertices.append(try s.main.point3BD()) }
        _ = try s.main.point3BD()
        let extrusion = try s.main.point3BD()
        let direction = try s.main.point3BD()
        let offset = try s.main.point3BD()
        if version >= .r14 { _ = try s.main.point3BD() }
        if r13to14 { _ = try s.main.bitDouble() }
        var height = 0.0, width = 0.0
        if version <= .r2007 {
            height = try s.main.bitDouble()
            width = try s.main.bitDouble()
        }
        let hook = try s.main.bit()
        let arrowhead = try s.main.bit()
        if r13to14 {
            _ = try s.main.bitShort()
            _ = try s.main.bitDouble()
            _ = try s.main.bit()
            _ = try s.main.bit()
            _ = try s.main.bitShort()
            _ = try s.main.bitShort()
            _ = try s.main.bit()
            _ = try s.main.bit()
        } else {
            _ = try s.main.bitShort()
            _ = try s.main.bit()
            _ = try s.main.bit()
        }
        let annotationHandle = try handle()
        let style = try handle()
        object.name(3, style)
        object.body.add(71, arrowhead)
        object.body.add(72, path)
        object.body.add(73, annotation)
        object.body.add(74, hook ? 1 : 0)
        object.body.add(75, 0)
        object.body.add(40, height)
        object.body.add(41, width)
        object.body.add(76, count)
        for vertex in vertices { object.body.point(10, vertex) }
        if annotationHandle != 0 { object.body.handle(340, annotationHandle) }
        object.body.extrusion(extrusion)
        object.body.point(211, direction)
        object.body.point(212, offset)
    }

    mutating func readViewport() throws {
        object.subclass("AcDbViewport")
        object.body.point(10, try s.main.point3BD())
        object.body.add(40, try s.main.bitDouble())
        object.body.add(41, try s.main.bitDouble())
        guard r2000Plus else {
            object.refs["header"] = try handle()
            return
        }
        let target = try s.main.point3BD()
        let direction = try s.main.point3BD()
        let twist = try s.main.bitDouble()
        let viewHeight = try s.main.bitDouble()
        let lens = try s.main.bitDouble()
        let front = try s.main.bitDouble()
        let back = try s.main.bitDouble()
        let snapAngle = try s.main.bitDouble()
        let center = try s.main.point2RD()
        let snapBase = try s.main.point2RD()
        let snapSpacing = try s.main.point2RD()
        let gridSpacing = try s.main.point2RD()
        let zoom = Int(try s.main.bitShort())
        if r2007Plus { object.body.add(61, Int(try s.main.bitShort())) }
        let frozen = Int(try s.main.bitLong())
        guard frozen >= 0, frozen <= s.main.remaining else { throw DwgError.invalid("\(frozen) frozen layers") }
        let status = Int(try s.main.bitLong())
        let styleSheet = try text()
        let render = Int(try s.main.rawByte())
        let ucsIcon = try s.main.bit()
        let ucsPerViewport = try s.main.bit()
        let ucsOrigin = try s.main.point3BD()
        let ucsX = try s.main.point3BD()
        let ucsY = try s.main.point3BD()
        let elevation = try s.main.bitDouble()
        let orthographic = Int(try s.main.bitShort())
        if r2004Plus { object.body.add(170, Int(try s.main.bitShort())) }
        if r2007Plus {
            object.body.add(292, try s.main.bit())
            object.body.add(282, Int(try s.main.rawByte()))
            object.body.add(141, try s.main.bitDouble())
            object.body.add(142, try s.main.bitDouble())
            _ = try s.cmColor()
        }
        object.body.point(12, center)
        object.body.point(13, snapBase)
        object.body.point(14, snapSpacing)
        object.body.point(15, gridSpacing)
        object.body.point(16, direction)
        object.body.point(17, target)
        object.body.add(42, lens)
        object.body.add(43, front)
        object.body.add(44, back)
        object.body.add(45, viewHeight)
        object.body.angle(50, snapAngle)
        object.body.angle(51, twist)
        object.body.add(72, zoom)
        for _ in 0..<frozen { object.body.handle(331, try handle()) }
        let clip = try handle()
        if clip != 0 { object.body.handle(340, clip) }
        object.body.add(90, status)
        object.body.add(1, styleSheet)
        object.body.add(281, render)
        object.body.add(71, ucsPerViewport)
        object.body.add(74, ucsIcon)
        object.body.point(110, ucsOrigin)
        object.body.point(111, ucsX)
        object.body.point(112, ucsY)
        object.body.add(79, orthographic)
        object.body.add(146, elevation)
    }

    /// IMAGE and WIPEOUT.
    mutating func readRaster() throws {
        object.subclass(object.type == "IMAGE" ? "AcDbRasterImage" : "AcDbWipeout")
        object.body.add(90, try s.main.bitLong())
        object.body.point(10, try s.main.point3BD())
        object.body.point(11, try s.main.point3BD())
        object.body.point(12, try s.main.point3BD())
        object.body.point(13, try s.main.point2RD())
        let display = Int(try s.main.bitShort())
        let clipping = try s.main.bit()
        let brightness = Int(try s.main.rawByte())
        let contrast = Int(try s.main.rawByte())
        let fade = Int(try s.main.rawByte())
        var inverted = false
        if r2010Plus { inverted = try s.main.bit() }
        let clipType = Int(try s.main.bitShort())
        var boundary = [DwgPoint2]()
        if clipType == 1 {
            boundary = [try s.main.point2RD(), try s.main.point2RD()]
        } else if clipType == 2 {
            let count = Int(try s.main.bitLong())
            guard count >= 0, count * 2 <= s.main.remaining else { throw DwgError.invalid("a clip of \(count)") }
            for _ in 0..<count { boundary.append(try s.main.point2RD()) }
        }
        let definition = try handle()
        let reactor = try handle()
        object.body.handle(340, definition)
        object.body.add(70, display)
        object.body.add(280, clipping)
        object.body.add(281, brightness)
        object.body.add(282, contrast)
        object.body.add(283, fade)
        object.body.handle(360, reactor)
        // DXF closes a polygon, its first vertex again at its end.
        if clipType == 2, let first = boundary.first, boundary.count > 2, boundary.last != first {
            boundary.append(first)
        }
        object.body.add(71, max(1, clipType))
        object.body.add(91, boundary.count)
        for point in boundary { object.body.point(14, point) }
        if r2010Plus { object.body.add(290, inverted) }
    }

    /// XRECORD: its groups, each a code and a value.
    mutating func readXRecord() throws {
        object.subclass("AcDbXrecord")
        let size = Int(try s.main.bitLong())
        let end = s.main.position + size * 8
        guard size >= 0, end <= s.main.end else { throw DwgError.truncated }
        var groups = DwgGroupBuilder()
        while s.main.position < end {
            let code = Int(try s.main.rawShort())
            switch code {
            case 0...4, 6...9, 100...102, 300...309, 410...419, 430...439, 470...479, 1000...1003:
                groups.add(code, try extendedText())
            case 5, 105, 320...329, 480...481:
                groups.add(code, try extendedText())
            case 10...39:
                groups.point(code, try s.main.point3RD())
            case 40...59, 110...149, 210...239, 460...469, 1010...1059:
                groups.add(code, try s.main.rawDouble())
            case 60...79, 170...179, 270...279, 370...389, 400...409, 1060...1070:
                groups.add(code, try s.main.rawShort())
            case 90...99, 420...429, 440...459, 1071:
                groups.add(code, try s.main.rawLong())
            case 160...169:
                groups.add(code, Int64(bitPattern: try s.main.rawLongLong()))
            case 280...289:
                groups.add(code, Int(try s.main.rawByte()))
            case 290...299:
                groups.add(code, try s.main.rawByte() != 0)
            case 310...319, 1004:
                let count = Int(try s.main.rawByte())
                groups.add(code, .bytes(try s.main.rawBytes(count)))
            case 330...369, 390...399, 1005...1009:
                groups.handle(code, try s.main.rawLongLong())
            default:
                // A code it doesn't know the size of: the rest can't be read.
                try s.main.seek(bit: end)
            }
        }
        try s.main.seek(bit: end)
        if r2000Plus { object.body.add(280, Int(try s.main.bitShort())) }
        object.body.groups += groups.groups
    }
}

extension DwgObjectReader {
    enum Flatness { case line, plane, neither }

    /// Whether points lie in a line, or a plane: all of them within a small distance of the plane of the first
    /// three that aren't in a line.
    static func flatness(_ points: [DwgPoint3]) -> Flatness {
        guard points.count > 2 else { return .line }
        func minus(_ a: DwgPoint3, _ b: DwgPoint3) -> DwgPoint3 { DwgPoint3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
        func dot(_ a: DwgPoint3, _ b: DwgPoint3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
        func cross(_ a: DwgPoint3, _ b: DwgPoint3) -> DwgPoint3 {
            DwgPoint3(x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x)
        }
        let origin = points[0]
        let size = points.reduce(0.0) { max($0, abs($1.x - origin.x), abs($1.y - origin.y), abs($1.z - origin.z)) }
        guard size > 0 else { return .line }
        guard let second = points.first(where: { minus($0, origin) != .zero }) else { return .line }
        let first = minus(second, origin)
        var normal: DwgPoint3?
        for point in points.dropFirst() {
            let candidate = cross(first, minus(point, origin))
            let length = dot(candidate, candidate).squareRoot()
            if length > 1e-9 * size * size {
                normal = DwgPoint3(x: candidate.x / length, y: candidate.y / length, z: candidate.z / length)
                break
            }
        }
        guard let normal else { return .line }
        return points.allSatisfy { abs(dot(minus($0, origin), normal)) <= 1e-9 * size } ? .plane : .neither
    }
}
