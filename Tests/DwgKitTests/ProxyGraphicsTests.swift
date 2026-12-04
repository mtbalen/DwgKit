import Foundation
import Testing
@testable import DwgKit

/// Writes made-up proxy graphics, as the format lays them out.
enum ProxyWriter {
    static func i32(_ v: Int) -> [UInt8] { withUnsafeBytes(of: Int32(truncatingIfNeeded: v).littleEndian, Array.init) }
    static func f64(_ v: Double) -> [UInt8] { withUnsafeBytes(of: v.bitPattern.littleEndian, Array.init) }
    static func point(_ x: Double, _ y: Double, _ z: Double = 0) -> [UInt8] { f64(x) + f64(y) + f64(z) }
    static func string(_ s: String) -> [UInt8] {
        var b = Array(s.utf8) + [0]
        while b.count % 4 != 0 { b.append(0) }
        return b
    }
    static func unicode(_ s: String) -> [UInt8] {
        var b: [UInt8] = s.utf16.flatMap { u -> [UInt8] in [UInt8(u & 0xFF), UInt8(u >> 8)] } + [0, 0]
        while b.count % 4 != 0 { b.append(0) }
        return b
    }
    static func chunk(_ type: Int, _ data: [UInt8]) -> [UInt8] { i32(data.count + 8) + i32(type) + data }
    static func graphics(_ chunks: [[UInt8]]) -> [UInt8] {
        let body = chunks.flatMap { $0 }
        return i32(body.count + 8) + i32(chunks.count) + body
    }

    /// A red triangle; a circle of radius 5 round (50, 50); a note; a filled square moved 100 to the right; a
    /// second note in UTF-16, on the drawing's second layer.
    static let sample: [UInt8] = graphics([
        chunk(14, i32(1)),
        chunk(6, i32(4) + point(0, 0) + point(10, 0) + point(5, 8) + point(0, 0)),
        chunk(2, point(50, 50) + f64(5) + point(0, 0, 1)),
        chunk(10, point(20, 30) + point(0, 0, 1) + point(1, 0, 0) + f64(2.5) + f64(1) + f64(0) + string("NOTE A")),
        chunk(29, [1.0, 0, 0, 100, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1].flatMap(f64)),
        chunk(20, i32(1)),
        chunk(7, i32(4) + point(0, 0) + point(4, 0) + point(4, 4) + point(0, 4)),
        chunk(31, []),
        chunk(20, i32(0)),
        chunk(16, i32(1)),
        chunk(22, i32(Int(0xC2_00_80_FF))),
        chunk(38, point(0, 60) + point(0, 0, 1) + point(0, 1, 0) + unicode("SEE DETAIL 4") + i32(0) + i32(0)
            + f64(3) + f64(0.8) + f64(0) + f64(0) + i32(0) + i32(0) + i32(0) + i32(0) + i32(0)
            + unicode("romans.shx") + unicode("")),
    ])
}

struct ProxyGraphicsTests {
    @Test func primitives() throws {
        let g = try #require(DwgProxyGraphics(ProxyWriter.sample))
        #expect(g.primitives.count == 5)
        guard case .path(let triangle, let closed, let style) = g.primitives[0] else { Issue.record(); return }
        #expect(triangle.count == 4 && !closed && style.colorIndex == 1)

        guard case .path(let circle, true, _) = g.primitives[1] else { Issue.record(); return }
        #expect(circle.allSatisfy { abs(hypot($0.x - 50, $0.y - 50) - 5) < 1e-9 })

        guard case .text(let note, _) = g.primitives[2] else { Issue.record(); return }
        #expect(note.string == "NOTE A" && note.height == 2.5 && note.position == DwgPoint3(x: 20, y: 30, z: 0))

        // Moved by the transform pushed, and filled.
        guard case .path(let square, true, let filled) = g.primitives[3] else { Issue.record(); return }
        #expect(filled.fill && square.map(\.x).min() == 100 && square.map(\.x).max() == 104)

        // After the pop, back where it was; UTF-16, turned a quarter, in true colour, on layer 1.
        guard case .text(let detail, let s) = g.primitives[4] else { Issue.record(); return }
        #expect(detail.string == "SEE DETAIL 4" && detail.font == "romans.shx" && detail.widthFactor == 0.8)
        #expect(detail.position == DwgPoint3(x: 0, y: 60, z: 0))
        #expect(s.rgb == 0x0080FF && s.layer == 1 && !s.fill)
    }

    @Test func notGraphics() {
        #expect(DwgProxyGraphics([1, 2, 3]) == nil)
        // A chunk running past the end stops the reading, keeping what came before.
        var cut = ProxyWriter.sample
        cut.removeLast(40)
        #expect((DwgProxyGraphics(cut)?.primitives.count ?? 0) == 4)
    }

    @Test func drawnAndSearched() throws {
        var drawing = try ViewTests.fixture()
        let model = drawing.layouts.first { $0.isModel }!
        let i = drawing.blocks.firstIndex { $0.recordHandle == model.blockRecord }!
        let proxy = DwgEntity(type: "MULTILEADER", handle: 0xC001, layer: "0", graphics: ProxyWriter.sample,
                              kind: .other([]))
        drawing.blocks[i].entities.append(proxy)

        let parts = proxy.proxyEntities(layers: drawing.layers)
        #expect(parts.count == 5 && parts.allSatisfy { $0.entity.handle == 0xC001 })
        #expect(parts[0].entity.color == DwgColor(index: 1) && parts[3].fill)
        #expect(parts[4].entity.layer == drawing.layers[1].name)
        if case .text(let t) = parts[4].entity.kind { #expect(abs(t.rotation - .pi / 2) < 1e-12) }

        let view = drawing.view(of: model)
        var strokes = 0, fills = 0
        for item in view.displayList.items {
            switch item {
            case .stroke(_, _, 0xC001): strokes += 1
            case .fill(_, _, _, 0xC001): fills += 1
            default: break
            }
        }
        #expect(strokes >= 2 && fills == 1)
        let runs = view.displayList.items.compactMap { item -> String? in
            if case .text(let run, _, 0xC001) = item { return run.string }
            return nil
        }
        #expect(Set(runs) == ["NOTE A", "SEE DETAIL 4"])

        let text = drawing.text(in: model).map(\.string)
        #expect(text.contains("NOTE A") && text.contains("SEE DETAIL 4"))
    }
}
