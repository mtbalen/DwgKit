import Foundation
@testable import DwgKit

/// Writes values as a DWG's bit stream holds them, so the reader can be tested on streams whose every value is known.
/// Follows the ODA spec's encodings as the reader does, choosing the shortest one where there's a choice.
struct BitWriter {
    var bytes: [UInt8] = []
    var bitCount = 0

    mutating func bits(_ value: UInt64, _ count: Int) {
        for index in stride(from: count - 1, through: 0, by: -1) {
            if bitCount % 8 == 0 { bytes.append(0) }
            if (value >> UInt64(index)) & 1 == 1 { bytes[bytes.count - 1] |= 0x80 >> UInt8(bitCount % 8) }
            bitCount += 1
        }
    }

    mutating func bit(_ value: Bool) { bits(value ? 1 : 0, 1) }
    mutating func byte(_ value: UInt8) { bits(UInt64(value), 8) }

    mutating func littleEndian(_ value: UInt64, _ count: Int) {
        for index in 0..<count { byte(UInt8((value >> UInt64(8 * index)) & 0xFF)) }
    }

    mutating func rawShort(_ value: Int16) { littleEndian(UInt64(UInt16(bitPattern: value)), 2) }
    mutating func rawLong(_ value: Int32) { littleEndian(UInt64(UInt32(bitPattern: value)), 4) }
    mutating func rawDouble(_ value: Double) { littleEndian(value.bitPattern, 8) }

    mutating func bitShort(_ value: Int16) {
        switch value {
        case 0: bits(2, 2)
        case 256: bits(3, 2)
        case 1...255: bits(1, 2); byte(UInt8(value))
        default: bits(0, 2); rawShort(value)
        }
    }

    mutating func bitLong(_ value: Int32) {
        switch value {
        case 0: bits(2, 2)
        case 1...255: bits(1, 2); byte(UInt8(value))
        default: bits(0, 2); rawLong(value)
        }
    }

    mutating func bitDouble(_ value: Double) {
        if value == 1 { bits(1, 2) } else if value == 0 && value.sign == .plus { bits(2, 2) } else { bits(0, 2); rawDouble(value) }
    }

    mutating func handle(code: UInt8, value: UInt64) {
        var valueBytes: [UInt8] = []
        var rest = value
        while rest > 0 { valueBytes.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 }
        bits(UInt64(code), 4)
        bits(UInt64(valueBytes.count), 4)
        for byte in valueBytes { self.byte(byte) }
    }

    func reader(_ version: DwgVersion = .r2018) -> DwgBitReader {
        DwgBitReader(bytes, version: version, endBit: bitCount)
    }
}
