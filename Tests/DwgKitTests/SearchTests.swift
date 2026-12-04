import Foundation
import Testing
@testable import DwgKit

/// A made-up drawing: an R12 DXF of TEXT in model space, each (string, x, y, height).
enum SyntheticDrawing {
    static func dxf(_ texts: [(String, Double, Double, Double)]) -> Data {
        var lines = ["0", "SECTION", "2", "HEADER", "9", "$ACADVER", "1", "AC1009", "0", "ENDSEC",
                     "0", "SECTION", "2", "ENTITIES"]
        for (string, x, y, height) in texts {
            lines += ["0", "TEXT", "8", "0", "10", "\(x)", "20", "\(y)", "30", "0", "40", "\(height)", "1", string]
        }
        lines += ["0", "ENDSEC", "0", "EOF"]
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    static func drawing(_ texts: [(String, Double, Double, Double)], fileName: String? = nil) throws -> DwgDrawing {
        var drawing = try DxfReader.read(dxf(texts))
        drawing.fileName = fileName
        return drawing
    }
}

struct TextFormatTests {
    @Test func mtextCodes() {
        #expect(DwgTextFormat.plainMText(#"{\fArial|b1|i0|c0|p34;Ground} floor\PPlan"#) == "Ground floor\nPlan")
        #expect(DwgTextFormat.plainMText(#"\H2.5x;\C1;Scale 1\S1/2; to 1\~1"#) == "Scale 11/2 to 1 1")
        #expect(DwgTextFormat.plainMText(#"\LUnder\l \Oover\o a\\b \{c\}"#) == #"Under over a\b {c}"#)
        #expect(DwgTextFormat.plainMText("%%c50 45%%d %%p0.5 100%%%") == "\u{2300}50 45\u{00B0} \u{00B1}0.5 100%")
        #expect(DwgTextFormat.plainMText(#"\U+00C9tage \pxqc;centre"#) == "Étage centre")
        #expect(DwgTextFormat.plainMText(#"\A1;\Q15;\T1.1;\W0.8;text"#) == "text")
    }

    @Test func textCodes() {
        #expect(DwgTextFormat.plainText("%%uUNDERLINED%%u %%c10") == "UNDERLINED \u{2300}10")
        #expect(DwgTextFormat.plainText("%%176") == "°")
        #expect(DwgTextFormat.plainText("plain") == "plain")
        #expect(DwgTextFormat.plainText(#"\U+2014"#) == "—")
    }
}

struct TransformTests {
    @Test func placingABlock() {
        // Rotated a quarter turn, scaled by 2, base point (1, 0): the base lands on the insertion point.
        let t = DwgTransform.placing(at: DwgPoint2(x: 10, y: 5), rotation: .pi / 2, scaleX: 2, scaleY: 2,
                                     base: DwgPoint2(x: 1, y: 0))
        let base = t.apply(DwgPoint2(x: 1, y: 0))
        #expect(abs(base.x - 10) < 1e-9 && abs(base.y - 5) < 1e-9)
        let p = t.apply(DwgPoint2(x: 2, y: 0))
        #expect(abs(p.x - 10) < 1e-9 && abs(p.y - 7) < 1e-9)
        #expect(abs(t.scale - 2) < 1e-9)
        #expect(abs(t.rotation - .pi / 2) < 1e-9)
    }

    @Test func nesting() {
        let outer = DwgTransform.placing(at: DwgPoint2(x: 100, y: 0), rotation: 0, scaleX: 1, scaleY: 1, base: .init(x: 0, y: 0))
        let inner = DwgTransform.placing(at: DwgPoint2(x: 0, y: 0), rotation: 0, scaleX: -1, scaleY: 1, base: .init(x: 0, y: 0))
        let both = outer.concatenating(inner)
        let p = both.apply(DwgPoint2(x: 3, y: 4))
        #expect(p.x == 97 && p.y == 4)
        #expect(both.isMirrored)
    }

    @Test func ocsFacingDown() {
        // Extrusion (0, 0, -1): X is mirrored.
        let t = DwgTransform.ocs(DwgPoint3(x: 0, y: 0, z: -1))
        let p = t.apply(DwgPoint2(x: 2, y: 3))
        #expect(abs(p.x + 2) < 1e-9 && abs(p.y - 3) < 1e-9)
    }
}

struct TitleBlockTests {
    @Test func readingOrder() throws {
        let drawing = try SyntheticDrawing.drawing([("second", 10, 0, 2), ("third", 0, -10, 2), ("first", 0, 0.3, 2)])
        let model = try #require(drawing.layouts.first { $0.isModel })
        #expect(drawing.text(in: model).map(\.string) == ["first", "second", "third"])
    }

    @Test func labelsBelowAndRight() throws {
        let drawing = try SyntheticDrawing.drawing([
            ("DRAWING NUMBER", 0, 20, 1), ("AB", 0, 16, 2.5), ("-", 4, 16, 2.5), ("123", 6, 16, 2.5),
            ("REVISION", 40, 20, 1), ("C03", 40, 16, 2.5),
            ("TITLE:", 0, 10, 1), ("GROUND FLOOR", 6, 10, 1),
            ("SCALE", 0, 4, 1), ("1:100 @ A1", 0, 1, 2), ("CONSULTANT", 20, 4, 1), ("Someone & Co", 20, 1, 2),
            ("CHECKED", 60, 20, 1), ("2 of 3", 60, 16, 2),
        ])
        let model = try #require(drawing.layouts.first { $0.isModel })
        let block = try #require(drawing.titleBlock(in: model) as DwgTitleBlock?)
        #expect(block.number == "AB-123")
        #expect(block.fields[.number]?.source == .label)
        #expect(block.revision == "C03")
        #expect(block.title == "GROUND FLOOR")
        #expect(block[.scale] == "1:100 @ A1")
        #expect(block[.checkedBy] == nil)
        #expect(block.isFound)
    }

    @Test func revisionTableBelowItsRows() throws {
        // Headings under the rows, as many title blocks have them; the date and description columns centred.
        let drawing = try SyntheticDrawing.drawing([
            ("P02", 0, 26, 2), ("03/04/2023", 10, 26, 2), ("SECOND ISSUE", 30, 26, 2), ("AB", 60, 26, 2),
            ("P01", 0, 23, 2), ("01/02/2023", 10, 23, 2), ("FIRST ISSUE", 30, 23, 2), ("AB", 60, 23, 2),
            ("REV", 0, 20, 1.5), ("DATE", 13, 20, 1.5), ("DESCRIPTION", 31, 20, 1.5), ("BY", 60, 20, 1.5),
        ], fileName: "XY-200.dxf")
        let model = try #require(drawing.layouts.first { $0.isModel })
        let block = try #require(drawing.titleBlock(in: model) as DwgTitleBlock?)
        #expect(block.revisions.map(\.revision) == ["P01", "P02"])
        #expect(block.revisions.map(\.date) == ["01/02/2023", "03/04/2023"])
        #expect(block.revisions.map(\.description) == ["FIRST ISSUE", "SECOND ISSUE"])
        #expect(block.revisions.map(\.drawnBy) == ["AB", "AB"])
        #expect(block.revision == "P02")
        #expect(block.fields[.revision]?.source == .revisionTable)
        #expect(block[.date] == "03/04/2023")
        #expect(block.number == "XY-200")
        #expect(block.fields[.number]?.source == .fileName)
    }

    @Test func fileNames() {
        func parse(_ name: String) -> (String?, String?) {
            var finder = DwgTitleBlockFinder(texts: [])
            finder.fillFromFileName(name)
            return (finder.block.number, finder.block.revision)
        }
        #expect(parse("A-1234-P05.dwg") == ("A-1234", "P05"))
        #expect(parse("SK 100 Rev C.dwg") == ("SK 100", "C"))
        #expect(parse("GA-01 (B).dxf") == ("GA-01", "B"))
        #expect(parse("AB12-XYZ-ZZ-00-DR-A-100100.dwg") == ("AB12-XYZ-ZZ-00-DR-A-100100", nil))
        #expect(parse("plan.dwg") == (nil, nil))
    }

    @Test func tags() {
        #expect(DwgTitleBlockFinder.splitTag("DRAWING_NO") == ("DRAWING NO", nil))
        #expect(DwgTitleBlockFinder.splitTag("3_REV_DATE") == ("REV DATE", 3))
        #expect(DwgTitleBlockFinder.splitTag("TITLE2") == ("TITLE", 2))
        #expect(DwgTitleBlockFinder.revisionColumn("REV DATE") == .date)
        #expect(DwgTitleBlockFinder.revisionColumn("REV DESC") == .description)
        #expect(DwgTitleBlockFinder.revisionColumn("REV CHKD") == .checkedBy)
        #expect(DwgTitleBlockFinder.revisionColumn("REV") == .revision)
        #expect(DwgTitleBlockFinder.revisionColumn("DATE") == nil)
    }

    @Test func plausibleValues() {
        #expect(DwgTitleWords.plausible("NTS @ A1", for: .scale))
        #expect(DwgTitleWords.plausible("2022.07.14", for: .date))
        #expect(!DwgTitleWords.plausible("ISSUED FOR CONSTRUCTION", for: .date))
        #expect(!DwgTitleWords.plausible("12/03/2021", for: .number))
        #expect(!DwgTitleWords.plausible("2 of 3", for: .checkedBy))
        #expect(DwgTitleWords.field(ofLabel: "Drawing No.")?.field == .number)
        #expect(DwgTitleWords.field(ofLabel: "XYZ PROJECT NUMBER")?.field == .projectNumber)
        #expect(DwgTitleWords.field(ofLabel: "STATUS DESCRIPTION:")?.field == .status)
    }

    /// The fixture's title block: a TITLE block's attributes, in model space.
    @Test(arguments: try! Fixtures.versions(of: "basic").map(\.version))
    func fixtureAttributes(version: DwgVersion) throws {
        let urls = try Fixtures.versions(of: "basic").first { $0.version == version }!
        for drawing in [try DwgReader.read(contentsOf: urls.dwg), try DxfReader.read(contentsOf: urls.dxf)] {
            let sheet = try #require(drawing.sheets.first { $0.titleBlock?.isFound == true })
            let block = try #require(sheet.titleBlock)
            #expect(block.number == "A-100")
            #expect(block.revision == "P02")
            #expect(block.fields[.number]?.source == .attribute)
            #expect(block.fields[.number]?.foundBy == "DWG_NO")
        }
    }
}

struct IndexRecordTests {
    @Test func fixture() throws {
        let url = try Fixtures.versions(of: "basic").first { $0.version == .r2018 }!.dwg
        let drawing = try DwgReader.read(contentsOf: url)
        let record = drawing.indexRecord()
        #expect(record.fileName == "basic-R2018.dwg")
        #expect(record.format == "DWG")
        #expect(record.version == "AC1032")
        #expect(record.number == "A-100")
        #expect(record.revision == "P02")
        #expect(record.layers.contains("WALLS"))
        #expect(record.blocks.contains("TITLE"))
        #expect(record.text.flatMap(\.text).contains("A-100"))
        #expect(record.created != nil)
        #expect(record.warnings.isEmpty)
        let json = try JSONEncoder().encode(record)
        #expect(try JSONDecoder().decode(DwgIndexRecord.self, from: json) == record)
    }
}
