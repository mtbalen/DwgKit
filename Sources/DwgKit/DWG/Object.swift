import Foundation

/// One object of a DWG, read: what it is, its handle and owner, the DXF groups it's read into, and the handles that
/// tie it to the rest (its layer, its block, the entities it holds), which the drawing is put together from.
struct DwgRawObject {
    /// The DXF name of its type: LINE, LAYER, DICTIONARY.
    var type: String
    var typeNumber: Int
    var handle: UInt64 = 0
    var owner: UInt64 = 0
    var isEntity = false
    /// Its own groups, as DXF writes them after the common ones (from its first subclass marker, for an entity
    /// after AcDbEntity's).
    var body = DwgGroupBuilder()
    /// Groups of `body` whose value is the name of the object with a handle (a text's style, an insert's block),
    /// known only when all's read.
    var names: [(index: Int, handle: UInt64)] = []
    /// Extended data, by its application's handle, in order.
    var extendedData: [(application: UInt64, groups: [DwgGroup], layers: [(index: Int, handle: UInt64)])] = []

    // An entity's common data.
    /// 0: its owner is given; 1: in paper space; 2: in model space.
    var entityMode = 0
    var layer: UInt64 = 0
    /// 0 by layer, 1 by block, 2 continuous, 3 the linetype `linetype`.
    var linetypeFlags = 0
    var linetype: UInt64 = 0
    var color = DwgColor.byLayer
    var lineweight = DwgLineweight.byLayer
    var linetypeScale = 1.0
    var isInvisible = false
    var transparency: Int32?
    /// What the entity looks like, as the program that made it drew it (proxy graphics), where it says.
    var graphics: [UInt8]?
    /// The next entity, R13 to R2000, where it's given.
    var next: UInt64?

    // What it holds.
    /// A table entry's name, a block's.
    var name = ""
    /// A table's entries; an R2004+ block's, insert's or polyline's entities.
    var entries: [UInt64] = []
    /// R13 to R2000: the first and last of a block's entities, an insert's attributes, a polyline's vertices.
    var first: UInt64 = 0
    var last: UInt64 = 0
    /// Other handles, by what they are: "block" (an insert's block record), "begin" and "end" (a block record's
    /// BLOCK and ENDBLK), "layout", "model" and "paper" (the block control's).
    var refs: [String: UInt64] = [:]
    /// Values the drawing needs that aren't groups: a block record's flags and base point.
    var flags = 0
    var point = DwgPoint3.zero
    var text = ""
    var description = ""

    init(type: String, typeNumber: Int) {
        self.type = type
        self.typeNumber = typeNumber
    }

    mutating func subclass(_ name: String) { body.add(100, name) }

    /// A group whose value is the name of the object with `handle`.
    mutating func name(_ code: Int, _ handle: UInt64) {
        names.append((body.groups.count, handle))
        body.add(code, "")
    }
}

/// The DXF names of the fixed object types, by number (below 500; from 500 the classes say).
enum DwgObjectTypes {
    static let names: [Int: String] = [
        1: "TEXT", 2: "ATTRIB", 3: "ATTDEF", 4: "BLOCK", 5: "ENDBLK", 6: "SEQEND", 7: "INSERT", 8: "MINSERT",
        10: "VERTEX", 11: "VERTEX", 12: "VERTEX", 13: "VERTEX", 14: "VERTEX", 15: "POLYLINE", 16: "POLYLINE",
        17: "ARC", 18: "CIRCLE", 19: "LINE", 20: "DIMENSION", 21: "DIMENSION", 22: "DIMENSION", 23: "DIMENSION",
        24: "DIMENSION", 25: "DIMENSION", 26: "DIMENSION", 27: "POINT", 28: "3DFACE", 29: "POLYLINE", 30: "POLYLINE",
        31: "SOLID", 32: "TRACE", 33: "SHAPE", 34: "VIEWPORT", 35: "ELLIPSE", 36: "SPLINE", 37: "REGION",
        38: "3DSOLID", 39: "BODY", 40: "RAY", 41: "XLINE", 42: "DICTIONARY", 43: "OLEFRAME", 44: "MTEXT",
        45: "LEADER", 46: "TOLERANCE", 47: "MLINE", 48: "BLOCK_CONTROL", 49: "BLOCK_RECORD", 50: "LAYER_CONTROL",
        51: "LAYER", 52: "STYLE_CONTROL", 53: "STYLE", 56: "LTYPE_CONTROL", 57: "LTYPE", 60: "VIEW_CONTROL",
        61: "VIEW", 62: "UCS_CONTROL", 63: "UCS", 64: "VPORT_CONTROL", 65: "VPORT", 66: "APPID_CONTROL",
        67: "APPID", 68: "DIMSTYLE_CONTROL", 69: "DIMSTYLE", 70: "VP_ENT_HDR_CONTROL", 71: "VP_ENT_HDR",
        72: "GROUP", 73: "MLINESTYLE", 74: "OLE2FRAME", 76: "LONG_TRANSACTION", 77: "LWPOLYLINE", 78: "HATCH",
        79: "XRECORD", 80: "ACDBPLACEHOLDER", 81: "VBA_PROJECT", 82: "LAYOUT", 498: "ACAD_PROXY_ENTITY",
        499: "ACAD_PROXY_OBJECT",
    ]

    /// The fixed types that are entities.
    static func isEntity(_ number: Int) -> Bool {
        (1...41).contains(number) || [43, 44, 45, 46, 47, 74, 77, 78, 498].contains(number)
    }
}
