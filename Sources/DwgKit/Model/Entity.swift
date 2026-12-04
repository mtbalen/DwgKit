import Foundation

/// An entity: what a drawing draws. Its common properties, and what kind it is with its own.
///
/// Geometry is as the file keeps it, so DXF and DWG give the same: points of circles, arcs, text, polylines, solids,
/// block references and hatches in the entity's own coordinate system (its `extrusion` the Z axis of it), others in
/// the drawing's. Angles are in radians, as DWG keeps them (DXF's degrees are converted).
public struct DwgEntity: Equatable, Sendable {
    /// Its type as DXF names it: LINE, LWPOLYLINE, INSERT, ACAD_PROXY_ENTITY.
    public var type: String
    public var handle: UInt64
    /// The block record it belongs to (model space, a layout's paper space, or a block), where the file says.
    public var owner: UInt64
    public var layer: String
    /// Its linetype's name, or BYLAYER or BYBLOCK.
    public var linetype: String
    public var color: DwgColor
    public var lineweight: DwgLineweight
    public var linetypeScale: Double
    public var isVisible: Bool
    /// In paper space, in a file that says so (R12, and the active layout's entities in later DXF).
    public var isInPaperSpace: Bool
    /// Transparency as the file keeps it (0x02000000 + alpha 0–255, or by layer or block), where it has one.
    public var transparency: Int32?
    /// Extended data, by the application that wrote it, in DXF's groups (1000 to 1071).
    public var extendedData: [String: [DwgGroup]]
    /// What it looks like as the program that made it drew it (proxy graphics), where the file keeps that: how an
    /// object of another program's (Civil 3D's, a REGION's body) is drawn without that program.
    public var graphics: [UInt8]?
    public var kind: Kind

    public init(type: String, handle: UInt64 = 0, owner: UInt64 = 0, layer: String = "0", linetype: String = "BYLAYER",
                color: DwgColor = .byLayer, lineweight: DwgLineweight = .byLayer, linetypeScale: Double = 1,
                isVisible: Bool = true, isInPaperSpace: Bool = false, transparency: Int32? = nil,
                extendedData: [String: [DwgGroup]] = [:], graphics: [UInt8]? = nil, kind: Kind) {
        self.type = type
        self.handle = handle
        self.owner = owner
        self.layer = layer
        self.linetype = linetype
        self.color = color
        self.lineweight = lineweight
        self.linetypeScale = linetypeScale
        self.isVisible = isVisible
        self.isInPaperSpace = isInPaperSpace
        self.transparency = transparency
        self.extendedData = extendedData
        self.graphics = graphics
        self.kind = kind
    }

    public enum Kind: Equatable, Sendable {
        case line(Line)
        /// RAY (from a point, one way) and XLINE (through it, both ways).
        case ray(Ray)
        case point(Point)
        case circle(Circle)
        case arc(Arc)
        case ellipse(Ellipse)
        case spline(Spline)
        /// LWPOLYLINE, and POLYLINE with its vertices.
        case polyline(Polyline)
        /// SOLID, TRACE and 3DFACE: three or four corners.
        case solid(Solid)
        case text(Text)
        case mtext(MText)
        case attribute(Attribute)
        case attributeDefinition(AttributeDefinition)
        /// INSERT and MINSERT: a block placed, with its attributes.
        case insert(Insert)
        case dimension(Dimension)
        case leader(Leader)
        case hatch(Hatch)
        /// IMAGE and WIPEOUT: a picture, or a mask, placed in a frame.
        case raster(Raster)
        case viewport(Viewport)
        /// A type not read into the model (3D solids, regions, proxies, and any other), its groups kept where the
        /// file gave them (DXF) so nothing is lost.
        case other([DwgGroup])
    }

    public struct Line: Equatable, Sendable {
        public var start: DwgPoint3
        public var end: DwgPoint3
        public var thickness: Double
        public var extrusion: DwgPoint3
    }

    public struct Ray: Equatable, Sendable {
        public var start: DwgPoint3
        public var direction: DwgPoint3
        /// XLINE: infinite both ways.
        public var isInfinite: Bool
    }

    public struct Point: Equatable, Sendable {
        public var location: DwgPoint3
        public var thickness: Double
        public var extrusion: DwgPoint3
    }

    public struct Circle: Equatable, Sendable {
        public var center: DwgPoint3
        public var radius: Double
        public var thickness: Double
        public var extrusion: DwgPoint3
    }

    public struct Arc: Equatable, Sendable {
        public var center: DwgPoint3
        public var radius: Double
        /// Anticlockwise from the start angle to the end, in radians.
        public var startAngle: Double
        public var endAngle: Double
        public var thickness: Double
        public var extrusion: DwgPoint3
    }

    /// An ellipse, or part of one, in the drawing's coordinates.
    public struct Ellipse: Equatable, Sendable {
        public var center: DwgPoint3
        /// The end of the major axis, from the center.
        public var majorAxis: DwgPoint3
        /// The minor axis's length over the major's.
        public var ratio: Double
        /// The parameters it runs between: 0 and 2π for a whole one.
        public var startParameter: Double
        public var endParameter: Double
        public var extrusion: DwgPoint3
    }

    public struct Spline: Equatable, Sendable {
        /// 1 closed, 2 periodic, 4 rational, 8 planar, 16 linear.
        public var flags: Int
        public var degree: Int
        public var knots: [Double]
        public var controlPoints: [DwgPoint3]
        /// One for each control point where the spline is rational, else empty.
        public var weights: [Double]
        public var fitPoints: [DwgPoint3]
        public var startTangent: DwgPoint3?
        public var endTangent: DwgPoint3?
        public var extrusion: DwgPoint3

        public var isClosed: Bool { flags & 1 != 0 }
    }

    public struct Polyline: Equatable, Sendable {
        public struct Vertex: Equatable, Sendable {
            public var point: DwgPoint3
            /// The tangent of a quarter of the arc to the next vertex: 0 for a straight segment.
            public var bulge: Double
            public var startWidth: Double
            public var endWidth: Double

            public init(point: DwgPoint3, bulge: Double = 0, startWidth: Double = 0, endWidth: Double = 0) {
                self.point = point
                self.bulge = bulge
                self.startWidth = startWidth
                self.endWidth = endWidth
            }
        }

        /// As the file gives them: LWPOLYLINE's (1 closed, 128 linetype generated through vertices), or POLYLINE's
        /// (1 closed, 8 3D, 16 polygon mesh, 64 polyface mesh, 128 linetype generated through vertices).
        public var flags: Int
        public var vertices: [Vertex]
        /// The width of every segment, where it's one.
        public var constantWidth: Double
        /// The Z of every vertex of a 2D polyline, in its own coordinates.
        public var elevation: Double
        public var thickness: Double
        public var extrusion: DwgPoint3
        /// POLYLINE, not LWPOLYLINE.
        public var isHeavy: Bool

        public var isClosed: Bool { flags & 1 != 0 }
        /// A polygon or polyface mesh: vertices that aren't a path.
        public var isMesh: Bool { isHeavy && flags & (16 | 64) != 0 }
        public var is3D: Bool { isHeavy && flags & 8 != 0 }
    }

    public struct Solid: Equatable, Sendable {
        /// Three or four: a SOLID's in the order Z (first, second, third, fourth corners as AutoCAD fills them),
        /// a 3DFACE's around it.
        public var corners: [DwgPoint3]
        public var thickness: Double
        public var extrusion: DwgPoint3
        /// 3DFACE's invisible edges, a bit for each.
        public var invisibleEdges: Int
    }

    public struct Text: Equatable, Sendable {
        public var string: String
        /// Where its baseline starts, for left-aligned text; otherwise where AutoCAD last placed it.
        public var insertion: DwgPoint3
        /// Where it's aligned to, for text not aligned left on its baseline.
        public var alignmentPoint: DwgPoint3?
        public var height: Double
        public var rotation: Double
        public var widthFactor: Double
        public var oblique: Double
        public var style: String
        /// 2 backwards, 4 upside down.
        public var generation: Int
        /// 0 left, 1 center, 2 right, 3 aligned, 4 middle, 5 fit.
        public var horizontalAlignment: Int
        /// 0 baseline, 1 bottom, 2 middle, 3 top.
        public var verticalAlignment: Int
        public var thickness: Double
        public var extrusion: DwgPoint3

        public init(string: String = "", insertion: DwgPoint3 = .zero, alignmentPoint: DwgPoint3? = nil,
                    height: Double = 0, rotation: Double = 0, widthFactor: Double = 1, oblique: Double = 0,
                    style: String = "STANDARD", generation: Int = 0, horizontalAlignment: Int = 0,
                    verticalAlignment: Int = 0, thickness: Double = 0, extrusion: DwgPoint3 = .zAxis) {
            self.string = string
            self.insertion = insertion
            self.alignmentPoint = alignmentPoint
            self.height = height
            self.rotation = rotation
            self.widthFactor = widthFactor
            self.oblique = oblique
            self.style = style
            self.generation = generation
            self.horizontalAlignment = horizontalAlignment
            self.verticalAlignment = verticalAlignment
            self.thickness = thickness
            self.extrusion = extrusion
        }
    }

    /// Text over several lines, with its formatting codes (`\P`, `\f`, `{}`) as the file keeps them.
    public struct MText: Equatable, Sendable {
        public var string: String
        public var insertion: DwgPoint3
        /// The height of capitals.
        public var height: Double
        /// The width it wraps at: 0 for no wrapping.
        public var width: Double
        /// 1–9: top, middle, bottom by left, center, right (1 top left).
        public var attachment: Int
        /// 1 left to right, 3 top to bottom, 5 by style.
        public var drawingDirection: Int
        /// Its X axis, in the drawing's coordinates; the rotation comes from it.
        public var direction: DwgPoint3
        public var rotation: Double
        public var style: String
        /// 1 at least, 2 exactly.
        public var lineSpacingStyle: Int
        public var lineSpacingFactor: Double
        /// 1 a colour, 2 the drawing's background, 16 a text frame.
        public var backgroundFlags: Int
        public var backgroundColor: DwgColor?
        public var backgroundScale: Double
        public var extrusion: DwgPoint3
    }

    public struct Attribute: Equatable, Sendable {
        public var tag: String
        public var text: Text
        /// 1 invisible, 2 constant, 4 verify, 8 preset.
        public var flags: Int
        public var isInvisible: Bool { flags & 1 != 0 }
    }

    public struct AttributeDefinition: Equatable, Sendable {
        public var tag: String
        public var prompt: String
        /// The default value.
        public var text: Text
        public var flags: Int
        public var isInvisible: Bool { flags & 1 != 0 }
        public var isConstant: Bool { flags & 2 != 0 }
    }

    public struct Insert: Equatable, Sendable {
        public var blockName: String
        public var insertion: DwgPoint3
        public var scale: DwgPoint3
        public var rotation: Double
        /// MINSERT's array: 1 and 1 for an INSERT.
        public var columns: Int
        public var rows: Int
        public var columnSpacing: Double
        public var rowSpacing: Double
        public var attributes: [DwgEntity]
        public var extrusion: DwgPoint3
    }

    /// A dimension: what it measures. What it shows is in the block AutoCAD keeps for it (`blockName`).
    public struct Dimension: Equatable, Sendable {
        /// 0 rotated or horizontal or vertical, 1 aligned, 2 angular, 3 diameter, 4 radius, 5 three-point angular,
        /// 6 ordinate.
        public var dimensionType: Int
        /// The type and its flags (32 block for this dimension only, 64 ordinate along X, 128 text moved).
        public var flags: Int
        public var blockName: String
        public var style: String
        /// The text as given: empty for the measurement, `<>` where the measurement goes in other text.
        public var text: String
        /// What it measures, where the file says.
        public var measurement: Double?
        public var textPosition: DwgPoint3
        public var textRotation: Double
        /// Its definition points, by their DXF codes: 10, 13, 14, 15, 16.
        public var points: [Int: DwgPoint3]
        /// The angle of a rotated dimension.
        public var rotation: Double
        public var extrusion: DwgPoint3

        public var isUserTextPosition: Bool { flags & 128 != 0 }
    }

    public struct Leader: Equatable, Sendable {
        public var vertices: [DwgPoint3]
        public var style: String
        public var hasArrowhead: Bool
        /// 0 straight lines, 1 a spline.
        public var pathType: Int
        /// The text, tolerance or block it points from, where it's one.
        public var annotation: UInt64?
        public var extrusion: DwgPoint3
    }

    public struct Hatch: Equatable, Sendable {
        public enum Edge: Equatable, Sendable {
            case line(start: DwgPoint2, end: DwgPoint2)
            case arc(center: DwgPoint2, radius: Double, startAngle: Double, endAngle: Double, isCounterclockwise: Bool)
            case ellipse(center: DwgPoint2, majorAxis: DwgPoint2, ratio: Double, startAngle: Double,
                         endAngle: Double, isCounterclockwise: Bool)
            case spline(degree: Int, knots: [Double], controlPoints: [DwgPoint2], weights: [Double],
                        fitPoints: [DwgPoint2])
        }

        public struct Path: Equatable, Sendable {
            /// 1 external, 2 polyline, 4 derived, 8 textbox, 16 outermost.
            public var flags: Int
            /// A polyline path's vertices, as `Polyline`'s.
            public var vertices: [Polyline.Vertex]
            public var isClosed: Bool
            public var edges: [Edge]
            /// The entities it follows, where it's associative.
            public var sources: [UInt64]

            public var isPolyline: Bool { flags & 2 != 0 }
        }

        public struct PatternLine: Equatable, Sendable {
            public var angle: Double
            public var base: DwgPoint2
            public var offset: DwgPoint2
            /// Dashes (positive), gaps (negative) and dots (0).
            public var dashes: [Double]
        }

        public var patternName: String
        public var isSolid: Bool
        public var isAssociative: Bool
        public var elevation: Double
        public var paths: [Path]
        /// 0 normal (alternate islands), 1 outermost, 2 ignore islands.
        public var style: Int
        /// 0 user defined, 1 predefined, 2 custom.
        public var patternType: Int
        public var patternAngle: Double
        public var patternScale: Double
        public var isDouble: Bool
        public var patternLines: [PatternLine]
        public var isGradient: Bool
        public var gradientName: String
        public var gradientColors: [DwgColor]
        public var extrusion: DwgPoint3
    }

    public struct Raster: Equatable, Sendable {
        /// An IMAGE's picture: its IMAGEDEF object. Nil for a WIPEOUT.
        public var definition: UInt64?
        public var insertion: DwgPoint3
        /// A pixel's width and height, as vectors along the picture's bottom and left edges.
        public var u: DwgPoint3
        public var v: DwgPoint3
        /// Its size in pixels.
        public var size: DwgPoint2
        /// 1 shown, 2 shown when not aligned with the screen, 4 clipped, 8 transparent.
        public var displayFlags: Int
        public var isClipped: Bool
        /// The clip boundary, in pixels: two corners of a rectangle, or a polygon's vertices.
        public var clipBoundary: [DwgPoint2]
        public var isClipInverted: Bool
        public var brightness: Int
        public var contrast: Int
        public var fade: Int
    }

    /// A window onto model space in a layout, or the layout's own paper (the first, with `id` 1).
    public struct Viewport: Equatable, Sendable {
        /// Its center and size on the paper.
        public var center: DwgPoint3
        public var width: Double
        public var height: Double
        /// 1 for the layout's paper itself; others are windows, numbered as AutoCAD numbers them.
        public var id: Int
        /// Negative when off, else its place in the stack.
        public var status: Int
        /// What it shows: the point of model space at its center, the height of model space it shows, and how it's
        /// turned, along the view direction to the target.
        public var viewCenter: DwgPoint2
        public var viewHeight: Double
        public var viewTarget: DwgPoint3
        public var viewDirection: DwgPoint3
        public var twist: Double
        /// Bits: 0x4000 locked, 0x10000 clipped to its boundary, 0x20000 off, ...
        public var flags: Int
        /// Layers not shown in it.
        public var frozenLayers: [UInt64]
        /// The entity it's clipped to, where it's not a rectangle.
        public var clipBoundary: UInt64?
        public var styleSheet: String

        /// Model space units per paper unit is `viewHeight / height`; this is the other way: how big model space is
        /// drawn (1:100 is 0.01).
        public var scale: Double { viewHeight > 0 ? height / viewHeight : 0 }
    }
}
