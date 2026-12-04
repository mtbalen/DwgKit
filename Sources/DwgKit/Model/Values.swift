import Foundation

/// A value as DXF gives it, and as DWG's header variables, extended data and records are given here too: text, a
/// number, true or false, or bytes. Handles are text, in hexadecimal, as DXF writes them.
public enum DwgValue: Equatable, Hashable, Sendable {
    case string(String)
    case double(Double)
    case integer(Int64)
    case bool(Bool)
    case bytes([UInt8])

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The value as a number, from a double, an integer or true or false.
    public var double: Double? {
        switch self {
        case .double(let value): value
        case .integer(let value): Double(value)
        case .bool(let value): value ? 1 : 0
        default: nil
        }
    }

    /// The value as a whole number, from an integer, true or false, or a double with nothing after the point.
    public var integer: Int64? {
        switch self {
        case .integer(let value): value
        case .bool(let value): value ? 1 : 0
        case .double(let value) where value.rounded() == value && abs(value) < 9e18: Int64(value)
        default: nil
        }
    }

    public var bool: Bool? {
        switch self {
        case .bool(let value): value
        case .integer(let value): value != 0
        default: nil
        }
    }

    /// The value as a handle, from hexadecimal text.
    public var handle: UInt64? {
        guard case .string(let text) = self else { return nil }
        return UInt64(text.trimmingCharacters(in: .whitespaces), radix: 16)
    }
}

/// A group: a DXF group code and its value. DWG's header variables and extended data are given as groups too, with the
/// codes DXF would write them with.
public struct DwgGroup: Equatable, Hashable, Sendable {
    public var code: Int
    public var value: DwgValue

    public init(_ code: Int, _ value: DwgValue) {
        self.code = code
        self.value = value
    }
}

/// A line weight: by layer, by block, the default, or hundredths of a millimetre.
public struct DwgLineweight: Equatable, Hashable, Sendable {
    public var rawValue: Int16

    public init(rawValue: Int16) { self.rawValue = rawValue }

    public static let byLayer = DwgLineweight(rawValue: -1)
    public static let byBlock = DwgLineweight(rawValue: -2)
    public static let standard = DwgLineweight(rawValue: -3)

    /// Its width in millimetres, where it gives one.
    public var millimetres: Double? { rawValue >= 0 ? Double(rawValue) / 100 : nil }
}

extension DwgPoint2 {
    public static let zero = DwgPoint2(x: 0, y: 0)
}

extension DwgPoint3 {
    public static let zero = DwgPoint3(x: 0, y: 0, z: 0)
    /// The usual extrusion: the drawing's own Z.
    public static let zAxis = DwgPoint3(x: 0, y: 0, z: 1)

    public var xy: DwgPoint2 { DwgPoint2(x: x, y: y) }
}
