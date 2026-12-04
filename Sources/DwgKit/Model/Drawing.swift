import Foundation

/// A drawing: its header, tables, blocks, layouts and objects, read from a DWG or a DXF.
public struct DwgDrawing: Sendable {
    public var format: DrawingFormat
    /// The version the file says it is ($ACADVER): AC1032 and so on, or AC1009 for an R12 DXF.
    public var versionName: String
    public var header: DwgHeader
    public var classes: [DwgClass]
    public var layers: [DwgLayer]
    public var linetypes: [DwgLinetype]
    public var textStyles: [DwgTextStyle]
    public var dimensionStyles: [DwgDimensionStyle]
    /// Every block: model space, each layout's paper space, and the blocks proper, in the file's order.
    public var blocks: [DwgBlock]
    /// Model, then each paper-space layout in tab order.
    public var layouts: [DwgLayout]
    /// The objects that aren't entities or table records, by handle: dictionaries, image definitions, records, ...
    public var objects: [UInt64: DwgObject]
    /// What couldn't be read as it should be, and was passed over.
    public var warnings: [String]
    /// AutoCAD's thumbnail of the drawing as last saved, where the file has one.
    public var thumbnail: DwgThumbnail?
    /// The drawing's properties (AutoCAD's DWGPROPS): title, author, keywords, its own fields. DWG 2004 and later.
    public var summary: DwgSummary?
    /// What last saved the drawing (DWG 2010 and later): its version, as "23.1.161.0.0", and what it says.
    public var savedBy: DwgApplicationInfo?
    /// The name of the file it was read from, where it was read from one: the title block's last resort.
    public var fileName: String?

    public init(format: DrawingFormat, versionName: String = "", header: DwgHeader = DwgHeader(),
                classes: [DwgClass] = [], layers: [DwgLayer] = [], linetypes: [DwgLinetype] = [],
                textStyles: [DwgTextStyle] = [], dimensionStyles: [DwgDimensionStyle] = [],
                blocks: [DwgBlock] = [], layouts: [DwgLayout] = [], objects: [UInt64: DwgObject] = [:],
                warnings: [String] = [],
                thumbnail: DwgThumbnail? = nil) {
        self.format = format
        self.versionName = versionName
        self.header = header
        self.classes = classes
        self.layers = layers
        self.linetypes = linetypes
        self.textStyles = textStyles
        self.dimensionStyles = dimensionStyles
        self.blocks = blocks
        self.layouts = layouts
        self.objects = objects
        self.warnings = warnings
        self.thumbnail = thumbnail
    }

    /// The DWG version it is or would be, where it's one DwgKit knows (R12 DXF isn't).
    public var version: DwgVersion? { DwgVersion(rawValue: versionName) }

    /// A block by name, as AutoCAD compares them: without regard to case.
    public func block(named name: String) -> DwgBlock? {
        let key = name.uppercased()
        return blocks.first { $0.name.uppercased() == key }
    }

    public func layer(named name: String) -> DwgLayer? {
        let key = name.uppercased()
        return layers.first { $0.name.uppercased() == key }
    }

    public var modelSpace: DwgBlock? { block(named: "*Model_Space") }

    /// A layout's entities: model space's, or its paper space's.
    public func entities(in layout: DwgLayout) -> [DwgEntity] {
        if let record = layout.blockRecord, let block = blocks.first(where: { $0.recordHandle == record }) {
            return block.entities
        }
        return block(named: layout.blockName)?.entities ?? []
    }
}

/// The header's variables, by name ($ACADVER, $INSUNITS, $EXTMIN), each as the groups DXF writes it with.
public struct DwgHeader: Equatable, Sendable {
    public var variables: [String: [DwgGroup]]
    /// Their names in the file's order.
    public var names: [String]

    public init(variables: [String: [DwgGroup]] = [:], names: [String] = []) {
        self.variables = variables
        self.names = names
    }

    public subscript(name: String) -> [DwgGroup]? { variables[name] }

    public func string(_ name: String) -> String? { variables[name]?.first?.value.string }
    public func double(_ name: String) -> Double? { variables[name]?.first?.value.double }
    public func integer(_ name: String) -> Int64? { variables[name]?.first?.value.integer }

    /// A point variable ($EXTMIN): its 10, 20 and 30 groups.
    public func point(_ name: String) -> DwgPoint3? {
        guard let groups = variables[name] else { return nil }
        func value(_ code: Int) -> Double? { groups.first { $0.code == code }?.value.double }
        guard let x = value(10), let y = value(20) else { return nil }
        return DwgPoint3(x: x, y: y, z: value(30) ?? 0)
    }
}

/// A class: what an object type number past the fixed ones stands for.
public struct DwgClass: Equatable, Sendable {
    public var dxfName: String
    public var className: String
    public var application: String
    public var proxyFlags: Int
    public var instanceCount: Int
    public var isEntity: Bool
}

public struct DwgLayer: Equatable, Sendable {
    public var name: String
    public var handle: UInt64
    /// Its colour; a layer that's off keeps its colour as a positive index here, `isOn` false.
    public var color: DwgColor
    public var linetype: String
    public var lineweight: DwgLineweight
    public var isOn: Bool
    /// 1 frozen, 2 frozen in new viewports, 4 locked, 16 from an xref, ...
    public var flags: Int
    public var isPlotted: Bool
    public var transparency: Int32?

    public var isFrozen: Bool { flags & 1 != 0 }
    public var isLocked: Bool { flags & 4 != 0 }
}

public struct DwgLinetype: Equatable, Sendable {
    public struct Element: Equatable, Sendable {
        /// A dash (positive), a gap (negative) or a dot (0).
        public var length: Double
        /// 0 plain; 2 text, 4 a shape, with the rest saying how.
        public var flags: Int
        public var shape: Int
        public var style: UInt64?
        public var text: String?
        public var scale: Double
        public var rotation: Double
        public var offset: DwgPoint2
    }

    public var name: String
    public var handle: UInt64
    public var description: String
    public var patternLength: Double
    public var elements: [Element]
}

public struct DwgTextStyle: Equatable, Sendable {
    public var name: String
    public var handle: UInt64
    /// The font file: txt.shx, arial.ttf.
    public var font: String
    /// The big font, for Asian text, where there's one.
    public var bigFont: String
    /// A TrueType font's family, where the style names one (from its extended data).
    public var fontFamily: String?
    /// 0 for text that sets its own.
    public var height: Double
    public var widthFactor: Double
    public var oblique: Double
    /// 1 a shape file, 4 vertical text, 16 from an xref, ...
    public var flags: Int
    /// 2 backwards, 4 upside down.
    public var generation: Int
    public var lastHeight: Double

    public var isShapeFile: Bool { flags & 1 != 0 }
}

/// A dimension style, its variables as DXF's groups by code (DIMSCALE is 40, DIMTXT 140, ...).
public struct DwgDimensionStyle: Equatable, Sendable {
    public var name: String
    public var handle: UInt64
    public var groups: [Int: DwgValue]
}

public struct DwgBlock: Equatable, Sendable {
    public var name: String
    /// The block record's handle: what entities' owners and layouts refer to.
    public var recordHandle: UInt64
    /// The BLOCK entity's handle.
    public var handle: UInt64
    public var basePoint: DwgPoint3
    /// 1 anonymous, 2 has attribute definitions, 4 an xref, 8 an xref overlay, 16 from an xref, 32 a resolved xref.
    public var flags: Int
    /// An xref's path, as saved.
    public var xrefPath: String
    public var description: String
    /// The layout it's paper space for, where it's one.
    public var layout: UInt64?
    public var entities: [DwgEntity]

    public var isAnonymous: Bool { flags & 1 != 0 }
    public var isXref: Bool { flags & 4 != 0 }
    public var isModelSpace: Bool { name.uppercased() == "*MODEL_SPACE" }
    public var isPaperSpace: Bool { name.uppercased().hasPrefix("*PAPER_SPACE") }
}

/// A layout: Model, or a paper-space sheet, with how it's plotted.
public struct DwgLayout: Equatable, Sendable {
    public var name: String
    public var handle: UInt64
    public var tabOrder: Int
    /// The block record whose entities it shows.
    public var blockRecord: UInt64?
    /// The block whose entities it shows, by name, where there's no record to go by (R12).
    public var blockName: String
    public var plot: DwgPlotSettings
    public var limits: (min: DwgPoint2, max: DwgPoint2)
    public var extents: (min: DwgPoint3, max: DwgPoint3)
    public var insertionBase: DwgPoint3

    public var isModel: Bool { name.caseInsensitiveCompare("Model") == .orderedSame }

    public static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.handle == b.handle && a.tabOrder == b.tabOrder && a.blockRecord == b.blockRecord
            && a.blockName == b.blockName && a.plot == b.plot && a.limits.min == b.limits.min
            && a.limits.max == b.limits.max && a.extents.min == b.extents.min && a.extents.max == b.extents.max
            && a.insertionBase == b.insertionBase
    }
}

/// How a layout is plotted: its paper, margins, area and scale.
public struct DwgPlotSettings: Equatable, Sendable {
    public var pageSetupName: String = ""
    public var printer: String = ""
    /// The paper's name as the printer gives it: "ISO_full_bleed_A1_(841.00_x_594.00_MM)".
    public var paperName: String = ""
    /// The paper's size in millimetres, as it lies before it's turned.
    public var paperWidth: Double = 0
    public var paperHeight: Double = 0
    /// Margins in millimetres: left, bottom, right, top.
    public var margins: (left: Double, bottom: Double, right: Double, top: Double) = (0, 0, 0, 0)
    public var plotOrigin: DwgPoint2 = .zero
    public var windowMin: DwgPoint2 = .zero
    public var windowMax: DwgPoint2 = .zero
    /// Paper units to drawing units, where a custom scale is given: numerator over denominator.
    public var scaleNumerator: Double = 1
    public var scaleDenominator: Double = 1
    public var flags: Int = 0
    /// 0 inches, 1 millimetres, 2 pixels.
    public var paperUnits: Int = 1
    /// 0, 1, 2 or 3 quarter turns anticlockwise.
    public var rotation: Int = 0
    /// 0 display, 1 extents, 2 limits, 3 a view, 4 a window, 5 the layout.
    public var plotType: Int = 5
    public var styleSheet: String = ""

    public init() {}

    public static func == (a: Self, b: Self) -> Bool {
        a.pageSetupName == b.pageSetupName && a.printer == b.printer && a.paperName == b.paperName
            && a.paperWidth == b.paperWidth && a.paperHeight == b.paperHeight && a.margins == b.margins
            && a.plotOrigin == b.plotOrigin && a.windowMin == b.windowMin && a.windowMax == b.windowMax
            && a.scaleNumerator == b.scaleNumerator && a.scaleDenominator == b.scaleDenominator
            && a.flags == b.flags && a.paperUnits == b.paperUnits && a.rotation == b.rotation
            && a.plotType == b.plotType && a.styleSheet == b.styleSheet
    }
}

/// An object that isn't an entity or a table record.
public struct DwgObject: Equatable, Sendable {
    public var type: String
    public var handle: UInt64
    public var owner: UInt64
    public var kind: Kind

    public enum Kind: Equatable, Sendable {
        /// Names to the handles of what they name.
        case dictionary([String: UInt64])
        /// A raster image's file, and its size in pixels.
        case imageDefinition(path: String, size: DwgPoint2)
        /// An application's data, as groups.
        case xrecord([DwgGroup])
        /// Any other: only its type is kept.
        case other
    }
}

/// A drawing's thumbnail, as the file keeps it: a bitmap (made a whole .bmp file), a Windows metafile, or a PNG.
public enum DwgThumbnail: Equatable, Sendable {
    case bmp(Data)
    case wmf(Data)
    case png(Data)

    public var data: Data {
        switch self {
        case .bmp(let data), .wmf(let data), .png(let data): data
        }
    }

    /// A bitmap as DWG and DXF keep it (a DIB: its header, colours and pixels), made a .bmp file by putting the file
    /// header before it.
    static func bitmap(dib: [UInt8]) -> DwgThumbnail? {
        guard dib.count >= 40 else { return nil }
        func little(_ offset: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | Int(dib[offset + $1]) << (8 * $1) }
        }
        let headerSize = little(0, 4)
        let bits = little(14, 2)
        var colors = headerSize >= 36 ? little(32, 4) : 0
        if colors == 0 && bits <= 8 { colors = 1 << bits }
        let offset = 14 + headerSize + 4 * colors
        let size = 14 + dib.count
        let file: [UInt8] = [0x42, 0x4D] + le(size, 4) + [0, 0, 0, 0] + le(offset, 4)
        return .bmp(Data(file + dib))
    }

    private static func le(_ value: Int, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }
}

/// A drawing's properties, as AutoCAD's DWGPROPS command sets them, and when it was made and last changed.
public struct DwgSummary: Equatable, Sendable {
    public var title = ""
    public var subject = ""
    public var author = ""
    public var keywords = ""
    public var comments = ""
    public var lastSavedBy = ""
    public var revisionNumber = ""
    public var hyperlinkBase = ""
    public var created: Date?
    public var modified: Date?
    /// The drawing's own fields, by name, in order.
    public var properties: [(name: String, value: String)] = []

    public init() {}

    public static func == (a: DwgSummary, b: DwgSummary) -> Bool {
        a.title == b.title && a.subject == b.subject && a.author == b.author && a.keywords == b.keywords
            && a.comments == b.comments && a.lastSavedBy == b.lastSavedBy && a.revisionNumber == b.revisionNumber
            && a.hyperlinkBase == b.hyperlinkBase && a.created == b.created && a.modified == b.modified
            && a.properties.elementsEqual(b.properties) { $0.name == $1.name && $0.value == $1.value }
    }

    /// A Julian day and milliseconds into it, as a date; nil where it's none (0).
    static func date(julianDay day: Int, milliseconds: Int) -> Date? {
        guard day > 0 else { return nil }
        // Day 2440588 is 1970-01-01; AutoCAD counts the time from midnight. It's the local time of the computer that
        // saved the drawing, with no zone: read as UTC.
        let seconds = (Double(day) - 2_440_588) * 86_400 + Double(milliseconds) / 1000
        return Date(timeIntervalSince1970: seconds)
    }
}

/// What last saved a drawing, from its AppInfo section.
public struct DwgApplicationInfo: Equatable, Sendable {
    /// The program's version: AutoCAD's own numbering, "23.1" for AutoCAD 2020.
    public var version = ""
    /// What it says of the file: Autodesk's programs say it's a "Trusted DWG".
    public var comment = ""
    /// The program, as XML (`<ProductInformation name="…" build_version="…" …/>`), where it's given.
    public var product = ""

    public init(version: String = "", comment: String = "", product: String = "") {
        self.version = version
        self.comment = comment
        self.product = product
    }

    /// The product's name, from `product`.
    public var productName: String? {
        // Some write its quotes escaped (\").
        let product = product.replacingOccurrences(of: "\\\"", with: "\"")
        guard let range = product.range(of: #"name\s*=\s*"([^"]*)""#, options: .regularExpression) else { return nil }
        let match = product[range]
        guard let open = match.firstIndex(of: "\"") else { return nil }
        return String(match[match.index(after: open)...].dropLast())
    }
}
