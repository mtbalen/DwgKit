import Foundation
import Testing
@testable import DwgKit

struct BitReaderTests {
    @Test func bitsAreReadFromTheTopOfEachByte() throws {
        var reader = DwgBitReader([0b1010_0000, 0xFF], version: .r2018)
        #expect(try reader.bit() == true)
        #expect(try reader.bit() == false)
        #expect(try reader.bits(2) == 0b10)
        #expect(try reader.bits(8) == 0b0000_1111)
        #expect(reader.remaining == 4)
    }

    @Test func valuesNeedNotStartOnAByte() throws {
        var writer = BitWriter()
        writer.bit(true)
        writer.rawShort(-2)
        writer.rawLong(123_456_789)
        writer.rawDouble(-0.125)
        var reader = writer.reader()
        #expect(try reader.bit())
        #expect(try reader.rawShort() == -2)
        #expect(try reader.rawLong() == 123_456_789)
        #expect(try reader.rawDouble() == -0.125)
        #expect(reader.remaining == 0)
    }

    @Test func bitShortsInEachOfTheirForms() throws {
        let values: [Int16] = [0, 256, 1, 255, 257, -1, Int16.min, Int16.max]
        var writer = BitWriter()
        for value in values { writer.bitShort(value) }
        var reader = writer.reader()
        for value in values { #expect(try reader.bitShort() == value) }
        // 0 and 256 take two bits, a byte ten, anything else eighteen.
        #expect(writer.bitCount == 2 + 2 + 10 + 10 + 18 * 4)
    }

    @Test func bitLongsInEachOfTheirForms() throws {
        let values: [Int32] = [0, 1, 255, 256, -1, Int32.min, Int32.max]
        var writer = BitWriter()
        for value in values { writer.bitLong(value) }
        var reader = writer.reader()
        for value in values { #expect(try reader.bitLong() == value) }
    }

    @Test func bitLongCodeThreeIsRefused() throws {
        var reader = DwgBitReader([0b1100_0000], version: .r2018)
        #expect(throws: DwgError.invalid("bit long code 3")) { try reader.bitLong() }
    }

    @Test func bitDoublesInEachOfTheirForms() throws {
        let values: [Double] = [0, 1, -1, 2.5, 1e300, -0.0]
        var writer = BitWriter()
        for value in values { writer.bitDouble(value) }
        var reader = writer.reader()
        for value in values {
            let read = try reader.bitDouble()
            #expect(read == value && read.sign == value.sign)
        }
    }

    @Test func doublesWithDefaults() throws {
        let defaultValue = 1234.5678
        let target = 1234.0001
        var writer = BitWriter()
        writer.bits(0, 2)                                         // the default as it is
        writer.bits(1, 2)                                         // its low four bytes replaced
        writer.littleEndian(target.bitPattern & 0xFFFF_FFFF, 4)
        writer.bits(2, 2)                                         // bytes 5 and 6, then the low four, replaced
        writer.littleEndian((target.bitPattern >> 32) & 0xFFFF, 2)
        writer.littleEndian(target.bitPattern & 0xFFFF_FFFF, 4)
        writer.bits(3, 2)                                         // a whole double
        writer.rawDouble(-7)
        var reader = writer.reader()
        #expect(try reader.bitDouble(default: defaultValue) == defaultValue)
        let lowFour = try reader.bitDouble(default: defaultValue)
        #expect(lowFour.bitPattern == (defaultValue.bitPattern & 0xFFFF_FFFF_0000_0000) | (target.bitPattern & 0xFFFF_FFFF))
        #expect(try reader.bitDouble(default: defaultValue) == target)
        #expect(try reader.bitDouble(default: defaultValue) == -7)
    }

    @Test func thicknessAndExtrusionFromR2000() throws {
        var writer = BitWriter()
        writer.bit(true)                    // thickness 0
        writer.bit(false); writer.bitDouble(2.5)
        writer.bit(true)                    // extrusion (0, 0, 1)
        writer.bit(false); writer.bitDouble(0); writer.bitDouble(1); writer.bitDouble(0)
        var reader = writer.reader(.r2000)
        #expect(try reader.thickness() == 0)
        #expect(try reader.thickness() == 2.5)
        #expect(try reader.extrusion() == DwgPoint3(x: 0, y: 0, z: 1))
        #expect(try reader.extrusion() == DwgPoint3(x: 0, y: 1, z: 0))
    }

    @Test func thicknessBeforeR2000IsABitDouble() throws {
        var writer = BitWriter()
        writer.bitDouble(0)
        writer.bitDouble(3)
        var reader = writer.reader(.r14)
        #expect(try reader.thickness() == 0)
        #expect(try reader.thickness() == 3)
        #expect(reader.remaining == 0)
    }

    /// The ODA spec's own examples of modular chars and shorts.
    @Test func modularValuesAsTheSpecGivesThem() throws {
        var reader = DwgBitReader([0x82, 0x24, 0xF0, 0x00, 0x85, 0x4B, 0x31, 0xF4, 0x8D, 0x00], version: .r2018)
        #expect(try reader.modularChar() == 4610)
        #expect(try reader.modularChar() == 112)
        #expect(try reader.modularChar() == -1413)
        #expect(try reader.modularShort() == 4_650_033)
    }

    @Test func unsignedModularCharUsesItsSeventhBit() throws {
        var reader = DwgBitReader([0x40, 0xC0, 0x7F], version: .r2018)
        #expect(try reader.modularChar(signed: false) == 0x40)
        #expect(try reader.modularChar(signed: false) == 0x40 | (0x7F << 7))
    }

    @Test func handlesAndHowTheyResolve() throws {
        var writer = BitWriter()
        writer.handle(code: 5, value: 0x1A2B3C)
        writer.handle(code: 4, value: 0)
        writer.handle(code: 0xC, value: 0x10)
        var reader = writer.reader()
        let absolute = try reader.handle()
        #expect(absolute == DwgHandleReference(code: 5, value: 0x1A2B3C))
        #expect(absolute.resolved(relativeTo: 99) == 0x1A2B3C)
        #expect(try reader.handle() == DwgHandleReference(code: 4, value: 0))
        let back = try reader.handle()
        #expect(back.resolved(relativeTo: 0x100) == 0xF0)
        #expect(DwgHandleReference(code: 6, value: 0).resolved(relativeTo: 0x100) == 0x101)
        #expect(DwgHandleReference(code: 8, value: 0).resolved(relativeTo: 0x100) == 0xFF)
        #expect(DwgHandleReference(code: 0xA, value: 3).resolved(relativeTo: 0x100) == 0x103)
    }

    @Test func textBeforeR2007IsInTheCodepage() throws {
        var writer = BitWriter()
        writer.bit(true)                            // off the byte, as text in an object usually is
        let bytes: [UInt8] = [0x50, 0x30, 0x32, 0xB1, 0xB0, 0x00]   // "P02±°" and a NUL, in Windows-1252
        writer.bitShort(Int16(bytes.count))
        for byte in bytes { writer.byte(byte) }
        var reader = writer.reader(.r2004)
        _ = try reader.bit()
        #expect(try reader.text() == "P02±°")
    }

    @Test func textFromR2007IsUTF16() throws {
        var writer = BitWriter()
        let units = Array("Ø 50 – A-100".utf16) + [0]
        writer.bitShort(Int16(units.count))
        for unit in units { writer.littleEndian(UInt64(unit), 2) }
        var reader = writer.reader(.r2007)
        #expect(try reader.text() == "Ø 50 – A-100")
    }

    @Test func objectTypesFromR2010() throws {
        var writer = BitWriter()
        writer.bits(0, 2); writer.byte(0x13)              // LINE
        writer.bits(1, 2); writer.byte(0x02)              // 0x1F2, a class
        writer.bits(2, 2); writer.littleEndian(0x0300, 2)
        var reader = writer.reader(.r2010)
        #expect(try reader.objectType() == 0x13)
        #expect(try reader.objectType() == 0x1F2)
        #expect(try reader.objectType() == 0x300)
    }

    @Test func bitTriplets() throws {
        var writer = BitWriter()
        writer.bits(0b0, 1); writer.bits(0b10, 2); writer.bits(0b110, 3); writer.bits(0b111, 3)
        var reader = writer.reader()
        #expect(try reader.bitTriplet() == 0)
        #expect(try reader.bitTriplet() == 2)
        #expect(try reader.bitTriplet() == 6)
        #expect(try reader.bitTriplet() == 7)
    }

    @Test func bitLongLongs() throws {
        var writer = BitWriter()
        writer.bits(3, 3); writer.littleEndian(0x0A0B0C, 3)
        writer.bits(0, 3)
        var reader = writer.reader()
        #expect(try reader.bitLongLong() == 0x0A0B0C)
        #expect(try reader.bitLongLong() == 0)
    }

    @Test func readsPastTheEndThrowAndDontMove() throws {
        var reader = DwgBitReader([0xFF, 0xFF], version: .r2018, endBit: 12)
        _ = try reader.bits(8)
        #expect(throws: DwgError.truncated) { try reader.rawByte() }
        #expect(reader.position == 8)
        #expect(throws: DwgError.truncated) { try reader.rawDouble() }
        #expect(throws: DwgError.truncated) { try reader.rawBytes(1) }
        #expect(try reader.bits(4) == 0xF)
        #expect(throws: DwgError.truncated) { try reader.bit() }
    }

    @Test func aLengthPastTheEndIsRefusedBeforeReading() throws {
        var writer = BitWriter()
        writer.bitShort(30_000)                 // 30,000 UTF-16 units claimed, none there
        var reader = writer.reader(.r2018)
        #expect(throws: DwgError.truncated) { try reader.text() }
        var short = BitWriter()
        short.bitShort(200)
        var codepage = short.reader(.r2000)
        #expect(throws: DwgError.truncated) { try codepage.text() }
    }

    @Test func alignsToTheNextByte() throws {
        var reader = DwgBitReader([0xFF, 0xAB], version: .r2018)
        _ = try reader.bits(3)
        reader.alignToByte()
        #expect(reader.position == 8)
        reader.alignToByte()
        #expect(reader.position == 8)
        #expect(try reader.rawByte() == 0xAB)
    }

    /// Random bytes read as every kind of value never crash: each read returns or throws.
    @Test func randomStreamsNeverCrash() throws {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let bytes = (0..<Int.random(in: 0...24, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }
            let version = DwgVersion.allCases.randomElement(using: &generator)!
            var reader = DwgBitReader(bytes, version: version)
            for _ in 0..<64 {
                switch Int.random(in: 0..<12, using: &generator) {
                case 0: _ = try? reader.bitShort()
                case 1: _ = try? reader.bitLong()
                case 2: _ = try? reader.bitDouble()
                case 3: _ = try? reader.bitDouble(default: 1.5)
                case 4: _ = try? reader.modularChar()
                case 5: _ = try? reader.modularShort()
                case 6: _ = try? reader.handle()
                case 7: _ = try? reader.text()
                case 8: _ = try? reader.extrusion()
                case 9: _ = try? reader.objectType()
                case 10: _ = try? reader.bitLongLong()
                default: _ = try? reader.bitTriplet()
                }
                #expect(reader.position <= reader.end)
            }
        }
    }
}

struct ChecksumTests {
    /// The standard check values: "123456789" gives 0xBB3D in CRC-16/ARC and 0xCBF43926 in CRC-32.
    @Test func checkValues() {
        let check = Array("123456789".utf8)
        #expect(DwgChecksum.crc16(check, seed: 0) == 0xBB3D)
        #expect(DwgChecksum.crc32(check) == 0xCBF4_3926)
    }

    @Test func crc16CarriesOnFromItsSeed() {
        let bytes = Array("DwgKit fixture".utf8)
        let whole = DwgChecksum.crc16(bytes, seed: 0xC0C1)
        let first = DwgChecksum.crc16(bytes[..<5], seed: 0xC0C1)
        #expect(DwgChecksum.crc16(bytes[5...], seed: first) == whole)
    }
}
