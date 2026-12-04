import Foundation

/// DXF groups, built from what a DWG keeps: a DWG's objects are read into the groups DXF would write for them, so
/// one reading (`DxfEntities`, and the drawing's tables and layouts) serves both. Each value is made the type DXF
/// gives its group code: integers, reals, flags (290 to 299), and handles in hex.
struct DwgGroupBuilder {
    var groups: [DwgGroup] = []

    mutating func add(_ code: Int, _ value: DwgValue) { groups.append(DwgGroup(code, value)) }

    mutating func add(_ code: Int, _ value: some BinaryInteger) {
        switch DxfValueType(code: code) {
        case .double: add(code, .double(Double(value)))
        case .bool: add(code, .bool(value != 0))
        case .string: add(code, .string(String(value)))
        default: add(code, .integer(Int64(truncatingIfNeeded: value)))
        }
    }

    mutating func add(_ code: Int, _ value: Bool) {
        if DxfValueType(code: code) == .bool { add(code, .bool(value)) } else { add(code, value ? 1 : 0) }
    }

    mutating func add(_ code: Int, _ value: Double) {
        switch DxfValueType(code: code) {
        case .double: add(code, .double(value))
        case .bool: add(code, .bool(value != 0))
        case .string: add(code, .string(String(value)))
        default: add(code, .integer(Int64(value.rounded())))
        }
    }

    mutating func add(_ code: Int, _ value: String) { add(code, .string(value)) }

    /// An angle, kept in radians in DWG, in degrees as DXF writes it.
    mutating func angle(_ code: Int, _ radians: Double) { add(code, .double(radians * 180 / .pi)) }

    mutating func handle(_ code: Int, _ value: UInt64) { add(code, .string(String(value, radix: 16, uppercase: true))) }

    mutating func point(_ code: Int, _ point: DwgPoint3) {
        add(code, .double(point.x))
        add(code + 10, .double(point.y))
        add(code + 20, .double(point.z))
    }

    mutating func point(_ code: Int, _ point: DwgPoint2) {
        add(code, .double(point.x))
        add(code + 10, .double(point.y))
    }

    /// An extrusion, written only where it isn't the Z axis, as DXF does.
    mutating func extrusion(_ value: DwgPoint3) {
        if value != .zAxis { point(210, value) }
    }

    /// A colour: its index, and its true colour and name where it has them.
    mutating func color(_ code: Int, _ color: DwgColor, rgbCode: Int = 420, nameCode: Int = 430) {
        add(code, color.index)
        if let rgb = color.rgb { add(rgbCode, Int(rgb)) }
        if let name = color.name { add(nameCode, name) }
    }
}
