import Foundation
import Testing
@testable import DwgKit

/// A DWG's sections, R13 to 2018 but 2007: its header's variables are the DXF's, its classes and its objects all there.
struct DwgSectionTests {
    static let versions = try! Fixtures.versions(of: "basic")

    @Test(arguments: versions.map(\.version))
    func readsTheSections(version: DwgVersion) throws {
        let fixture = Self.versions.first { $0.version == version }!
        let bytes = Array(try Data(contentsOf: fixture.dwg))
        let layout = try DwgFileLayout(bytes, version: version)
        let header = try DwgHeaderReader.read(layout.section(.header, in: bytes)!, version: version,
                                              maintenanceVersion: layout.maintenanceVersion, encoding: layout.encoding)
        let dxf = try DxfReader.read(contentsOf: fixture.dxf)
        var differences = [String]()
        var compared = 0
        for name in dxf.header.names where header.header.variables[name] != nil {
            compared += 1
            let a = header.header.variables[name]!, b = dxf.header.variables[name]!
            let same = a.count == b.count && zip(a, b).allSatisfy { x, y in
                guard x.code == y.code else { return false }
                if let p = x.value.double, let q = y.value.double { return abs(p - q) <= 1e-9 * max(1, abs(p), abs(q)) }
                return x.value == y.value
            }
            if !same && name != "$HANDSEED" { differences.append("\(name): \(a) vs \(b)") }
        }
        let missing = dxf.header.names.filter { header.header.variables[$0] == nil }
        print("\(version): \(compared) compared, missing \(missing)")
        for line in differences { print("  " + line) }
        #expect(differences.isEmpty)
        print("classes…")
        let classes = try DwgClassesReader.read(layout.section(.classes, in: bytes)!, version: version,
                                                maintenanceVersion: layout.maintenanceVersion, encoding: layout.encoding)
        // The converter's DXF of a 2010 or later DWG adds a class (CELLSTYLEMAP) and an object of it the DWG hasn't.
        #expect(Set(classes.values.map(\.dxfName)).isSubset(of: Set(dxf.classes.map(\.dxfName))))
        #expect(Set(dxf.classes.map(\.dxfName)).subtracting(classes.values.map(\.dxfName)).isSubset(of: ["CELLSTYLEMAP"]))
        print("map…", classes.count)
        let map = try DwgObjectMapReader.read(layout.section(.objectMap, in: bytes)!, version: version)
        print("\(version): \(classes.count) classes, \(map.count) objects")
        #expect(map.count > 20)
    }
}
