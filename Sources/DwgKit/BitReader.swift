import Foundation

/// A handle reference as a DWG stores it: a code saying how it refers (owner, soft or hard pointer, or an offset from
/// the handle of the object it's in) and a value.
public struct DwgHandleReference: Equatable, Hashable, Sendable {
    public var code: UInt8
    public var value: UInt64

    public init(code: UInt8, value: UInt64) {
        self.code = code
        self.value = value
    }

    /// The handle it refers to. Codes 2 to 5 give it outright; 6, 8, 0xA and 0xC are one more, one less, more or less
    /// than `reference`, the handle of the object the reference is in.
    public func resolved(relativeTo reference: UInt64) -> UInt64 {
        switch code {
        case 0x6: reference &+ 1
        case 0x8: reference &- 1
        case 0xA: reference &+ value
        case 0xC: reference &- value
        default: value
        }
    }
}

/// Reads a DWG's bit stream: values packed by the bit, not the byte, as the ODA's spec describes them (its chapter 2).
/// Bits are read from the top of each byte down; values of more than a byte have their bytes least significant first.
///
/// Every read is checked against the end, and one past it throws `DwgError.truncated` without moving.
public struct DwgBitReader: Sendable {
    let bytes: [UInt8]
    /// The version the stream was written by: some values are stored differently before R2000 and from R2007.
    public let version: DwgVersion
    /// Where the next read starts, in bits from the start of `bytes`.
    public var position: Int
    /// Where the stream ends, in bits: reads stop here, though there may be bytes after it.
    public var end: Int

    public init(_ bytes: [UInt8], version: DwgVersion, endBit: Int? = nil) {
        self.bytes = bytes
        self.version = version
        self.position = 0
        self.end = min(endBit ?? bytes.count * 8, bytes.count * 8)
    }

    public init(_ data: Data, version: DwgVersion) {
        self.init(Array(data), version: version)
    }

    /// Bits left before `end`.
    public var remaining: Int { max(0, end - position) }

    /// Moves to the next byte boundary, unless already on one.
    public mutating func alignToByte() {
        position = min(end, (position + 7) & ~7)
    }

    // MARK: Bits

    /// B: one bit.
    public mutating func bit() throws -> Bool {
        try bits(1) == 1
    }

    /// `count` bits (up to 64) as an unsigned number, the first read the most significant.
    public mutating func bits(_ count: Int) throws -> UInt64 {
        precondition((0...64).contains(count))
        guard count <= remaining else { throw DwgError.truncated }
        var value: UInt64 = 0
        var needed = count
        var at = position
        while needed > 0 {
            let byte = UInt64(bytes[at >> 3])
            let available = 8 - (at & 7)
            let taken = min(available, needed)
            let chunk = (byte >> UInt64(available - taken)) & ((1 << UInt64(taken)) - 1)
            value = (value << UInt64(taken)) | chunk
            at += taken
            needed -= taken
        }
        position = at
        return value
    }

    /// BB: two bits.
    public mutating func bitPair() throws -> UInt8 {
        UInt8(try bits(2))
    }

    /// 3B (R2010 on): one to three bits, read until a 0 or three are read: 0, 2, 6 or 7.
    public mutating func bitTriplet() throws -> UInt8 {
        var value: UInt8 = 0
        for _ in 0..<3 {
            let bit = try bit()
            value = (value << 1) | (bit ? 1 : 0)
            if !bit { break }
        }
        return value
    }

    // MARK: Raw values

    /// RC: one byte.
    public mutating func rawByte() throws -> UInt8 {
        UInt8(try bits(8))
    }

    /// `count` bytes, as they are.
    public mutating func rawBytes(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= remaining / 8 else { throw DwgError.truncated }
        if position & 7 == 0 {
            let start = position >> 3
            position += count * 8
            return Array(bytes[start..<start + count])
        }
        var result = [UInt8]()
        result.reserveCapacity(count)
        for _ in 0..<count { result.append(try rawByte()) }
        return result
    }

    /// A little-endian unsigned number of `count` bytes.
    mutating func littleEndian(_ count: Int) throws -> UInt64 {
        guard count * 8 <= remaining else { throw DwgError.truncated }
        var value: UInt64 = 0
        for index in 0..<count {
            value |= UInt64(try rawByte()) << UInt64(8 * index)
        }
        return value
    }

    /// RS: a two-byte signed number.
    public mutating func rawShort() throws -> Int16 {
        Int16(bitPattern: UInt16(try littleEndian(2)))
    }

    /// RL: a four-byte signed number.
    public mutating func rawLong() throws -> Int32 {
        Int32(bitPattern: UInt32(try littleEndian(4)))
    }

    /// RLL: an eight-byte unsigned number.
    public mutating func rawLongLong() throws -> UInt64 {
        try littleEndian(8)
    }

    /// RD: an eight-byte IEEE double.
    public mutating func rawDouble() throws -> Double {
        Double(bitPattern: try littleEndian(8))
    }

    // MARK: Bit-coded values

    /// BS: a short in 2 to 18 bits. Two bits say what follows: a short, a byte, or nothing for 0 or 256.
    public mutating func bitShort() throws -> Int16 {
        switch try bitPair() {
        case 0: try rawShort()
        case 1: Int16(try rawByte())
        case 2: 0
        default: 256
        }
    }

    /// BL: a long in 2 to 34 bits. Two bits say what follows: a long, a byte, or nothing for 0.
    public mutating func bitLong() throws -> Int32 {
        switch try bitPair() {
        case 0: try rawLong()
        case 1: Int32(try rawByte())
        case 2: 0
        default: throw DwgError.invalid("bit long code 3")
        }
    }

    /// BLL: three bits giving a count of bytes, then that many, least significant first.
    public mutating func bitLongLong() throws -> UInt64 {
        let count = Int(try bits(3))
        return try littleEndian(count)
    }

    /// BD: a double in 2 to 66 bits. Two bits say what follows: a double, or nothing for 1.0 or 0.0.
    public mutating func bitDouble() throws -> Double {
        switch try bitPair() {
        case 0: try rawDouble()
        case 1: 1.0
        case 2: 0.0
        default: throw DwgError.invalid("bit double code 3")
        }
    }

    /// DD: a double given as a change to `defaultValue`: none, its low four bytes, its middle two and low four
    /// bytes, or all eight.
    public mutating func bitDouble(default defaultValue: Double) throws -> Double {
        switch try bitPair() {
        case 0:
            return defaultValue
        case 1:
            var pattern = defaultValue.bitPattern & 0xFFFF_FFFF_0000_0000
            pattern |= try littleEndian(4)
            return Double(bitPattern: pattern)
        case 2:
            var pattern = defaultValue.bitPattern & 0xFFFF_0000_0000_0000
            pattern |= try littleEndian(2) << 32
            pattern |= try littleEndian(4)
            return Double(bitPattern: pattern)
        default:
            return try rawDouble()
        }
    }

    /// BT: a thickness. From R2000, one bit set for 0.0, else a BD; before, a BD.
    public mutating func thickness() throws -> Double {
        if version >= .r2000, try bit() { return 0 }
        return try bitDouble()
    }

    /// BE: an extrusion. From R2000, one bit set for (0, 0, 1), else three BDs; before, three BDs.
    public mutating func extrusion() throws -> DwgPoint3 {
        if version >= .r2000, try bit() { return DwgPoint3(x: 0, y: 0, z: 1) }
        return try point3BD()
    }

    /// OT (R2010 on): an object's type in 10 or 18 bits; before R2010 a BS.
    public mutating func objectType() throws -> Int {
        guard version >= .r2010 else { return Int(UInt16(bitPattern: try bitShort())) }
        switch try bitPair() {
        case 0: return Int(try rawByte())
        case 1: return Int(try rawByte()) + 0x1F0
        default: return Int(try littleEndian(2))
        }
    }

    /// 2RD, 3RD, 2BD, 3BD: points of raw or bit doubles.
    public mutating func point2RD() throws -> DwgPoint2 {
        DwgPoint2(x: try rawDouble(), y: try rawDouble())
    }

    public mutating func point3RD() throws -> DwgPoint3 {
        DwgPoint3(x: try rawDouble(), y: try rawDouble(), z: try rawDouble())
    }

    public mutating func point2BD() throws -> DwgPoint2 {
        DwgPoint2(x: try bitDouble(), y: try bitDouble())
    }

    public mutating func point3BD() throws -> DwgPoint3 {
        DwgPoint3(x: try bitDouble(), y: try bitDouble(), z: try bitDouble())
    }

    /// 2DD: a point given as a change to `defaultValue`.
    public mutating func point2DD(default defaultValue: DwgPoint2) throws -> DwgPoint2 {
        DwgPoint2(x: try bitDouble(default: defaultValue.x), y: try bitDouble(default: defaultValue.y))
    }

    // MARK: Modular values

    /// MC: a number in bytes of seven bits each, least significant first, the top bit set on all but the last. In
    /// the signed form the last byte's 0x40 bit is the sign.
    public mutating func modularChar(signed: Bool = true) throws -> Int64 {
        var value: Int64 = 0
        var shift: Int64 = 0
        for _ in 0..<10 {
            var byte = try rawByte()
            if byte & 0x80 == 0 {
                var negative = false
                if signed, byte & 0x40 != 0 {
                    negative = true
                    byte &= 0x3F
                }
                value |= Int64(byte) << shift
                return negative ? -value : value
            }
            value |= Int64(byte & 0x7F) << shift
            shift += 7
        }
        throw DwgError.invalid("modular char of more than ten bytes")
    }

    /// MS: an unsigned number in little-endian shorts of fifteen bits each, the top bit set on all but the last.
    public mutating func modularShort() throws -> Int64 {
        var value: Int64 = 0
        var shift: Int64 = 0
        for _ in 0..<4 {
            let word = try littleEndian(2)
            value |= Int64(word & 0x7FFF) << shift
            if word & 0x8000 == 0 { return value }
            shift += 15
        }
        throw DwgError.invalid("modular short of more than four shorts")
    }

    // MARK: Handles and text

    /// H: a handle reference: four bits of code, four of length, then that many bytes, most significant first.
    public mutating func handle() throws -> DwgHandleReference {
        let code = UInt8(try bits(4))
        let count = Int(try bits(4))
        guard count <= 8 else { throw DwgError.invalid("handle of \(count) bytes") }
        var value: UInt64 = 0
        for _ in 0..<count { value = (value << 8) | UInt64(try rawByte()) }
        return DwgHandleReference(code: code, value: value)
    }

    /// T or TU: text as the version stores it. Before R2007 (T), a BS count of bytes in `encoding`, the drawing's
    /// codepage; from R2007 (TU), a BS count of UTF-16 code units. A NUL at the end is dropped.
    public mutating func text(encoding: String.Encoding = .windowsCP1252) throws -> String {
        version >= .r2007 ? try unicodeText() : try codepageText(encoding: encoding)
    }

    /// T: a BS count of bytes, read in `encoding`.
    public mutating func codepageText(encoding: String.Encoding = .windowsCP1252) throws -> String {
        let count = Int(UInt16(bitPattern: try bitShort()))
        var bytes = try rawBytes(count)
        while bytes.last == 0 { bytes.removeLast() }
        return String(bytes: bytes, encoding: encoding) ?? String(decoding: bytes, as: UTF8.self)
    }

    /// TU: a BS count of UTF-16 code units, least significant byte first.
    public mutating func unicodeText() throws -> String {
        let count = Int(UInt16(bitPattern: try bitShort()))
        guard count * 16 <= remaining else { throw DwgError.truncated }
        var units = [UInt16]()
        units.reserveCapacity(count)
        for _ in 0..<count { units.append(UInt16(try littleEndian(2))) }
        while units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }
}

public struct DwgPoint2: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct DwgPoint3: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }
}
