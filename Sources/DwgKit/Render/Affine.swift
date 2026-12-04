import Foundation

/// A 3D affine map, p' = M p + t, M by columns: where the X, Y and Z axes go. Drawing composes them: an entity's
/// own coordinate system, the blocks it's in, a viewport's view, onto the sheet, whose X and Y are what's drawn.
struct DwgAffine: Equatable {
    var x = DwgPoint3(x: 1, y: 0, z: 0)
    var y = DwgPoint3(x: 0, y: 1, z: 0)
    var z = DwgPoint3(x: 0, y: 0, z: 1)
    var t = DwgPoint3.zero

    static let identity = DwgAffine()

    func apply(_ p: DwgPoint3) -> DwgPoint3 {
        DwgPoint3(x: x.x * p.x + y.x * p.y + z.x * p.z + t.x,
                  y: x.y * p.x + y.y * p.y + z.y * p.z + t.y,
                  z: x.z * p.x + y.z * p.y + z.z * p.z + t.z)
    }

    /// Where a point of the plane at `elevation` goes, on the sheet.
    func apply(_ p: DwgPoint2, z elevation: Double = 0) -> DwgPoint2 {
        apply(DwgPoint3(x: p.x, y: p.y, z: elevation)).xy
    }

    /// A direction: no translation.
    func vector(_ v: DwgPoint3) -> DwgPoint3 {
        DwgPoint3(x: x.x * v.x + y.x * v.y + z.x * v.z,
                  y: x.y * v.x + y.y * v.y + z.y * v.z,
                  z: x.z * v.x + y.z * v.y + z.z * v.z)
    }

    /// This after `inner`: inner applied first.
    func concatenating(_ inner: DwgAffine) -> DwgAffine {
        DwgAffine(x: vector(inner.x), y: vector(inner.y), z: vector(inner.z), t: apply(inner.t))
    }

    /// How much it scales lengths on the sheet: the square root of its X–Y determinant's size.
    var scale: Double { sqrt(abs(x.x * y.y - y.x * x.y)) }
    /// Whether it turns the sheet over.
    var isMirrored: Bool { x.x * y.y - y.x * x.y < 0 }

    static func translation(_ p: DwgPoint3) -> DwgAffine { DwgAffine(t: p) }

    static func scaling(_ sx: Double, _ sy: Double, _ sz: Double) -> DwgAffine {
        DwgAffine(x: DwgPoint3(x: sx, y: 0, z: 0), y: DwgPoint3(x: 0, y: sy, z: 0), z: DwgPoint3(x: 0, y: 0, z: sz))
    }

    static func rotation(_ angle: Double) -> DwgAffine {
        let c = cos(angle), s = sin(angle)
        return DwgAffine(x: DwgPoint3(x: c, y: s, z: 0), y: DwgPoint3(x: -s, y: c, z: 0))
    }

    /// From an entity's own coordinate system (its extrusion), by AutoCAD's arbitrary axis rule, to the drawing's.
    static func ocs(_ extrusion: DwgPoint3) -> DwgAffine {
        guard let (ax, ay, n) = axes(extrusion) else { return .identity }
        return DwgAffine(x: ax, y: ay, z: n)
    }

    /// The arbitrary axis rule's X and Y for a Z: nil where Z is the drawing's own.
    static func axes(_ extrusion: DwgPoint3) -> (DwgPoint3, DwgPoint3, DwgPoint3)? {
        let length = (extrusion.x * extrusion.x + extrusion.y * extrusion.y + extrusion.z * extrusion.z).squareRoot()
        guard length > 0 else { return nil }
        let n = DwgPoint3(x: extrusion.x / length, y: extrusion.y / length, z: extrusion.z / length)
        if abs(n.x) < 1e-12, abs(n.y) < 1e-12, n.z > 0 { return nil }
        var ax: DwgPoint3
        if abs(n.x) < 1.0 / 64 && abs(n.y) < 1.0 / 64 {
            ax = DwgPoint3(x: n.z, y: 0, z: -n.x)            // (0,1,0) × N
        } else {
            ax = DwgPoint3(x: -n.y, y: n.x, z: 0)            // (0,0,1) × N
        }
        let al = (ax.x * ax.x + ax.y * ax.y + ax.z * ax.z).squareRoot()
        ax = DwgPoint3(x: ax.x / al, y: ax.y / al, z: ax.z / al)
        let ay = DwgPoint3(x: n.y * ax.z - n.z * ax.y, y: n.z * ax.x - n.x * ax.z, z: n.x * ax.y - n.y * ax.x)
        return (ax, ay, n)
    }

    /// A view along `direction` to `target`: the drawing onto the plane the viewer sees, its X and Y as the arbitrary
    /// axis rule gives them, turned by `twist`.
    static func view(direction: DwgPoint3, target: DwgPoint3, twist: Double) -> DwgAffine {
        var map = DwgAffine.identity
        if let (ax, ay, n) = axes(direction) {
            // The inverse of a rotation is its transpose.
            map = DwgAffine(x: DwgPoint3(x: ax.x, y: ay.x, z: n.x), y: DwgPoint3(x: ax.y, y: ay.y, z: n.y),
                            z: DwgPoint3(x: ax.z, y: ay.z, z: n.z))
        }
        map = map.concatenating(.translation(DwgPoint3(x: -target.x, y: -target.y, z: -target.z)))
        return twist == 0 ? map : DwgAffine.rotation(-twist).concatenating(map)
    }
}
