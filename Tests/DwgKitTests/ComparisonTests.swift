import Foundation
import Testing
@testable import DwgKit

struct ComparisonTests {
    /// The fixture, its model space's entities changed by `change`.
    static func revised(_ change: (inout [DwgEntity], inout DwgDrawing) -> Void) throws -> (DwgDrawing, DwgDrawing) {
        let old = try ViewTests.fixture()
        var new = old
        let model = new.layouts.first { $0.isModel }!
        let i = new.blocks.firstIndex { $0.recordHandle == model.blockRecord }!
        var entities = new.blocks[i].entities
        change(&entities, &new)
        new.blocks[i].entities = entities
        return (old, new)
    }

    static func line(_ handle: UInt64, _ a: DwgPoint3, _ b: DwgPoint3) -> DwgEntity {
        DwgEntity(type: "LINE", handle: handle, layer: "0", kind: .line(.init(start: a, end: b, thickness: 0,
                                                                             extrusion: .zAxis)))
    }

    @Test func sameDrawing() throws {
        let drawing = try ViewTests.fixture()
        let comparison = DwgComparison(old: drawing, new: drawing)
        #expect(comparison.isEmpty)
        #expect(comparison.summary == ["No changes"])
        #expect(comparison.layouts.map(\.new) == ["Model", "Layout1"])
    }

    @Test func handlesRenumbered() throws {
        // As Revit exports: the same drawing, every entity's handle new. Nothing changed.
        let (old, new) = try Self.revised { entities, _ in
            for i in entities.indices { entities[i].handle += 0x10000 }
        }
        let comparison = DwgComparison(old: old, new: new)
        #expect(comparison.entities.isEmpty)
        #expect(comparison.text.isEmpty)
    }

    @Test func edits() throws {
        var movedHandle: UInt64 = 0, removedHandle: UInt64 = 0
        let (old, new) = try Self.revised { entities, drawing in
            // A line moved 50 to the right.
            let l = entities.firstIndex { $0.type == "LINE" }!
            movedHandle = entities[l].handle
            if case .line(var line) = entities[l].kind {
                line.start.x += 50
                line.end.x += 50
                entities[l].kind = .line(line)
            }
            // The text changed.
            let t = entities.firstIndex { $0.type == "TEXT" }!
            if case .text(var text) = entities[t].kind {
                text.string = "DwgKit revised fixture"
                entities[t].kind = .text(text)
            }
            // Something else removed.
            let r = entities.lastIndex { !["LINE", "TEXT", "INSERT", "VIEWPORT"].contains($0.type) }!
            removedHandle = entities[r].handle
            entities.remove(at: r)
            // A line added, far off.
            entities.append(Self.line(0xA001, DwgPoint3(x: 500, y: 500, z: 0), DwgPoint3(x: 600, y: 500, z: 0)))
            // A revision cloud round it, and a revision triangle beside it.
            let cloud = (0..<8).map { k -> DwgEntity.Polyline.Vertex in
                let a = Double(k) / 8 * 2 * .pi
                return .init(point: DwgPoint3(x: 550 + 70 * cos(a), y: 500 + 30 * sin(a), z: 0), bulge: -0.6)
            }
            entities.append(DwgEntity(type: "LWPOLYLINE", handle: 0xA002, layer: "0", kind: .polyline(.init(
                flags: 1, vertices: cloud, constantWidth: 0, elevation: 0, thickness: 0, extrusion: .zAxis,
                isHeavy: false))))
            var triangle = drawing.blocks[0]
            triangle.name = "REV_TRIANGLE"
            triangle.recordHandle = 0xB000
            triangle.handle = 0xB001
            let corners = [DwgPoint3(x: 0, y: 0, z: 0), DwgPoint3(x: 6, y: 0, z: 0), DwgPoint3(x: 3, y: 5, z: 0)]
            triangle.entities = [DwgEntity(type: "LWPOLYLINE", handle: 0xB002, layer: "0", kind: .polyline(.init(
                flags: 1, vertices: corners.map { .init(point: $0) }, constantWidth: 0, elevation: 0, thickness: 0,
                extrusion: .zAxis, isHeavy: false)))]
            drawing.blocks.append(triangle)
            let label = DwgEntity.Text(string: "B", insertion: DwgPoint3(x: 632, y: 521, z: 0), alignmentPoint: nil,
                                       height: 2.5, rotation: 0, widthFactor: 1, oblique: 0, style: "Standard",
                                       generation: 0, horizontalAlignment: 0, verticalAlignment: 0, thickness: 0,
                                       extrusion: .zAxis)
            let attribute = DwgEntity(type: "ATTRIB", handle: 0xA004, layer: "0",
                                      kind: .attribute(.init(tag: "REVISION_MARK", text: label, flags: 0)))
            entities.append(DwgEntity(type: "INSERT", handle: 0xA003, layer: "0", kind: .insert(.init(
                blockName: "REV_TRIANGLE", insertion: DwgPoint3(x: 630, y: 520, z: 0), scale: DwgPoint3(x: 1, y: 1, z: 1),
                rotation: 0, columns: 1, rows: 1, columnSpacing: 0, rowSpacing: 0, attributes: [attribute],
                extrusion: .zAxis))))
            // The title block's revision.
            for i in entities.indices {
                guard case .insert(var insert) = entities[i].kind else { continue }
                for j in insert.attributes.indices {
                    guard case .attribute(var a) = insert.attributes[j].kind, a.tag == "REV" else { continue }
                    a.text.string = "P03"
                    insert.attributes[j].kind = .attribute(a)
                }
                entities[i].kind = .insert(insert)
            }
        }
        let c = DwgComparison(old: old, new: new, layout: "Model")
        #expect(c.titleBlock.contains { $0.field == .revision && $0.old == "P02" && $0.new == "P03" })

        let moved = c.entities.first { $0.old == movedHandle }
        #expect(moved?.kind == .moved)
        #expect(abs((moved?.offset?.x ?? 0) - 50) < 1e-6 && abs(moved?.offset?.y ?? 1) < 1e-6)
        #expect(c.entities.contains { $0.kind == .removed && $0.old == removedHandle })
        #expect(c.entities.contains { $0.kind == .added && $0.new == 0xA001 })

        let text = c.text.first { $0.kind == .changed && $0.new?.string == "DwgKit revised fixture" }
        #expect(text?.words.filter { $0.kind == .added }.map(\.text) == ["revised"])
        #expect(text?.words.first == DwgComparison.Word(kind: .same, text: "DwgKit"))
        #expect(c.text.contains { $0.kind == .changed && $0.old?.string == "P02" && $0.new?.string == "P03" })

        let cloud = c.clouds.first { $0.kind == .cloud }
        #expect(cloud?.isNew == true && cloud?.handle == 0xA002)
        // The line it's drawn round is inside it.
        #expect((cloud?.changes ?? 0) >= 1)
        #expect(c.clouds.contains { $0.kind == .triangle && $0.label == "B" && $0.isNew })

        let summary = c.summary.joined(separator: "\n")
        #expect(summary.contains("Revision: P02 → P03"))
        #expect(summary.contains("1 new revision cloud"))
        #expect(summary.contains("1 new revision triangle (B)"))

        // The overlay: red for what went, green for what came, grey for the rest.
        let overlay = try #require(c.overlay(layout: "Model"))
        let paints = Set(overlay.displayList.items.compactMap { item -> String? in
            if case .stroke(_, let s, _) = item { return s.paint.hex }
            return nil
        })
        #expect(paints.isSuperset(of: ["#D7261E", "#1A9E3C", "#B4B4B4"]))
    }

    @Test func words() {
        let w = DwgComparison.words("the old wall here", "the new wall")
        #expect(w.map(\.kind) == [.same, .removed, .added, .same, .removed])
        #expect(w.filter { $0.kind != .removed }.map(\.text).joined(separator: " ") == "the new wall")
    }

    @Test func clouds() {
        func polyline(_ bulges: [Double], closed: Bool = true) -> DwgEntity {
            let vertices = bulges.enumerated().map { k, b in
                DwgEntity.Polyline.Vertex(point: DwgPoint3(x: cos(Double(k)), y: sin(Double(k)), z: 0), bulge: b)
            }
            return DwgEntity(type: "LWPOLYLINE", kind: .polyline(.init(flags: closed ? 1 : 0, vertices: vertices,
                constantWidth: 0, elevation: 0, thickness: 0, extrusion: .zAxis, isHeavy: false)))
        }
        #expect(Space.isCloud(polyline(Array(repeating: 0.5, count: 10)), tolerance: 1e-9))
        #expect(!Space.isCloud(polyline(Array(repeating: 0, count: 10)), tolerance: 1e-9))
        // Arcs both ways: a wavy line, not a cloud.
        #expect(!Space.isCloud(polyline((0..<10).map { $0 % 2 == 0 ? 0.5 : -0.5 }), tolerance: 1e-9))
        #expect(!Space.isCloud(polyline([0.5, 0.5, 0.5]), tolerance: 1e-9))
        var marked = polyline(Array(repeating: 0, count: 4))
        marked.extendedData = ["RevcloudProps": []]
        #expect(Space.isCloud(marked, tolerance: 1e-9))
    }
}
