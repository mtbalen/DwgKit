import Foundation

/// The checksums DWGs use.
enum DwgChecksum {
    /// CRC-16 with the reflected polynomial 0xA001 (CRC-16/ARC), started from `seed`. DWG starts it from 0xC0C1 for
    /// most sections and objects.
    static func crc16(_ bytes: some Sequence<UInt8>, seed: UInt16) -> UInt16 {
        var crc = seed
        for byte in bytes {
            crc = (crc >> 8) ^ crc16Table[Int((crc ^ UInt16(byte)) & 0xFF)]
        }
        return crc
    }

    static let crc16Table: [UInt16] = (0..<256).map { index in
        var value = UInt16(index)
        for _ in 0..<8 { value = value & 1 == 1 ? (value >> 1) ^ 0xA001 : value >> 1 }
        return value
    }

    /// CRC-32 with the reflected polynomial 0xEDB88320 (as zip's), started from `seed` and inverted before and after,
    /// as R2004 and later use for their pages.
    static func crc32(_ bytes: some Sequence<UInt8>, seed: UInt32 = 0) -> UInt32 {
        var crc = ~seed
        for byte in bytes {
            crc = (crc >> 8) ^ crc32Table[Int((crc ^ UInt32(byte)) & 0xFF)]
        }
        return ~crc
    }

    static let crc32Table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1 }
        return value
    }
}
