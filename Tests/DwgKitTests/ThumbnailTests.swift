import Foundation
import Testing
@testable import DwgKit

/// The thumbnail, from a DWG's preview and a DXF's THUMBNAILIMAGE section. The fixtures have none, so one is put in:
/// a 2 by 2 bitmap of 8 bits a pixel.
struct ThumbnailTests {
    static func le(_ value: Int, _ count: Int = 4) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    static let dib: [UInt8] = {
        var bytes: [UInt8] = le(40)
        bytes += le(2)
        bytes += le(2)
        bytes += le(1, 2)
        bytes += le(8, 2)
        bytes += le(0)
        bytes += le(8)
        bytes += [UInt8](repeating: 0, count: 20)
        for gray in 0..<256 { bytes += [UInt8(gray), UInt8(gray), UInt8(gray), 0] }
        bytes += [1, 2, 0, 0, 3, 4, 0, 0]
        return bytes
    }()

    static let bmp: [UInt8] = {
        var bytes: [UInt8] = [0x42, 0x4D]
        bytes += le(14 + dib.count)
        bytes += le(0)
        bytes += le(14 + 40 + 1024)
        return bytes + dib
    }()

    @Test func fixturesHaveNone() throws {
        for fixture in DwgFixtureTests.versions {
            #expect(try DwgDrawing.read(contentsOf: fixture.dwg).thumbnail == nil)
            #expect(try DwgDrawing.read(contentsOf: fixture.dxf).thumbnail == nil)
        }
    }

    @Test(arguments: [DwgVersion.r13, .r14, .r2000])
    func readsTheDwgPreview(_ version: DwgVersion) throws {
        let fixture = DwgFixtureTests.versions.first { $0.version == version }!
        var bytes = Array(try Data(contentsOf: fixture.dwg))
        let le = { (value: Int) in Self.le(value) }
        let address = bytes.count
        let entries = 2
        let start = address + 16 + 4 + 1 + 9 * entries
        var preview: [UInt8] = DwgPreviewReader.startSentinel
        preview += le(1 + 9 * entries + 80 + Self.dib.count)
        preview.append(UInt8(entries))
        preview += [1] + le(start) + le(80)
        preview += [2] + le(start + 80) + le(Self.dib.count)
        preview += [UInt8](repeating: 0, count: 80)
        preview += Self.dib
        bytes += preview
        bytes.replaceSubrange(0x0D..<0x11, with: le(address))
        let drawing = try DwgDrawing.read(Data(bytes))
        #expect(drawing.thumbnail == .bmp(Data(Self.bmp)))
        #expect(drawing.warnings.isEmpty)
        #if canImport(ImageIO)
        let image = drawing.thumbnail?.cgImage()
        #expect(image?.width == 2 && image?.height == 2)
        #endif
    }

    @Test func readsTheDxfSection() throws {
        let fixture = DwgFixtureTests.versions.first { $0.version == .r2000 }!
        var text = try String(contentsOf: fixture.dxf, encoding: .isoLatin1)
        let hex = Self.dib.map { String(format: "%02X", $0) }.joined()
        var section = "  0\r\nSECTION\r\n  2\r\nTHUMBNAILIMAGE\r\n 90\r\n\(Self.dib.count)\r\n"
        var index = hex.startIndex
        while index < hex.endIndex {
            let end = hex.index(index, offsetBy: 254, limitedBy: hex.endIndex) ?? hex.endIndex
            section += "310\r\n\(hex[index..<end])\r\n"
            index = end
        }
        section += "  0\r\nENDSEC\r\n"
        let eof = text.range(of: "  0\r\nEOF")!
        text.insert(contentsOf: section, at: eof.lowerBound)
        let drawing = try DwgDrawing.read(text.data(using: .isoLatin1)!)
        #expect(drawing.thumbnail == .bmp(Data(Self.bmp)))
    }
}
