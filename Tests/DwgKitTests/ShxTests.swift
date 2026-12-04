import Foundation
import Testing
@testable import DwgKit

/// Writes made-up SHX files, as the format lays them out, for the tests.
enum ShxWriter {
    static func u16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
    static func u32(_ v: Int) -> [UInt8] { u16(v & 0xFFFF) + u16(v >> 16) }

    /// A shape font: capitals `above` high, its shapes by number (each a specification; its closing 0 added).
    static func shapes(above: UInt8, below: UInt8, _ glyphs: [Int: [UInt8]]) -> Data {
        var entries: [(Int, [UInt8])] = [(0, Array("TEST".utf8) + [0, above, below, 0, 0])]
        for (code, spec) in glyphs.sorted(by: { $0.key < $1.key }) { entries.append((code, [0] + spec + [0])) }
        var out = Array("AutoCAD-86 shapes 1.0\r\n".utf8) + [0x1A]
        out += u16(entries[1].0) + u16(entries.last!.0) + u16(entries.count)
        for (code, bytes) in entries { out += u16(code) + u16(bytes.count) }
        for (_, bytes) in entries { out += bytes }
        return Data(out)
    }

    static func unifont(above: UInt8, below: UInt8, _ glyphs: [Int: [UInt8]]) -> Data {
        let info = Array("UNI".utf8) + [0, above, below, 0, 0, 0, 0]
        var out = Array("AutoCAD-86 unifont 1.0\r\n".utf8) + [0x1A]
        out += u32(glyphs.count + 1) + u16(info.count) + info
        for (code, spec) in glyphs.sorted(by: { $0.key < $1.key }) {
            let bytes = [0] + spec + [0]
            out += u16(code) + u16(bytes.count) + bytes
        }
        return Data(out)
    }

    static func bigfont(above: UInt8, ranges: [(Int, Int)], _ glyphs: [Int: [UInt8]]) -> Data {
        var entries: [(Int, [UInt8])] = [(0, Array("BIG".utf8) + [0, above, 0, 0, 0])]
        for (code, spec) in glyphs.sorted(by: { $0.key < $1.key }) { entries.append((code, [0] + spec + [0])) }
        var out = Array("AutoCAD-86 bigfont 1.0\r\n".utf8) + [0x1A]
        out += u16(0) + u16(entries.count) + u16(ranges.count)
        for (lo, hi) in ranges { out += u16(lo) + u16(hi) }
        var offset = out.count + entries.count * 8
        for (code, bytes) in entries {
            out += u16(code) + u16(bytes.count) + u32(offset)
            offset += bytes.count
        }
        for (_, bytes) in entries { out += bytes }
        return Data(out)
    }

    /// A small font, capitals 10 high, using each kind of pen move.
    static let font: Data = shapes(above: 10, below: 2, [
        // Space: a move.
        32: [0x02, 0x60],
        // ?: a line along the baseline.
        63: [0x40, 0x02, 0x20],
        // 2: L as a subshape, then a vertical-only move passed over.
        50: [0x07, 76, 0x0E, 0x44],
        // I: up 5 at twice the scale, back down 10 at the scale it was.
        73: [0x04, 2, 0x54, 0x03, 2, 0x02, 0xAC, 0x20],
        // L: up, then down and along.
        76: [0x02, 0xA4, 0x01, 0xAC, 0x60, 0x02, 0x20],
        // O: a whole circle of octants, radius 4, round (4, 5).
        79: [0x02, 0x08, 8, 5, 0x01, 0x0A, 4, 0x00, 0x02, 0x08, 2, 0xFB],
        // T: a line along the top, then back where it started (pushed and popped).
        84: [0x05, 0x02, 0x08, 0, 10, 0x01, 0x60, 0x02, 0x06, 0x80],
        // U: a half circle, by its bulge, from (0, 4) to (4, 4).
        85: [0x02, 0x08, 0, 4, 0x01, 0x0C, 4, 0, 127, 0x02, 0x08, 2, 0xFC],
        // V: down and up, by a string of moves.
        86: [0x02, 0x08, 0, 10, 0x01, 0x09, 3, 0xF6, 3, 10, 0, 0, 0x02, 0x08, 2, 0xF6],
        // The degree sign, %%d: a small square up top.
        127: [0x02, 0x08, 0, 8, 0x01, 0x20, 0x24, 0x28, 0x2C, 0x02, 0x08, 3, 0xF8],
    ])

    static func folder(_ files: [String: Data]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, data) in files { try data.write(to: dir.appendingPathComponent(name)) }
        return dir
    }
}

struct ShxTests {
    func near(_ a: DwgPoint2, _ x: Double, _ y: Double, _ tolerance: Double = 1e-6) -> Bool {
        abs(a.x - x) < tolerance && abs(a.y - y) < tolerance
    }

    @Test func shapeFont() throws {
        let font = try #require(DwgShxFont(data: ShxWriter.font))
        #expect(font.kind == .shapes && font.name == "TEST" && font.above == 10 && font.below == 2)

        let l = try #require(font.glyph(76))
        #expect(l.strokes.count == 1 && l.strokes[0].count == 3)
        #expect(near(l.strokes[0][0], 0, 10) && near(l.strokes[0][1], 0, 0) && near(l.strokes[0][2], 6, 0))
        #expect(near(l.advance, 8, 0))

        let o = try #require(font.glyph(79))
        let ring = o.strokes.flatMap { $0 }
        #expect(abs(ring.map(\.y).max()! - 9) < 1e-6 && abs(ring.map(\.y).min()! - 1) < 1e-6)
        #expect(abs(ring.map(\.x).min()!) < 1e-6 && near(ring.last!, 8, 5))
        #expect(near(o.advance, 10, 0))

        // A positive bulge goes to the right of the way it's going: under, here.
        let u = try #require(font.glyph(85))
        #expect(abs(u.strokes[0].map(\.y).min()! - 2) < 1e-6 && near(u.strokes[0].last!, 4, 4))

        let two = try #require(font.glyph(50))
        #expect(two.strokes.count == 1 && near(two.advance, 8, 0))

        let t = try #require(font.glyph(84))
        #expect(t.strokes.count == 1 && near(t.strokes[0][0], 0, 10) && near(t.strokes[0][1], 6, 10))
        #expect(near(t.advance, 8, 0))

        let i = try #require(font.glyph(73))
        #expect(near(i.strokes[0][1], 0, 10) && near(i.advance, 2, 0))

        let v = try #require(font.glyph(86))
        #expect(v.strokes[0].count == 3 && near(v.strokes[0][1], 3, 0) && near(v.advance, 8, 0))

        // %%d is 127 in AutoCAD's text fonts; what isn't there is nil.
        #expect(font.code(for: "\u{00B0}") == 127)
        #expect(font.code(for: "L") == 76 && font.code(for: "Z") == nil)
    }

    @Test func notShx() {
        #expect(DwgShxFont(data: Data("hello".utf8)) == nil)
        #expect(DwgShxFont(data: Data("AutoCAD-86 shapes 1.0\r\n\u{1A}\u{1}".utf8)) == nil)
    }

    @Test func unifontAndBigFont() throws {
        let uni = try #require(DwgShxFont(data: ShxWriter.unifont(above: 8, below: 2, [
            0x41: [0x07, 0x23, 0x00],
            0x2300: [0x80],
        ])))
        #expect(uni.kind == .unifont && uni.above == 8)
        // Its subshapes are numbered by two bytes; ⌀ is found by either of its code points.
        #expect(uni.glyph(0x41)?.strokes.first?.last.map { near($0, 8, 0) } == true)
        #expect(uni.code(for: "\u{2205}") == 0x2300)

        // 日 in Shift-JIS is 93 FA.
        let big = try #require(DwgShxFont(data: ShxWriter.bigfont(above: 8, ranges: [(0x81, 0x9F)], [
            0x93FA: [0x80, 0x02, 0x10],
        ])))
        #expect(big.kind == .bigfont && big.above == 8)
        #expect(big.code(for: "日", encoding: .shiftJIS) == 0x93FA)
        #expect(near(big.glyph(0x93FA)!.advance, 9, 0))
    }

    @Test func fontsFolder() throws {
        let dir = try ShxWriter.folder(["simplex.SHX": ShxWriter.font])
        defer { try? FileManager.default.removeItem(at: dir) }
        let fonts = DwgFonts(folders: [dir])
        // An SHX font not given is drawn in simplex, as AutoCAD would; a TrueType font isn't.
        let romans = fonts.face(font: "romans.shx", family: nil)
        #expect(romans.shx == "simplex")
        #expect(fonts.face(font: "arial.ttf", family: nil).shx == nil)
        #expect(fonts.face(font: "", family: "Arial").shx == nil)
        #expect(fonts.capHeight(romans) == 1)
        // Capitals 10 high in a font whose are 10: its own units. Z isn't there: a question mark.
        #expect(abs(fonts.width("LL", romans, size: 10) - 16) < 1e-9)
        #expect(abs(fonts.width("LZ", romans, size: 5) - 7) < 1e-9)
        // Without the folder, none.
        #expect(DwgFonts().face(font: "romans.shx", family: nil).shx == nil)
    }

    @Test func drawnInShx() throws {
        let dir = try ShxWriter.folder(["txt.shx": ShxWriter.font])
        defer { try? FileManager.default.removeItem(at: dir) }
        let drawing = try ViewTests.fixture()
        let model = drawing.layouts.first { $0.isModel }!
        let plain = drawing.view(of: model)
        let view = drawing.view(of: model, options: .init(fontFolders: [dir]))
        let texts = view.displayList.items.compactMap { item -> (DwgTextRun, UInt64)? in
            if case .text(let run, _, let entity) = item { return (run, entity) }
            return nil
        }
        // The same text, kept unseen, each over strokes from its entity.
        #expect(Set(texts.map(\.0.string)).isSuperset(of: ["A-100", "P02"]))
        let shx = texts.filter { ["A-100", "P02"].contains($0.0.string) }
        #expect(!shx.isEmpty && shx.allSatisfy { $0.0.invisible })
        let stroked = Set(view.displayList.items.compactMap { item -> UInt64? in
            if case .stroke(_, let stroke, let entity) = item, stroke.dashes == nil { return entity }
            return nil
        })
        #expect(shx.allSatisfy { stroked.contains($0.1) })
        #expect(plain.displayList.items.allSatisfy { item in
            if case .text(let run, _, _) = item { return !run.invisible }
            return true
        })
        #expect(view.svg().contains("fill-opacity=\"0\" xml:space=\"preserve\">A-100</text>"))
        #if canImport(CoreGraphics)
        #expect(view.pdf().prefix(4) == Data("%PDF".utf8))
        #endif
    }
}
