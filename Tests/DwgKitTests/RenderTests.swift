import Foundation
import Testing
@testable import DwgKit

struct GeometryTests {
    @Test func affineComposition() {
        let move = DwgAffine.translation(DwgPoint3(x: 10, y: 0, z: 0))
        let turn = DwgAffine.rotation(.pi / 2)
        let p = move.concatenating(turn).apply(DwgPoint3(x: 1, y: 0, z: 0))
        #expect(abs(p.x - 10) < 1e-9 && abs(p.y - 1) < 1e-9)
        #expect(DwgAffine.ocs(.zAxis) == .identity)
        // Facing down: X turned over.
        let down = DwgAffine.ocs(DwgPoint3(x: 0, y: 0, z: -1)).apply(DwgPoint3(x: 2, y: 3, z: 0))
        #expect(abs(down.x + 2) < 1e-9 && abs(down.y - 3) < 1e-9)
        #expect(DwgAffine.scaling(2, 3, 1).scale == 6.0.squareRoot())
    }

    @Test func bulges() {
        // Bulge 1 is a half circle, anticlockwise: from (0, 0) to (2, 0) it goes under, through (1, -1).
        var b = DwgPathBuilder(.identity)
        b.move(DwgPoint2(x: 0, y: 0))
        b.bulge(from: DwgPoint2(x: 0, y: 0), to: DwgPoint2(x: 2, y: 0), bulge: 1)
        let points = b.path.polylines(steps: 32).flatMap { $0 }
        #expect(abs((points.map(\.y).min() ?? 0) + 1) < 0.01)
        #expect(points.map(\.y).max()! < 1e-9)
        #expect(abs(points.last!.x - 2) < 1e-9 && abs(points.last!.y) < 1e-9)
        // And -1 over.
        var c = DwgPathBuilder(.identity)
        c.move(DwgPoint2(x: 0, y: 0))
        c.bulge(from: DwgPoint2(x: 0, y: 0), to: DwgPoint2(x: 2, y: 0), bulge: -1)
        #expect(abs((c.path.polylines(steps: 32).flatMap { $0 }.map(\.y).max() ?? 0) - 1) < 0.01)
    }

    @Test func arcs() {
        var b = DwgPathBuilder(.identity)
        b.arc(center: .zero, radius: 10, start: 0, end: .pi / 2, move: true)
        let points = b.path.polylines(steps: 16).flatMap { $0 }
        for p in points { #expect(abs((p.x * p.x + p.y * p.y).squareRoot() - 10) < 0.01) }
        #expect(abs(points.last!.x) < 1e-9 && abs(points.last!.y - 10) < 1e-9)
        // About: its control polygon, a little over the arc.
        #expect(b.path.length >= 10 * .pi / 2 && b.path.length < 10 * .pi / 2 * 1.15)
    }

    @Test func splines() {
        // Degree 1: the control polygon.
        let points = DwgSpline.points(degree: 1, knots: [0, 0, 1, 2, 2],
                                      controlPoints: [.zero, DwgPoint3(x: 1, y: 1, z: 0), DwgPoint3(x: 2, y: 0, z: 0)],
                                      weights: [], fitPoints: [])
        #expect(points.first == .zero)
        #expect(abs(points.last!.x - 2) < 1e-9)
        #expect(points.contains { abs($0.x - 1) < 1e-9 && abs($0.y - 1) < 1e-9 })
        // A quadratic's middle, between its control points.
        let quadratic = DwgSpline.points(degree: 2, knots: [0, 0, 0, 1, 1, 1],
                                         controlPoints: [.zero, DwgPoint3(x: 1, y: 2, z: 0), DwgPoint3(x: 2, y: 0, z: 0)],
                                         weights: [], fitPoints: [])
        let middle = quadratic[quadratic.count / 2]
        #expect(abs(middle.x - 1) < 1e-9 && abs(middle.y - 1) < 1e-9)
    }
}

struct MTextTests {
    @Test func runs() {
        let paragraphs = DwgMTextParser.parse(#"{\fArial|b1|i0;Bold} plain\P\H2x;Big \C1;red"#, height: 2.5)
        #expect(paragraphs.count == 2)
        #expect(paragraphs[0].runs.map(\.text) == ["Bold", " plain"])
        #expect(paragraphs[0].runs[0].font == "Arial" && paragraphs[0].runs[0].bold && paragraphs[0].runs[0].fontIsFamily)
        #expect(paragraphs[0].runs[1].font == nil && !paragraphs[0].runs[1].bold)
        #expect(paragraphs[1].runs.map(\.text) == ["Big ", "red"])
        #expect(paragraphs[1].runs[0].height == 5)
        #expect(paragraphs[1].runs[1].color == DwgColor(index: 1))
    }

    @Test func paragraphAlignmentAndStacks() {
        let paragraphs = DwgMTextParser.parse(#"\pxqc;Centred 1\S1/2;"\Pnext"#, height: 1)
        #expect(paragraphs[0].alignment == 2)
        #expect(paragraphs[0].runs.map(\.text).joined() == "Centred 11/2\"")
    }

    @Test func wrapping() {
        let fonts = DwgFonts()
        let face = DwgFonts.Face(family: DwgFonts.sans, bold: false, italic: false)
        var mtext = DwgEntity.MText(string: "one two three four five six seven eight", insertion: .zero, height: 2.5,
                                    width: 25, attachment: 1, drawingDirection: 1, direction: DwgPoint3(x: 1, y: 0, z: 0),
                                    rotation: 0, style: "STANDARD", lineSpacingStyle: 1, lineSpacingFactor: 1,
                                    backgroundFlags: 0, backgroundColor: nil, backgroundScale: 1.5, extrusion: .zAxis)
        let layout = DwgMTextLayout(mtext, styleFont: { _, _ in face }, fonts: fonts, string: mtext.string,
                                    widthFactor: 1)
        let baselines = Set(layout.pieces.map(\.baseline))
        #expect(baselines.count > 1)
        #expect(layout.pieces.allSatisfy { $0.x + fonts.width($0.run.text.trimmingCharacters(in: .whitespaces), face, size: $0.size) <= 25.1 })
        // The first baseline a capital's height under the top; the next 5/3 of a height under it.
        let sorted = baselines.sorted(by: >)
        #expect(abs(sorted[0] + 2.5) < 1e-9)
        #expect(abs(sorted[0] - sorted[1] - 2.5 * 5 / 3) < 1e-9)
        // Bottom centre: the last line's baseline at the insertion, each line centred on it.
        mtext.attachment = 8
        let bottom = DwgMTextLayout(mtext, styleFont: { _, _ in face }, fonts: fonts, string: mtext.string,
                                    widthFactor: 1)
        #expect(abs(bottom.pieces.map(\.baseline).min()!) < 1e-9)
        #expect(bottom.pieces.map(\.x).min()! < 0)
    }
}

struct FontTests {
    @Test func standIns() {
        let fonts = DwgFonts()
        #expect(fonts.family(font: "txt.shx", family: nil) == DwgFonts.sans)
        #expect(fonts.family(font: "romant", family: nil) == DwgFonts.serif)
        #expect(fonts.face(font: "swissb.ttf", family: nil).bold)
        #expect(fonts.face(font: "arial.ttf", family: "Arial").bold == false)
        #expect(DwgFonts.standIn(family: "Swis721 Cn BT")?.0 == "Arial Narrow")
        #expect(DwgFonts.standIn(family: "Swis721 BlkCn BT")?.1 == true)
        let face = DwgFonts.Face(family: DwgFonts.sans, bold: false, italic: false)
        // Sized so capitals are the text's height.
        #expect(abs(fonts.size(face, capitals: 7) * fonts.capHeight(face) - 7) < 1e-9)
        #expect(fonts.width("WWW", face, size: 10) > fonts.width("iii", face, size: 10))
    }
}

struct ViewTests {
    static func fixture() throws -> DwgDrawing {
        try DwgDrawing.read(contentsOf: Fixtures.versions(of: "basic").first { $0.version == .r2018 }!.dwg)
    }

    @Test func fixtureModelSpace() throws {
        let drawing = try Self.fixture()
        let view = drawing.view(of: drawing.layouts.first { $0.isModel }!)
        let texts = view.displayList.items.compactMap { item -> DwgTextRun? in
            if case .text(let run, _, _) = item { return run }
            return nil
        }
        #expect(Set(texts.map(\.string)).isSuperset(of: ["A-100", "P02"]))
        // The walls are red and dashed, as their layer is: 6 on, 3 off, by the drawing's linetype scale.
        let walls = view.displayList.items.compactMap { item -> DwgStroke? in
            if case .stroke(_, let stroke, _) = item, stroke.dashes != nil { return stroke }
            return nil
        }
        #expect(!walls.isEmpty)
        let ltscale = drawing.header.double("$LTSCALE") ?? 1
        #expect(walls.allSatisfy { $0.dashes == [6 * ltscale, 3 * ltscale] && $0.paint == DwgPaint(rgb: 0xFF0000) })
        #expect(view.width > 0 && view.height > 0)
        #expect(max(view.width, view.height) == DwgView.modelSize)
        // Each output.
        #expect(view.svg().contains(">A-100</text>"))
        #if canImport(CoreGraphics)
        #expect(view.pdf().prefix(4) == Data("%PDF".utf8))
        #expect(view.png()?.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        #endif
        // What's under the drawing number is its attribute.
        let number = view.displayList.items.compactMap { item -> (DwgRect, UInt64)? in
            if case .text(let run, let bounds, let entity) = item, run.string == "A-100" { return (bounds, entity) }
            return nil
        }.first!
        #expect(view.entity(at: number.0.center) == number.1)
    }

    @Test func monochromeAndDark() throws {
        let drawing = try Self.fixture()
        let model = drawing.layouts.first { $0.isModel }!
        let mono = drawing.view(of: model, options: .init(colours: .monochrome))
        for item in mono.displayList.items {
            if case .stroke(_, let stroke, _) = item { #expect(stroke.paint == .black) }
        }
        let dark = drawing.view(of: model, options: .init(background: .dark))
        // Colour 7 is white on dark.
        #expect(dark.displayList.items.contains { item in
            if case .text(let run, _, _) = item { return run.paint == .white }
            return false
        })
        #expect(dark.svg().contains(DwgRenderOptions(background: .dark).backgroundPaint.hex))
    }

    /// A made-up hatch: a 10 × 10 square, lines at 45° every 1, or every 0.01 (too close to see: a tint).
    static func hatch(spacing: Double) -> DwgEntity {
        let square = [DwgPoint3(x: 0, y: 0, z: 0), DwgPoint3(x: 10, y: 0, z: 0), DwgPoint3(x: 10, y: 10, z: 0),
                      DwgPoint3(x: 0, y: 10, z: 0)].map { DwgEntity.Polyline.Vertex(point: $0) }
        let line = DwgEntity.Hatch.PatternLine(angle: .pi / 4, base: .zero,
                                               offset: DwgPoint2(x: -spacing / 2.0.squareRoot(), y: spacing / 2.0.squareRoot()),
                                               dashes: [])
        let hatch = DwgEntity.Hatch(patternName: "ANSI31", isSolid: false, isAssociative: false, elevation: 0,
                                    paths: [.init(flags: 2, vertices: square, isClosed: true, edges: [], sources: [])],
                                    style: 0, patternType: 1, patternAngle: 0, patternScale: 1, isDouble: false,
                                    patternLines: [line], isGradient: false, gradientName: "", gradientColors: [],
                                    extrusion: .zAxis)
        return DwgEntity(type: "HATCH", handle: 0x99, color: DwgColor(index: 5), kind: .hatch(hatch))
    }

    @Test func hatches() throws {
        let drawing = try Self.fixture()
        var renderer = DwgRenderer(drawing: drawing, options: .init(), fonts: DwgFonts())
        renderer.detail = 0.05
        renderer.draw([Self.hatch(spacing: 1)], .init())
        guard case .clip = renderer.list.items.first, case .stroke(let lines, _, _) = renderer.list.items[1],
              case .endClip = renderer.list.items.last else {
            Issue.record("\(renderer.list.items)"); return
        }
        // A line every 1 across the box's diagonal (10√2): about 15.
        let segments = lines.elements.filter { if case .move = $0 { return true }; return false }.count
        #expect(segments >= 14 && segments <= 17)
        var dense = DwgRenderer(drawing: drawing, options: .init(), fonts: DwgFonts())
        dense.detail = 0.05
        dense.draw([Self.hatch(spacing: 0.01)], .init())
        guard case .fill(_, let tint, _, _) = dense.list.items.first else { Issue.record("no tint"); return }
        #expect(tint.alpha < 1)
    }
}

/// Every drawing `DWGKIT_CORPUS` lists, each layout drawn and made a PDF: none crashes, each sheet with something on
/// it draws something, and none takes long.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DWGKIT_CORPUS"] != nil, "set DWGKIT_CORPUS to a list of drawings"))
struct CorpusRenderTests {
    @Test func everySheetIsDrawn() throws {
        let list = try String(contentsOfFile: ProcessInfo.processInfo.environment["DWGKIT_CORPUS"]!, encoding: .utf8)
        var sheets = 0, items = 0, slowest = (0.0, "")
        for path in list.split(whereSeparator: \.isNewline).map(String.init) {
            guard let drawing = try? DwgDrawing.read(contentsOf: URL(fileURLWithPath: path)) else { continue }
            let name = URL(fileURLWithPath: path).lastPathComponent
            for layout in drawing.layouts where drawing.entities(in: layout).contains(where: { entity in
                if case .viewport(let viewport) = entity.kind { return viewport.id != 1 }
                return true
            }) {
                let start = Date()
                let view = drawing.view(of: layout)
                #if canImport(CoreGraphics)
                #expect(view.pdf().count > 100, "\(name) \(layout.name)")
                #endif
                let seconds = Date().timeIntervalSince(start)
                if seconds > slowest.0 { slowest = (seconds, "\(name) \(layout.name)") }
                sheets += 1
                items += view.displayList.items.count
                #expect(!view.displayList.items.isEmpty, "\(name) \(layout.name)")
                #expect(view.width > 0 && view.height > 0 && view.width.isFinite && view.height.isFinite)
            }
        }
        print("corpus: \(sheets) layouts drawn, \(items) items; slowest \(slowest)")
        #expect(slowest.0 < 60, "\(slowest)")
    }
}
