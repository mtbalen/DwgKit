import Foundation

/// What a search index keeps of a drawing: its sheets and their title blocks, its text by layout, what it refers to
/// (xrefs, images, fonts), and its properties. Codable, as JSON for an index.
public struct DwgIndexRecord: Equatable, Sendable, Codable {
    /// A layout's text, in reading order, a line each.
    public struct LayoutText: Equatable, Sendable, Codable {
        public var layout: String
        public var text: [String]
    }

    /// An external reference: its block's name and its path, as saved.
    public struct Xref: Equatable, Sendable, Codable {
        public var name: String
        public var path: String
    }

    public var fileName: String?
    /// "DWG" or "DXF".
    public var format: String
    /// The version as the file names it: AC1032.
    public var version: String
    /// The application that last saved it, where the file says.
    public var savedBy: String?
    public var created: Date?
    public var modified: Date?

    public var sheets: [DwgSheet]
    /// The first sheet's drawing number, title and revision: the drawing's, for most.
    public var number: String?
    public var title: String?
    public var revision: String?

    public var text: [LayoutText]
    public var layers: [String]
    /// Named blocks: not anonymous, not a layout's, not an xref.
    public var blocks: [String]
    public var xrefs: [Xref]
    /// Raster images' paths, as saved.
    public var images: [String]
    /// Text styles' fonts: font files and font families.
    public var fonts: [String]
    /// The drawing's properties: title, author and the rest, then custom ones; by name.
    public var properties: [String: String]
    public var warnings: [String]
}

extension DwgDrawing {
    /// The drawing as a search index keeps it.
    public func indexRecord() -> DwgIndexRecord {
        let sheets = self.sheets
        let first = sheets.first { $0.titleBlock?.isFound == true }?.titleBlock ?? sheets.first?.titleBlock
        let text = layouts.map { layout in
            DwgIndexRecord.LayoutText(layout: layout.name, text: self.text(in: layout).map(\.string))
        }.filter { !$0.text.isEmpty }
        let xrefs = blocks.filter(\.isXref).map { DwgIndexRecord.Xref(name: $0.name, path: $0.xrefPath) }
        let named = blocks.filter { !$0.isAnonymous && !$0.isXref && !$0.isModelSpace && !$0.isPaperSpace
            && $0.flags & 16 == 0 }.map(\.name)
        var images: [String] = []
        for object in objects.values.sorted(by: { $0.handle < $1.handle }) {
            if case .imageDefinition(let path, _) = object.kind, !path.isEmpty, !images.contains(path) {
                images.append(path)
            }
        }
        var fonts: [String] = []
        for style in textStyles {
            for font in [style.fontFamily ?? "", style.font, style.bigFont] where !font.isEmpty && !fonts.contains(font) {
                fonts.append(font)
            }
        }
        var properties: [String: String] = [:]
        if let summary {
            let named: [(String, String)] = [("Title", summary.title), ("Subject", summary.subject),
                                             ("Author", summary.author), ("Keywords", summary.keywords),
                                             ("Comments", summary.comments), ("Last saved by", summary.lastSavedBy),
                                             ("Revision number", summary.revisionNumber),
                                             ("Hyperlink base", summary.hyperlinkBase)]
            for (name, value) in named + summary.properties.map({ ($0.name, $0.value) }) where !value.isEmpty {
                properties[name] = value
            }
        }
        return DwgIndexRecord(
            fileName: fileName, format: { if case .dwg = format { return "DWG" } else { return "DXF" } }(), version: versionName,
            savedBy: savedBy.map { [$0.productName ?? $0.comment, $0.version].filter { !$0.isEmpty }.joined(separator: " ") },
            created: summary?.created ?? julianDate("$TDCREATE"), modified: summary?.modified ?? julianDate("$TDUPDATE"),
            sheets: sheets, number: first?.number, title: first?.title, revision: first?.revision,
            text: text, layers: layers.map(\.name), blocks: named, xrefs: xrefs, images: images, fonts: fonts,
            properties: properties, warnings: warnings)
    }

    /// A header date ($TDCREATE): a Julian day, its fraction the time since midnight, local time as saved.
    func julianDate(_ name: String) -> Date? {
        guard let day = header.double(name), day > 2_000_000 else { return nil }
        return Date(timeIntervalSince1970: (day - 2_440_588) * 86_400)
    }
}
