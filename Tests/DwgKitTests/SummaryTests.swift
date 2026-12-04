import Foundation
import Testing
@testable import DwgKit

/// A drawing's properties (its summary info) and what last saved it (its app info), DWG 2004 and later.
struct SummaryTests {
    static let versions = DwgFixtureTests.versions.filter { $0.version >= .r2004 }

    /// The converter writes no title or author, but it does say who saved the file, and when it was made.
    @Test(arguments: versions.map(\.version))
    func readsTheFixturesSummary(version: DwgVersion) throws {
        let fixture = Self.versions.first { $0.version == version }!
        let drawing = try DwgDrawing.read(contentsOf: fixture.dwg)
        let summary = try #require(drawing.summary)
        #expect(summary.lastSavedBy == "DwgKit")
        #expect(summary.title.isEmpty && summary.author.isEmpty && summary.properties.isEmpty)
        let julian = try #require(drawing.header.double("$TDCREATE"))
        // AutoCAD's Julian dates count the day's fraction from midnight.
        let created = Date(timeIntervalSince1970: (julian - 2_440_588) * 86_400)
        let made = try #require(summary.created)
        #expect(abs(made.timeIntervalSince(created)) < 1)
        #expect(summary.modified.map { $0 >= made } == true)
        if version >= .r2010 {
            let savedBy = try #require(drawing.savedBy)
            #expect(savedBy.productName == "ODA SDK")
            #expect(savedBy.comment.contains("Open Design Alliance"))
        } else {
            #expect(drawing.savedBy == nil)
        }
    }

    /// Summary info as AutoCAD writes it, with every field set: in 2004's form and in 2010's.
    @Test(arguments: [DwgVersion.r2004, .r2018])
    func readsEveryField(version: DwgVersion) throws {
        func string(_ text: String) -> [UInt8] {
            if version >= .r2007 {
                let units = Array((text + "\0").utf16)
                return [UInt8(units.count & 0xFF), UInt8(units.count >> 8)]
                    + units.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
            }
            let bytes = Array((text + "\0").data(using: .windowsCP1252)!)
            return [UInt8(bytes.count & 0xFF), UInt8(bytes.count >> 8)] + bytes
        }
        func long(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        var bytes = [UInt8]()
        for text in ["Ground floor plan", "Phase 2", "A. Architect", "plan, ground", "Issued for tender", "someone",
                     "C02", "https://example.invalid/"] {
            bytes += string(text)
        }
        bytes += long(0) + long(0)
        bytes += long(2_461_025) + long(43_200_000)      // 2025-12-15 12:00
        bytes += long(2_461_038) + long(0)               // 2025-12-28 00:00
        bytes += [2, 0] + string("Drawing number") + string("A-100") + string("Café") + string("Ü")
        bytes += long(0) + long(0)
        let summary = try DwgSummaryReader.read(bytes, version: version, encoding: .windowsCP1252)
        #expect(summary.title == "Ground floor plan" && summary.subject == "Phase 2")
        #expect(summary.author == "A. Architect" && summary.keywords == "plan, ground")
        #expect(summary.comments == "Issued for tender" && summary.lastSavedBy == "someone")
        #expect(summary.revisionNumber == "C02" && summary.hyperlinkBase == "https://example.invalid/")
        #expect(summary.created == ISO8601DateFormatter().date(from: "2025-12-15T12:00:00Z"))
        #expect(summary.modified == ISO8601DateFormatter().date(from: "2025-12-28T00:00:00Z"))
        #expect(summary.properties.map(\.name) == ["Drawing number", "Café"])
        #expect(summary.properties.map(\.value) == ["A-100", "Ü"])
        // Cut short anywhere, it's refused, never read past its end.
        for end in stride(from: 0, to: bytes.count - 8, by: 7) {
            #expect(throws: DwgError.self) { try DwgSummaryReader.read(Array(bytes[..<end]), version: version,
                                                                         encoding: .windowsCP1252) }
        }
    }
}
