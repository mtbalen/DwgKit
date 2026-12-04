import Foundation
import Testing
@testable import DwgKit

/// The fixture drawing (scripts/fixtures/make_source.py) as the ODA File Converter wrote it in each version's DXF:
/// every value it was made with is read back.
struct DxfFixtureTests {
    static let versions = try! Fixtures.versions(of: "basic")

    @Test(arguments: versions.map(\.version))
    func readsTheFixture(version: DwgVersion) throws {
        let url = Self.versions.first { $0.version == version }!.dxf
        let drawing = try DxfReader.read(contentsOf: url)
        #expect(drawing.format == .dxf(binary: false))
        try Self.check(drawing, version: version)
    }

    /// Every value the fixture was made with, in a reading of it of `version`, DXF or DWG.
    static func check(_ drawing: DwgDrawing, version: DwgVersion) throws {
        #expect(drawing.versionName == version.rawValue)
        #expect(drawing.version == version)

        // Tables.
        let walls = try #require(drawing.layer(named: "WALLS"))
        #expect(walls.color.index == 1)
        #expect(walls.linetype.uppercased() == "DASHED")
        #expect(walls.isOn)
        #expect(drawing.layer(named: "NOTES")?.color.index == 3)
        let dashed = try #require(drawing.linetypes.first { $0.name.uppercased() == "DASHED" })
        #expect(dashed.patternLength == 9)
        #expect(dashed.elements.map(\.length) == [6, -3])
        #expect(drawing.textStyles.contains { $0.name.uppercased() == "STANDARD" })

        // The title block and its attribute definitions.
        let title = try #require(drawing.block(named: "TITLE"))
        #expect(title.basePoint == .zero)
        #expect(title.entities.filter { $0.type == "LINE" }.count == 4)
        let definitions = title.entities.compactMap { entity -> DwgEntity.AttributeDefinition? in
            if case .attributeDefinition(let definition) = entity.kind { return definition }
            return nil
        }
        #expect(definitions.map(\.tag) == ["DWG_NO", "REV"])
        #expect(definitions.first?.prompt == "Drawing number")

        // Model space.
        let model = try #require(drawing.layouts.first)
        #expect(model.isModel)
        let entities = drawing.entities(in: model)
        func first(_ type: String) throws -> DwgEntity { try #require(entities.first { $0.type == type }) }

        let line = try first("LINE")
        #expect(line.layer == "WALLS")
        #expect(line.kind == .line(.init(start: DwgPoint3(x: 10, y: 10, z: 0), end: DwgPoint3(x: 410, y: 10, z: 0),
                                         thickness: 0, extrusion: .zAxis)))
        if version >= .r2000 { #expect(line.handle != 0) }

        guard case .circle(let circle) = try first("CIRCLE").kind else { Issue.record("no circle"); return }
        #expect(circle.center == DwgPoint3(x: 100, y: 150, z: 0))
        #expect(circle.radius == 50)

        guard case .arc(let arc) = try first("ARC").kind else { Issue.record("no arc"); return }
        #expect(arc.radius == 40)
        #expect(abs(arc.startAngle) < 1e-12)
        #expect(abs(arc.endAngle - .pi / 2) < 1e-12)

        let textEntity = try first("TEXT")
        #expect(textEntity.layer == "NOTES")
        guard case .text(let text) = textEntity.kind else { Issue.record("no text"); return }
        #expect(text.string == "DwgKit fixture ± °")
        #expect(text.height == 7)
        #expect(text.insertion == DwgPoint3(x: 20, y: 260, z: 0))

        // The closed polyline: the converter keeps it a POLYLINE or makes it a LWPOLYLINE, by version.
        let polylineEntity = try #require(entities.first { $0.type == "POLYLINE" || $0.type == "LWPOLYLINE" })
        guard case .polyline(let polyline) = polylineEntity.kind else { Issue.record("no polyline"); return }
        #expect(polyline.isClosed)
        #expect(polyline.vertices.map(\.point.xy) == [DwgPoint2(x: 300, y: 200), DwgPoint2(x: 380, y: 200),
                                                       DwgPoint2(x: 380, y: 260), DwgPoint2(x: 300, y: 260)])

        guard case .insert(let insert) = try first("INSERT").kind else { Issue.record("no insert"); return }
        #expect(insert.blockName == "TITLE")
        #expect(insert.insertion == DwgPoint3(x: 230, y: 20, z: 0))
        #expect(insert.scale == DwgPoint3(x: 1, y: 1, z: 1))
        let attributes = insert.attributes.compactMap { entity -> (String, String)? in
            if case .attribute(let attribute) = entity.kind { return (attribute.tag, attribute.text.string) }
            return nil
        }
        #expect(attributes.map(\.0) == ["DWG_NO", "REV"])
        #expect(attributes.map(\.1) == ["A-100", "P02"])

        // Nothing in model space but what was drawn.
        #expect(entities.count == 6)
        #expect(drawing.warnings.isEmpty)
    }

    @Test(arguments: versions.map(\.version).filter { $0 >= .r2000 })
    func layoutsFromR2000(version: DwgVersion) throws {
        let url = Self.versions.first { $0.version == version }!.dxf
        let drawing = try DxfReader.read(contentsOf: url)
        #expect(drawing.layouts.map(\.name).first == "Model")
        #expect(drawing.layouts.count >= 2)
        for layout in drawing.layouts {
            #expect(layout.blockRecord != nil)
            #expect(!layout.blockName.isEmpty)
        }
        #expect(drawing.modelSpace?.layout == drawing.layouts.first?.handle)
        #expect(drawing.objects.values.contains { if case .dictionary = $0.kind { true } else { false } })
    }

    /// The source DXF itself: R12, no handles, no subclasses.
    @Test func readsR12() throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
            .deletingLastPathComponent()
        _ = url
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../scripts/fixtures/source/basic.dxf").standardized
        let drawing = try DxfReader.read(contentsOf: source)
        #expect(drawing.versionName == "AC1009")
        #expect(drawing.version == nil)
        #expect(drawing.layouts.map(\.name) == ["Model"])
        let entities = drawing.entities(in: drawing.layouts[0])
        #expect(entities.map(\.type) == ["LINE", "CIRCLE", "ARC", "TEXT", "POLYLINE", "INSERT"])
        guard case .text(let text) = entities[3].kind else { Issue.record("no text"); return }
        #expect(text.string == "DwgKit fixture ± °")
        #expect(drawing.header.string("$LASTSAVEDBY") == "DwgKit")
        #expect(drawing.header.point("$EXTMAX") == DwgPoint3(x: 420, y: 297, z: 0))
    }
}

/// Binary DXF, as ezdxf writes it (scripts/fixtures/make_binary.py): the same entities as the text it was written from.
struct BinaryDxfTests {
    static let folder = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appending(path: "basic")
    static let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../../scripts/fixtures/source/basic.dxf").standardized

    /// Model space's entities, without what ezdxf changes on writing (R12's handles and owners).
    static func modelSpace(_ url: URL) throws -> [DwgEntity] {
        let drawing = try DxfReader.read(contentsOf: url)
        return drawing.entities(in: drawing.layouts[0]).map { entity in
            var entity = entity
            entity.handle = 0
            entity.owner = 0
            if case .insert(var insert) = entity.kind {
                insert.attributes = insert.attributes.map { var a = $0; a.handle = 0; a.owner = 0; return a }
                entity.kind = .insert(insert)
            }
            return entity
        }
    }

    @Test func twoByteGroupCodes() throws {
        let url = Self.folder.appending(path: "basic-R2018-binary.dxf")
        #expect(try DrawingFormat.detect(contentsOf: url) == .dxf(binary: true))
        let binary = try DxfReader.read(contentsOf: url)
        #expect(binary.format == .dxf(binary: true))
        #expect(binary.versionName == "AC1032")
        let text = try DxfReader.read(contentsOf: Self.folder.appending(path: "basic-R2018.dxf"))
        #expect(binary.entities(in: binary.layouts[0]) == text.entities(in: text.layouts[0]))
        #expect(binary.block(named: "TITLE")?.entities == text.block(named: "TITLE")?.entities)
        #expect(binary.layouts.map(\.name) == text.layouts.map(\.name))
    }

    @Test func oneByteGroupCodesInR12() throws {
        let url = Self.folder.appending(path: "basic-R12-binary.dxf")
        let binary = try Self.modelSpace(url)
        #expect(binary.count == 6)
        #expect(binary == (try Self.modelSpace(Self.source)))
    }

    /// Binary DXF cut short anywhere is refused, not read past its end.
    @Test func truncatedBinaryIsRefused() throws {
        let data = try Data(contentsOf: Self.folder.appending(path: "basic-R2018-binary.dxf"))
        for length in stride(from: 30, to: data.count, by: max(1, data.count / 200)) {
            do {
                _ = try DxfReader.read(data.prefix(length))
            } catch {
                #expect(error is DwgError)
            }
        }
    }
}

/// Damaged DXFs: bytes changed, lines dropped or cut short at random. Each is read or refused, never a crash or a hang.
struct DamagedDxfTests {
    @Test func damagedFilesAreReadOrRefused() throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appending(path: "basic/basic-R2018.dxf")
        let original = try Data(contentsOf: url)
        var generator = SystemRandomNumberGenerator()
        for round in 0..<300 {
            var bytes = Array(original)
            switch round % 3 {
            case 0:
                for _ in 0..<Int.random(in: 1...20, using: &generator) {
                    bytes[Int.random(in: 0..<bytes.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
                }
            case 1:
                var lines = bytes.split(separator: 0x0A, omittingEmptySubsequences: false)
                for _ in 0..<Int.random(in: 1...10, using: &generator) where !lines.isEmpty {
                    lines.remove(at: Int.random(in: 0..<lines.count, using: &generator))
                }
                bytes = Array(lines.joined(separator: [0x0A]))
            default:
                bytes = Array(bytes.prefix(Int.random(in: 0..<bytes.count, using: &generator)))
            }
            do {
                _ = try DxfReader.read(Data(bytes))
            } catch {
                #expect(error is DwgError)
            }
        }
    }

    /// A section with no ENDSEC: what follows is still read.
    @Test func aMissingEndsecDoesntSwallowTheNextSection() throws {
        let text = """
              0
            SECTION
              2
            TABLES
              0
            TABLE
              2
            LAYER
              0
            LAYER
              2
            WALLS
             62
            1
              0
            SECTION
              2
            ENTITIES
              0
            LINE
              8
            WALLS
             10
            1
             20
            2
             11
            3
             21
            4
              0
            ENDSEC
              0
            EOF

            """
        let drawing = try DxfReader.read(Data(text.utf8))
        #expect(drawing.layers.map(\.name) == ["WALLS"])
        #expect(drawing.entities(in: drawing.layouts[0]).map(\.type) == ["LINE"])
    }
}

struct DxfGroupReaderTests {
    @Test func unicodeEscapes() {
        #expect(DxfGroupReader.unescape("\\U+00B1 5\\U+00B0") == "± 5°")
        #expect(DxfGroupReader.unescape("\\\\U+0041") == "\\\\U+0041")
        #expect(DxfGroupReader.unescape("\\U+00") == "\\U+00")
        #expect(DxfGroupReader.unescape("\\U+ZZZZ") == "\\U+ZZZZ")
    }

    @Test func codepages() {
        #expect(DxfGroupReader.encoding(codepage: "ANSI_1252") == .windowsCP1252)
        #expect(DxfGroupReader.encoding(codepage: "ANSI_1251") == .windowsCP1251)
        #expect(DxfGroupReader.encoding(codepage: "ANSI_932") == .shiftJIS)
        #expect(DxfGroupReader.encoding(codepage: "nonsense") == nil)
    }

    @Test func textGroupsAreTypedByCode() throws {
        let text = "  0\r\nSECTION\r\n  2\r\nENTITIES\r\n 10\r\n1.5\r\n 70\r\n  -3\r\n290\r\n1\r\n310\r\n0AFF\r\n  5\r\n1F\r\n 40\r\nnot a number\r\n"
        var reader = try DxfGroupReader(Array(text.utf8))
        #expect(try reader.next() == DwgGroup(0, .string("SECTION")))
        #expect(try reader.next() == DwgGroup(2, .string("ENTITIES")))
        #expect(try reader.next() == DwgGroup(10, .double(1.5)))
        #expect(try reader.next() == DwgGroup(70, .integer(-3)))
        #expect(try reader.next() == DwgGroup(290, .bool(true)))
        #expect(try reader.next() == DwgGroup(310, .bytes([0x0A, 0xFF])))
        let handle = try reader.next()
        #expect(handle?.value.handle == 0x1F)
        #expect(try reader.next() == DwgGroup(40, .string("not a number")))
        #expect(try reader.next() == nil)
    }

    @Test func aGroupCodeThatIsntANumberIsRefused() throws {
        var reader = try DxfGroupReader(Array("  0\nSECTION\nxyz\nfoo\n".utf8))
        _ = try reader.next()
        #expect(throws: DwgError.self) { try reader.next() }
    }

    @Test func aValueMissingAtTheEndIsTruncated() throws {
        var reader = try DxfGroupReader(Array("  0\nSECTION\n  2\n".utf8))
        _ = try reader.next()
        #expect(throws: DwgError.truncated) { try reader.next() }
    }
}

/// Text DXF's control characters, written with a caret.
struct CaretTests {
    @Test func caretsAreRead() {
        #expect(DxfGroupReader.caretDecoded("A^HB^J") == "A\u{8}B\n")
        #expect(DxfGroupReader.caretDecoded("x^ 2") == "x^2")
        #expect(DxfGroupReader.caretDecoded("^@") == "\u{0}")
        #expect(DxfGroupReader.caretDecoded("a^b^") == "a^b^")
        #expect(DxfGroupReader.caretDecoded("^^^ ") == "\u{1E}^")
    }
}
