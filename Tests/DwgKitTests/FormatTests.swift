import Foundation
import Testing
@testable import DwgKit

enum Fixtures {
    static let folder = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!

    /// The fixture `name` in each version: basic-R2018.dwg and its DXF, for each version the converter wrote.
    static func versions(of name: String) throws -> [(version: DwgVersion, dwg: URL, dxf: URL)] {
        let names: [DwgVersion: String] = [
            .r13: "R13", .r14: "R14", .r2000: "R2000", .r2004: "R2004",
            .r2007: "R2007", .r2010: "R2010", .r2013: "R2013", .r2018: "R2018",
        ]
        return DwgVersion.allCases.map { version in
            let base = folder.appending(path: "\(name)/\(name)-\(names[version]!)")
            return (version, base.appendingPathExtension("dwg"), base.appendingPathExtension("dxf"))
        }
    }

    /// The value of a header variable in a text DXF, as the converter wrote it.
    static func dxfHeader(_ variable: String, in url: URL) throws -> String? {
        let lines = try String(contentsOf: url, encoding: .windowsCP1252)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let at = lines.firstIndex(of: variable), at + 2 < lines.count else { return nil }
        return lines[at + 2]
    }
}

struct FormatTests {
    @Test func eachFixtureIsTheVersionItsNameSays() throws {
        for fixture in try Fixtures.versions(of: "basic") {
            #expect(try DrawingFormat.detect(contentsOf: fixture.dwg) == .dwg(fixture.version))
            #expect(try DrawingFormat.detect(contentsOf: fixture.dxf) == .dxf(binary: false))
        }
    }

    /// The converter's round trip: each DWG went back into the DXF of its own version.
    @Test func eachFixturesDxfIsOfItsVersion() throws {
        for fixture in try Fixtures.versions(of: "basic") {
            #expect(try Fixtures.dxfHeader("$ACADVER", in: fixture.dxf) == fixture.version.rawValue)
            // The converter is run as "DwgKit" (scripts/fixtures/neutral_user.c), not as whoever made the fixtures.
            // DXF has $LASTSAVEDBY from R2004.
            if fixture.version >= .r2004 {
                #expect(try Fixtures.dxfHeader("$LASTSAVEDBY", in: fixture.dxf) == "DwgKit")
            }
        }
    }

    @Test func emptyIsRefusedAsEmpty() {
        #expect(throws: DwgError.empty) { try DrawingFormat.detect(Data()) }
    }

    @Test func olderVersionsAreRefusedByName() {
        #expect(throws: DwgError.unsupportedVersion("AC1009")) { try DrawingFormat.detect(Data("AC1009\0\0\0".utf8)) }
        #expect(throws: DwgError.unsupportedVersion("AC1.50")) { try DrawingFormat.detect(Data("AC1.50\0\0".utf8)) }
        #expect(throws: DwgError.unsupportedVersion("AC1040")) { try DrawingFormat.detect(Data("AC1040\0\0".utf8)) }
    }

    @Test func textDxfInItsForms() throws {
        #expect(try DrawingFormat.detect(Data("  0\r\nSECTION\r\n  2\r\nHEADER\r\n".utf8)) == .dxf(binary: false))
        #expect(try DrawingFormat.detect(Data("\u{FEFF}0\nSECTION\n".utf8)) == .dxf(binary: false))
        #expect(try DrawingFormat.detect(Data("999\nwritten by hand\n  0\nSECTION\n".utf8)) == .dxf(binary: false))
        #expect(try DrawingFormat.detect(Data("\n\n  0\nSECTION\n".utf8)) == .dxf(binary: false))
    }

    @Test func binaryDxf() throws {
        let data = Data(Array("AutoCAD Binary DXF\r\n".utf8) + [0x1A, 0x00, 0x00, 0x00])
        #expect(try DrawingFormat.detect(data) == .dxf(binary: true))
    }

    @Test func otherFilesAreNotDrawings() {
        #expect(throws: DwgError.notDrawing) { try DrawingFormat.detect(Data("%PDF-1.7\n".utf8)) }
        #expect(throws: DwgError.notDrawing) { try DrawingFormat.detect(Data([0x50, 0x4B, 0x03, 0x04])) }
        #expect(throws: DwgError.notDrawing) { try DrawingFormat.detect(Data("  0\nLINE\n".utf8)) }
        #expect(throws: DwgError.notDrawing) { try DrawingFormat.detect(Data("AC".utf8)) }
    }
}

/// The drawings listed in the file `DWGKIT_CORPUS` names, one path a line. They stay where they are, outside the
/// repository; this runs only where it's set.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DWGKIT_CORPUS"] != nil, "set DWGKIT_CORPUS to a list of drawings"))
struct CorpusFormatTests {
    @Test func everyDrawingIsReadAsAVersionOrRefusedForAReason() throws {
        let list = try String(contentsOfFile: ProcessInfo.processInfo.environment["DWGKIT_CORPUS"]!, encoding: .utf8)
        let paths = list.split(whereSeparator: \.isNewline).map(String.init)
        var counts: [String: Int] = [:]
        for path in paths {
            do {
                switch try DrawingFormat.detect(contentsOf: URL(fileURLWithPath: path)) {
                case .dwg(let version): counts[version.rawValue, default: 0] += 1
                case .dxf(let binary): counts[binary ? "binary DXF" : "DXF", default: 0] += 1
                }
            } catch DwgError.empty {
                counts["empty", default: 0] += 1
            } catch {
                Issue.record("\(URL(fileURLWithPath: path).lastPathComponent): \(error)")
            }
        }
        print("corpus:", counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        #expect(counts.values.reduce(0, +) == paths.count)
    }
}
