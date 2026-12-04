import Foundation
import Testing
@testable import DwgKit

/// The fixture drawing as the ODA File Converter wrote it in each DWG version DwgKit reads: every value it was made
/// with is read back, and everything is read as from the DXF the converter made of the same DWG.
struct DwgFixtureTests {
    static let versions = try! Fixtures.versions(of: "basic")

    @Test(arguments: versions.map(\.version))
    func readsTheFixture(version: DwgVersion) throws {
        let fixture = Self.versions.first { $0.version == version }!
        let drawing = try DwgDrawing.read(contentsOf: fixture.dwg)
        #expect(drawing.format == .dwg(version))
        try DxfFixtureTests.check(drawing, version: version)
    }

    @Test(arguments: versions.map(\.version))
    func readsAsTheDxf(version: DwgVersion) throws {
        let fixture = Self.versions.first { $0.version == version }!
        let dwg = try DwgDrawing.read(contentsOf: fixture.dwg)
        let dxf = try DwgDrawing.read(contentsOf: fixture.dxf)
        var differences = [String]()
        Similar.compare(dwg.layers, dxf.layers, "layers", into: &differences)
        Similar.compare(dwg.linetypes, dxf.linetypes, "linetypes", into: &differences)
        Similar.compare(dwg.textStyles, dxf.textStyles, "text styles", into: &differences)
        Similar.compare(dwg.dimensionStyles.map(\.name), dxf.dimensionStyles.map(\.name), "dimension styles",
                        into: &differences)
        Similar.compare(dwg.layouts, dxf.layouts, "layouts", into: &differences)
        for block in dxf.blocks {
            guard let other = dwg.block(named: block.name) else {
                differences.append("no block \(block.name)")
                continue
            }
            Similar.compare(other.basePoint, block.basePoint, "\(block.name) base", into: &differences)
            Similar.compare(other.flags, block.flags, "\(block.name) flags", into: &differences)
            Similar.compare(other.entities, block.entities, "\(block.name) entities", into: &differences)
        }
        #expect(dwg.blocks.count == dxf.blocks.count)
        #expect(differences.isEmpty, "\(differences.joined(separator: "\n"))")
        #expect(dwg.warnings.isEmpty)
    }

    @Test(arguments: versions.map(\.version))
    func readsTheHeader(version: DwgVersion) throws {
        let fixture = Self.versions.first { $0.version == version }!
        let dwg = try DwgDrawing.read(contentsOf: fixture.dwg)
        let dxf = try DwgDrawing.read(contentsOf: fixture.dxf)
        var differences = [String]()
        var compared = 0
        // The converter gives out new handles as it writes the DXF.
        for name in dxf.header.names where name != "$HANDSEED" {
            guard let ours = dwg.header[name] else { continue }
            compared += 1
            // The converter writes R13's codepage in lower case.
            if name == "$DWGCODEPAGE" {
                #expect(ours.first?.value.string?.uppercased() == dxf.header.string(name)?.uppercased())
                continue
            }
            Similar.compare(ours, dxf.header[name]!, name, into: &differences)
        }
        #expect(compared > 140)
        for name in ["$ACADVER", "$DWGCODEPAGE", "$CLAYER", "$TEXTSTYLE", "$CELTYPE", "$DIMSTYLE", "$EXTMIN"] {
            #expect(dwg.header[name] != nil, "\(name)")
        }
        #expect(differences.isEmpty, "\(differences.joined(separator: "\n"))")
    }
}

/// Values compared field by field, numbers to a part in a billion (angles go through degrees in DXF).
enum Similar {
    static func compare(_ a: Any, _ b: Any, _ path: String, into differences: inout [String]) {
        if let x = a as? Double, let y = b as? Double {
            if !(abs(x - y) <= 1e-9 * max(1, abs(x), abs(y)) || x.isNaN && y.isNaN) {
                differences.append("\(path): \(x) vs \(y)")
            }
            return
        }
        let ma = Mirror(reflecting: a), mb = Mirror(reflecting: b)
        if ma.displayStyle == .optional {
            let ca = ma.children.first?.value, cb = mb.children.first?.value
            switch (ca, cb) {
            case (nil, nil): return
            case let (x?, y?): compare(x, y, path, into: &differences)
            default: differences.append("\(path): \(String(describing: ca)) vs \(String(describing: cb))")
            }
            return
        }
        if ma.children.isEmpty || mb.children.isEmpty {
            if String(describing: a) != String(describing: b) { differences.append("\(path): \(a) vs \(b)") }
            return
        }
        if ma.displayStyle == .collection || ma.displayStyle == .dictionary || ma.displayStyle == .set {
            let xs = Array(ma.children), ys = Array(mb.children)
            if xs.count != ys.count {
                differences.append("\(path): \(xs.count) vs \(ys.count) items")
                return
            }
            for (index, (x, y)) in zip(xs, ys).enumerated() {
                compare(x.value, y.value, "\(path)[\(index)]", into: &differences)
            }
            return
        }
        if ma.displayStyle == .enum {
            let xs = Array(ma.children), ys = Array(mb.children)
            guard xs.first?.label == ys.first?.label, xs.count == ys.count else {
                differences.append("\(path): \(a) vs \(b)")
                return
            }
            for (x, y) in zip(xs, ys) { compare(x.value, y.value, "\(path).\(x.label ?? "")", into: &differences) }
            return
        }
        let ys = Dictionary(mb.children.map { ($0.label ?? "", $0.value) }, uniquingKeysWith: { a, _ in a })
        for child in ma.children {
            let label = child.label ?? ""
            guard let other = ys[label] else { continue }
            compare(child.value, other, path + "." + label, into: &differences)
        }
    }
}

/// Damaged DWGs: bytes changed, or cut short, anywhere. Each is read as far as it can be, or refused with a
/// `DwgError`; none crashes or hangs.
struct DamagedDwgTests {
    @Test(arguments: DwgFixtureTests.versions.map(\.version))
    func damagedFilesAreReadOrRefused(version: DwgVersion) throws {
        let fixture = DwgFixtureTests.versions.first { $0.version == version }!
        let original = Array(try Data(contentsOf: fixture.dwg))
        var generator = SystemRandomNumberGenerator()
        for round in 0..<400 {
            var bytes = original
            if round % 4 == 3 {
                bytes = Array(bytes.prefix(Int.random(in: 6..<bytes.count, using: &generator)))
            } else {
                // Past the version, so it's still taken for a DWG.
                for _ in 0..<Int.random(in: 1...(round % 4 == 0 ? 3 : 40), using: &generator) {
                    bytes[Int.random(in: 6..<bytes.count, using: &generator)] = UInt8.random(in: 0...255,
                                                                                            using: &generator)
                }
            }
            do {
                _ = try DwgReader.read(Data(bytes))
            } catch {
                #expect(error is DwgError)
            }
        }
    }
}

/// Every drawing `DWGKIT_CORPUS` lists, read whole: with no warnings, or refused for a reason (an empty file).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DWGKIT_CORPUS"] != nil, "set DWGKIT_CORPUS to a list of drawings"))
struct CorpusDwgTests {
    @Test func everyDrawingIsRead() throws {
        let list = try String(contentsOfFile: ProcessInfo.processInfo.environment["DWGKIT_CORPUS"]!, encoding: .utf8)
        let paths = list.split(whereSeparator: \.isNewline).map(String.init)
        var read = 0, entities = 0, refused: [String: Int] = [:], titled = 0
        for path in paths {
            let name = URL(fileURLWithPath: path).lastPathComponent
            do {
                let drawing = try DwgDrawing.read(contentsOf: URL(fileURLWithPath: path))
                read += 1
                entities += drawing.blocks.reduce(0) { $0 + $1.entities.count }
                #expect(drawing.warnings.isEmpty, "\(name): \(drawing.warnings.prefix(3))")
                #expect(drawing.layouts.first?.name == "Model", "\(name)")
                // A sheet with a drawing number from its title block, not only the file's name.
                let record = drawing.indexRecord()
                if record.sheets.contains(where: { $0.titleBlock?.isFound == true && $0.titleBlock?.number != nil }) {
                    titled += 1
                }
            } catch DwgError.unsupportedVersion(let version) {
                refused[version, default: 0] += 1
            } catch DwgError.empty {
                refused["empty", default: 0] += 1
            } catch {
                Issue.record("\(name): \(error)")
            }
        }
        print("corpus: \(read) read, \(entities) entities, \(titled) with a title block; refused: \(refused)")
        // Phase 4's mark: title blocks in nine drawings of ten.
        #expect(titled * 10 >= read * 9, "\(titled) of \(read) with a title block")
        #expect(refused.keys.allSatisfy { $0 == "empty" })
    }
}
