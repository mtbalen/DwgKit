import Foundation

// The values DWG stores in ways of its own: colours, line weights, dates, codepages. As ACadSharp reads them (see
// NOTICE.md).

extension DwgBitReader {
    /// B as a number: 0 or 1.
    public mutating func bitAsShort() throws -> Int16 { try bit() ? 1 : 0 }

    /// BS as true or false.
    public mutating func bitShortAsBool() throws -> Bool { try bitShort() != 0 }

    /// A julian date (BL day, BL milliseconds) as DXF writes it: days and the fraction of a day.
    public mutating func julianDate() throws -> Double {
        let day = Double(try bitLong())
        let milliseconds = Double(try bitLong())
        return day + milliseconds / 86_400_000
    }

    /// A raw unsigned short, least significant byte first.
    public mutating func rawUShort() throws -> UInt16 { UInt16(try littleEndian(2)) }

    /// A raw unsigned long.
    public mutating func rawULong() throws -> UInt32 { UInt32(try littleEndian(4)) }

    /// A raw short, most significant byte first (the object map's section sizes).
    public mutating func bigEndianShort() throws -> UInt16 {
        let high = try rawByte()
        return UInt16(high) << 8 | UInt16(try rawByte())
    }

    /// Moves to a bit position, within the stream.
    public mutating func seek(bit: Int) throws {
        guard bit >= 0, bit <= end else { throw DwgError.truncated }
        position = bit
    }

    /// The 16-byte sentinel at the current position, and whether it's the one expected.
    public mutating func sentinel(_ expected: [UInt8]) throws -> Bool {
        try rawBytes(16) == expected
    }
}

enum DwgLineweights {
    /// The line weights a DWG's index (RC, 0 to 23) stands for, in hundredths of a millimetre; 29 by layer, 30 by
    /// block, 31 the default.
    static let indexed: [Int16] = [0, 5, 9, 13, 15, 18, 20, 25, 30, 35, 40, 50, 53, 60, 70, 80, 90, 100, 106, 120, 140,
                                   158, 200, 211]

    static func lineweight(index: Int) -> DwgLineweight {
        switch index {
        case 28, 29: .byLayer
        case 30: .byBlock
        case 31: .standard
        case 0..<indexed.count: DwgLineweight(rawValue: indexed[index])
        default: .standard
        }
    }
}

enum DwgCodepages {
    /// The Windows codepage a DWG's codepage number stands for (its file header's, and extended data strings').
    static let windows: [UInt32] = [
        0, 20127, 28591, 28592, 28593, 28594, 28595, 28596, 28597, 28598, 28599, 437, 850, 852, 855, 857, 860, 861, 863,
        864, 865, 869, 932, 10000, 950, 949, 1361, 866, 1250, 1251, 1252, 936, 1253, 1254, 1255, 1256, 1257, 874, 932,
        936, 949, 950, 1361, 1200, 1258,
    ]

    static func encoding(number: Int) -> String.Encoding {
        guard number > 0, number < windows.count else { return .windowsCP1252 }
        let cf = CFStringConvertWindowsCodepageToEncoding(windows[number])
        guard cf != kCFStringEncodingInvalidId else { return .windowsCP1252 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    /// The name DXF's $DWGCODEPAGE gives it: ANSI_1252.
    static func name(number: Int) -> String {
        guard number > 0, number < windows.count else { return "ANSI_1252" }
        let page = windows[number]
        return page < 1000 && page != 874 && page != 932 && page != 936 && page != 949 && page != 950
            ? "DOS\(page)" : "ANSI_\(page)"
    }
}
