import Foundation

/// A sheet's title block: its drawing number, title, revision and the rest, each with where it was found, and its
/// revision table.
public struct DwgTitleBlock: Equatable, Sendable, Codable {
    public enum Field: String, CaseIterable, Sendable, Codable, CodingKeyRepresentable {
        case number, title, revision, status, date, scale, paperSize, project, projectNumber, client
        case drawnBy, checkedBy, approvedBy, designedBy
    }

    /// Where a value was found, most sure first: a block attribute whose tag names it, text beside a label that
    /// names it, the revision table's last row, the drawing's properties, the file's name.
    public enum Source: String, Sendable, Codable {
        case attribute, label, revisionTable, properties, fileName
    }

    public struct Value: Equatable, Sendable, Codable {
        public var value: String
        public var source: Source
        /// The attribute's tag, or the label's text, it was found by.
        public var foundBy: String?
        /// Where it is on the layout, where it's on it.
        public var bounds: DwgRect?
    }

    public var fields: [Field: Value] = [:]
    /// The revision table, oldest first.
    public var revisions: [DwgRevision] = []

    public init() {}

    public subscript(_ field: Field) -> String? { fields[field]?.value }
    public var number: String? { self[.number] }
    public var title: String? { self[.title] }
    public var revision: String? { self[.revision] }

    /// Whether it says anything of its own (not only what the properties and file name say).
    public var isFound: Bool {
        fields.values.contains { $0.source == .attribute || $0.source == .label } || !revisions.isEmpty
    }
}

/// A row of a revision table.
public struct DwgRevision: Equatable, Sendable, Codable {
    public var revision: String
    public var date: String?
    public var description: String?
    public var status: String?
    public var drawnBy: String?
    public var checkedBy: String?
    public var approvedBy: String?
    /// Every cell, by its column's heading.
    public var cells: [String: String] = [:]

    public init(revision: String) { self.revision = revision }
}

/// What labels, attribute tags and revision table headings name, and what a value of each field looks like.
enum DwgTitleWords {
    /// Labels and tags, as `normalized` makes them, for each field: the first ones surest.
    static let labels: [DwgTitleBlock.Field: [String]] = [
        .number: ["DRAWING NUMBER", "DRAWING NO", "DWG NO", "DRG NO", "DWG NUMBER", "DRG NUMBER", "DRAWING REF",
                  "DRAWING REFERENCE", "DOCUMENT NUMBER", "DOCUMENT NO", "DOC NO", "DOC NUMBER", "SHEET NUMBER",
                  "SHEET NO", "DRAWING", "DWG", "DRG", "NUMBER", "DRAWING ID", "DOCUMENT REFERENCE", "FILE NUMBER"],
        .title: ["TITLE", "DRAWING TITLE", "DWG TITLE", "DRG TITLE", "SHEET TITLE", "DOCUMENT TITLE", "SHEET NAME",
                 "DRAWING NAME", "DESCRIPTION"],
        .revision: ["REV", "REVISION", "REV NO", "REVISION NO", "CURRENT REVISION", "REVISION NUMBER", "REV NUMBER",
                    "ISSUE", "ISSUE NO", "VERSION", "CURRENT REV", "REV LETTER", "REVISION LETTER"],
        .status: ["STATUS", "SUITABILITY", "DRAWING STATUS", "ISSUE STATUS", "PURPOSE OF ISSUE", "STATUS CODE",
                  "SUITABILITY CODE", "SUITABILITY STATUS", "STAGE", "STATUS DESCRIPTION", "SUITABILITY DESCRIPTION"],
        .date: ["DATE", "FIRST ISSUED", "ISSUE DATE", "DATE OF ISSUE", "DRAWN DATE", "DATE DRAWN", "REVISION DATE",
                "DATE CREATED", "DATECREATED", "ORIGINAL DATE", "DATE OF FIRST ISSUE"],
        .scale: ["SCALE", "SCALES", "DRAWING SCALE", "ORIGINAL SCALE", "PLOT SCALE"],
        .paperSize: ["SIZE", "SHEET SIZE", "PAPER SIZE", "DRAWING SIZE", "ORIGINAL SIZE", "SHEET"],
        .project: ["PROJECT", "PROJECT TITLE", "PROJECT NAME", "JOB", "JOB TITLE", "JOB NAME", "CONTRACT", "SCHEME",
                   "SITE"],
        .projectNumber: ["PROJECT NUMBER", "PROJECT NO", "JOB NO", "JOB NUMBER", "CONTRACT NO", "CONTRACT NUMBER",
                         "PROJECT REF", "JOB REF", "PROJECT CODE"],
        .client: ["CLIENT", "EMPLOYER", "CUSTOMER", "CLIENT NAME"],
        .drawnBy: ["DRAWN", "DRAWN BY", "DRN", "DRN BY", "DRAWN BY NAME", "AUTHOR", "CAD"],
        .checkedBy: ["CHECKED", "CHECKED BY", "CHKD", "CHK", "CHK BY", "CHECKED BY NAME"],
        .approvedBy: ["APPROVED", "APPROVED BY", "APPD", "APP", "APPR", "AUTHORISED", "AUTHORIZED", "AUTHORISED BY",
                      "AUTHORIZED BY", "APPROVED BY NAME"],
        .designedBy: ["DESIGNED", "DESIGNED BY", "DES", "DSN", "DESIGNER"],
    ]

    /// Labels of a title block's other boxes: not fields, but where a field's box ends.
    static let otherLabels: Set<String> = Set([
        "CONSULTANT", "CONSULTANTS", "ARCHITECT", "ARCHITECTS", "ENGINEER", "ENGINEERS", "STRUCTURAL ENGINEER",
        "CONTRACTOR", "MAIN CONTRACTOR", "SUBCONTRACTOR", "ORIGINATOR", "NOTES", "NOTE", "GENERAL NOTES", "KEY",
        "LEGEND", "COPYRIGHT", "ADDRESS", "TEL", "FAX", "EMAIL", "WEB", "OFFICE", "ZONE", "LEVEL",
        "VOLUME", "ROLE", "TYPE", "FLOOR", "LOCATION", "PAGE", "SHEET OF", "CAD REF", "CAD FILE", "FILE NAME",
        "FILENAME", "PLOT DATE", "PLOTTED", "PRINTED", "SAVED", "PURPOSE", "CODE", "COMMENTS", "REMARKS",
    ].map { $0.replacingOccurrences(of: " ", with: "") })

    /// Each label's compact form (no spaces) to its field and rank (0 the surest).
    static let byLabel: [String: (field: DwgTitleBlock.Field, rank: Int)] = {
        var map: [String: (DwgTitleBlock.Field, Int)] = [:]
        for (field, words) in labels {
            for (rank, word) in words.enumerated() {
                let key = word.replacingOccurrences(of: " ", with: "")
                if map[key] == nil || map[key]!.1 > rank { map[key] = (field, rank) }
            }
        }
        return map
    }()

    /// A revision table's column headings, by what they hold.
    enum Column: String { case revision, date, description, status, drawnBy, checkedBy, approvedBy }
    static let headings: [String: Column] = {
        var map: [String: Column] = [:]
        let words: [Column: [String]] = [
            .revision: ["REV", "REVISION", "REV NO", "REVISION NO", "ISSUE", "MARK", "AMENDMENT NO", "REV LETTER",
                        "VERSION", "NO"],
            .date: ["DATE", "REV DATE", "REVISION DATE", "ISSUE DATE"],
            .description: ["DESCRIPTION", "REASON FOR ISSUE", "AMENDMENT", "AMENDMENTS", "DETAILS", "REVISION DETAILS",
                           "REVISION DESCRIPTION", "COMMENTS", "REMARKS", "PURPOSE OF ISSUE", "NOTES", "REVISIONS",
                           "REV DESCRIPTION", "DESCRIPTION OF CHANGE", "CHANGE", "NATURE OF REVISION"],
            .status: ["STATUS", "SUITABILITY", "STAGE"],
            .drawnBy: ["BY", "DRN", "DRAWN", "INIT", "INITIALS", "DRAWN BY", "AUTHOR"],
            .checkedBy: ["CHK", "CHKD", "CHECKED", "CHECKED BY", "CKD"],
            .approvedBy: ["APP", "APPD", "APPROVED", "APPROVED BY", "AUTH", "APPR"],
        ]
        for (column, list) in words { for word in list { map[word.replacingOccurrences(of: " ", with: "")] = column } }
        return map
    }()

    /// Uppercase, N° and Nº as NO, everything but letters and digits as one space, trimmed.
    static func normalized(_ text: String) -> String {
        var s = text.uppercased()
        for mark in ["N°", "Nº", "N.º", "N˚"] { s = s.replacingOccurrences(of: mark, with: "NO") }
        let scalars = s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(scalars).split(separator: " ").joined(separator: " ")
    }

    static func compact(_ text: String) -> String { normalized(text).replacingOccurrences(of: " ", with: "") }

    /// The field a label names, and how sure: its rank among the field's labels. A label may have a word before it
    /// ("XYZ PROJECT NUMBER") where what's left is two words or more, and "SCALE" a paper size after it.
    static func field(ofLabel text: String) -> (field: DwgTitleBlock.Field, rank: Int)? {
        let normal = normalized(text)
        guard !normal.isEmpty, normal.count <= 40 else { return nil }
        let words = normal.split(separator: " ")
        guard words.count <= 5 else { return nil }
        if let found = byLabel[normal.replacingOccurrences(of: " ", with: "")] { return found }
        if words.first == "SCALE", words.count <= 3, words.dropFirst().allSatisfy({ $0 == "AT" || $0.range(of: #"^[AB][0-4]$"#, options: .regularExpression) != nil }) {
            return (.scale, 1)
        }
        for drop in 1..<max(words.count - 1, 1) {
            let rest = words.dropFirst(drop)
            guard rest.count >= 2, let found = byLabel[rest.joined()] else { continue }
            return (found.field, found.rank + 3)
        }
        return nil
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static let datePattern = #"(\b\d{1,2}[./\-]\d{1,2}[./\-]\d{2,4}\b)|(\b\d{4}[./\-]\d{1,2}[./\-]\d{1,2}\b)|(\b\d{1,2}(st|nd|rd|th)?[ .\-]*(JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*[ .\-,]*\d{2,4}\b)|(\b(JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*[ .\-,]*(\d{1,2}[ ,]+)?\d{2,4}\b)"#
    static let revisionPattern = #"^(REV(ISION)?[ .:]*)?([A-Z]{1,2}[0-9]{1,3}|[0-9]{1,3}[A-Z]?|[A-Z]|[A-Z][0-9]{1,2}\.[0-9]{1,2}|-)$"#

    static func isDate(_ text: String) -> Bool { matches(text, datePattern) }
    static func isRevision(_ text: String) -> Bool { text.count <= 9 && matches(text, revisionPattern) }

    /// Whether `value` could be the field's: a drawing number has a digit and isn't a date; a revision is short;
    /// a scale has a ratio; a date is a date.
    static func plausible(_ value: String, for field: DwgTitleBlock.Field) -> Bool {
        let v = value.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, v.count <= 200 else { return false }
        let letters = v.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let digits = v.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
        switch field {
        case .number:
            return digits > 0 && v.count >= 2 && v.count <= 60 && !isDate(v) && !matches(v, #"^\d+\s*:\s*\d+"#)
                && v.split(separator: " ").count <= 5 && Self.field(ofLabel: v) == nil
        case .revision: return isRevision(v)
        case .date: return isDate(v)
        case .scale:
            return matches(v, #"\d\s*:\s*\d|^N\.?T\.?S\b|NOT TO SCALE|AS SHOWN|AS INDICATED|^\d+\s*/\s*\d+"#)
        case .paperSize: return matches(v, #"^(ISO\s*)?[AB][0-4]\b|^\d+\s*[xX]\s*\d+"#)
        case .status: return v.count <= 80 && letters + digits >= 1
        case .title, .project, .client: return letters >= 2 && Self.field(ofLabel: v) == nil
        case .projectNumber: return digits > 0 && v.count <= 40
        case .drawnBy, .checkedBy, .approvedBy, .designedBy:
            return letters >= 1 && v.count <= 30 && !isDate(v) && !matches(v, #"^\d+\s*(OF|/)\s*\d+$"#)
        }
    }

    /// How many lines of text a field's value may run to.
    static func maxLines(_ field: DwgTitleBlock.Field) -> Int {
        switch field {
        case .title: return 6
        case .project, .client: return 4
        case .status: return 2
        default: return 1
        }
    }
}

extension DwgDrawing {
    /// A layout's title block: from block attributes, labelled text, its revision table, the drawing's properties
    /// and the file's name, in that order. Nil where none of them says anything.
    public func titleBlock(in layout: DwgLayout) -> DwgTitleBlock? {
        var finder = DwgTitleBlockFinder(texts: text(in: layout))
        finder.findAttributes(entities(in: layout), drawing: self)
        finder.findLabels()
        finder.findRevisionTable()
        finder.fillFromRevisions()
        finder.fillFromProperties(summary)
        finder.fillFromFileName(fileName)
        return finder.block.fields.isEmpty && finder.block.revisions.isEmpty ? nil : finder.block
    }

    /// Each sheet: each paper-space layout with something on it, with its title block; or Model, where no paper
    /// space has a title block of its own.
    public var sheets: [DwgSheet] {
        let paper = layouts.filter { !$0.isModel }.filter { layout in
            entities(in: layout).contains { entity in
                if case .viewport(let viewport) = entity.kind { return viewport.id != 1 }
                return true
            }
        }
        let found = paper.map { DwgSheet(layout: $0.name, titleBlock: titleBlock(in: $0)) }
        if found.contains(where: { $0.titleBlock?.isFound == true }) { return found }
        if let model = layouts.first(where: \.isModel) {
            let block = titleBlock(in: model)
            if block?.isFound == true || found.isEmpty { return [DwgSheet(layout: model.name, titleBlock: block)] }
        }
        return found
    }
}

/// A sheet: a layout, and its title block.
public struct DwgSheet: Equatable, Sendable, Codable {
    public var layout: String
    public var titleBlock: DwgTitleBlock?
}

struct DwgTitleBlockFinder {
    var texts: [DwgText]
    var block = DwgTitleBlock()
    /// Each text's label field, where it's a label.
    var labels: [Int: (field: DwgTitleBlock.Field, rank: Int)] = [:]
    var headings: [Int: DwgTitleWords.Column] = [:]
    /// Texts that are labels of other boxes.
    var boundaries: Set<Int> = []

    init(texts: [DwgText]) {
        self.texts = texts
        for (index, text) in texts.enumerated() {
            if let label = DwgTitleWords.field(ofLabel: text.string) { labels[index] = label }
            let compact = DwgTitleWords.compact(text.string)
            if let column = DwgTitleWords.headings[compact] { headings[index] = column }
            if DwgTitleWords.otherLabels.contains(compact), labels[index] == nil, text.string.count <= 24 {
                boundaries.insert(index)
            }
        }
    }

    mutating func set(_ field: DwgTitleBlock.Field, _ value: String, _ source: DwgTitleBlock.Source,
                      foundBy: String?, bounds: DwgRect?) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty, block.fields[field] == nil else { return }
        block.fields[field] = .init(value: v, source: source, foundBy: foundBy, bounds: bounds)
    }

    // MARK: Attributes

    /// A tag as a label (DRAWING_NO as "DRAWING NO"), and the number with it (TITLE_2, 3_REV_DATE), if any.
    static func splitTag(_ tag: String) -> (base: String, index: Int?) {
        var words = DwgTitleWords.normalized(tag.replacingOccurrences(of: "_", with: " ")).split(separator: " ")
            .map(String.init)
        var index: Int?
        if let first = words.first, let n = Int(first), words.count > 1 { index = n; words.removeFirst() }
        if let last = words.last, let n = Int(last), words.count > 1, index == nil { index = n; words.removeLast() }
        // TITLE1, DRAWINGTITLE2: a number on the end of the last word.
        if index == nil, var last = words.last, let match = last.range(of: #"[0-9]+$"#, options: .regularExpression),
           match.lowerBound != last.startIndex {
            index = Int(last[match])
            last.removeSubrange(match)
            words[words.count - 1] = last
        }
        return (words.joined(separator: " "), index)
    }

    mutating func findAttributes(_ entities: [DwgEntity], drawing: DwgDrawing) {
        var best: (score: Int, fields: [DwgTitleBlock.Field: [(Int, String, String)]], rows: [Int: DwgRevision])?
        for entity in entities {
            guard case .insert(let insert) = entity.kind, !insert.attributes.isEmpty else { continue }
            var fields: [DwgTitleBlock.Field: [(Int, String, String)]] = [:]
            var rows: [Int: DwgRevision] = [:]
            for attribute in insert.attributes {
                guard case .attribute(let value) = attribute.kind else { continue }
                let text = DwgTextFormat.plainText(value.text.string).trimmingCharacters(in: .whitespaces)
                let (base, index) = Self.splitTag(value.tag)
                let compact = base.replacingOccurrences(of: " ", with: "")
                // A numbered revision column: 3_REV_DATE, REV_DESC_2.
                if let index, let column = Self.revisionColumn(base) {
                    guard !text.isEmpty else { continue }
                    var row = rows[index] ?? DwgRevision(revision: "")
                    Self.put(column, text, heading: value.tag, in: &row)
                    rows[index] = row
                    continue
                }
                guard let found = DwgTitleWords.byLabel[compact] ?? DwgTitleWords.field(ofLabel: base) else { continue }
                fields[found.field, default: []].append((index ?? 0, text, value.tag))
            }
            let filled = fields.filter { $0.value.contains { !$0.1.isEmpty } }
            let score = filled.count + (filled[.number] != nil ? 3 : 0) + (filled[.title] != nil ? 1 : 0)
            if score >= 3, score > (best?.score ?? 0) { best = (score, fields, rows) }
        }
        guard let best else { return }
        for (field, parts) in best.fields {
            let ordered = parts.sorted { $0.0 < $1.0 }.map(\.1).filter { !$0.isEmpty }
            let value = DwgTitleWords.maxLines(field) > 1 ? ordered.joined(separator: " ") : (ordered.first ?? "")
            if DwgTitleWords.plausible(value, for: field) || field == .number && !value.isEmpty {
                set(field, value, .attribute, foundBy: parts.first?.2, bounds: nil)
            }
        }
        let rows = best.rows.sorted { $0.key < $1.key }.map(\.value).filter { !$0.revision.isEmpty }
        if !rows.isEmpty { block.revisions = Self.chronological(rows) }
    }

    static func revisionColumn(_ base: String) -> DwgTitleWords.Column? {
        let words = Set(base.split(separator: " ").map(String.init))
        let isRevision = words.contains("REV") || words.contains("REVISION") || words.contains("REVISIONS")
        if !isRevision { return nil }
        if words.contains("DATE") { return .date }
        if words.contains(where: { $0.hasPrefix("DESC") || $0.hasPrefix("AMEND") || $0 == "REASON" || $0 == "DETAILS" }) {
            return .description
        }
        if words.contains("STATUS") || words.contains("SUITABILITY") { return .status }
        if words.contains(where: { $0.hasPrefix("APP") || $0 == "AUTH" }) { return .approvedBy }
        if words.contains(where: { $0.hasPrefix("CH") || $0 == "CKD" }) { return .checkedBy }
        if words.contains("BY") || words.contains("DRN") || words.contains("DRAWN") || words.contains("INIT") {
            return .drawnBy
        }
        return .revision
    }

    static func put(_ column: DwgTitleWords.Column, _ text: String, heading: String, in row: inout DwgRevision) {
        row.cells[heading] = text
        switch column {
        case .revision: if row.revision.isEmpty { row.revision = text }
        case .date: row.date = row.date ?? text
        case .description: row.description = row.description.map { $0 + " " + text } ?? text
        case .status: row.status = row.status ?? text
        case .drawnBy: row.drawnBy = row.drawnBy ?? text
        case .checkedBy: row.checkedBy = row.checkedBy ?? text
        case .approvedBy: row.approvedBy = row.approvedBy ?? text
        }
    }

    /// Rows oldest first: by date where every row has one that reads, else as given.
    static func chronological(_ rows: [DwgRevision]) -> [DwgRevision] {
        let dates = rows.map { $0.date.flatMap(parseDate) }
        guard dates.allSatisfy({ $0 != nil }), Set(dates.compactMap { $0 }).count > 1 else { return rows }
        return zip(rows, dates).sorted { $0.1! < $1.1! }.map(\.0)
    }

    static func parseDate(_ text: String) -> Date? {
        let formats = ["dd/MM/yy", "dd/MM/yyyy", "dd.MM.yy", "dd.MM.yyyy", "dd-MM-yy", "dd-MM-yyyy", "yyyy-MM-dd",
                       "dd MMM yy", "dd MMM yyyy", "dd.MMM.yy", "dd-MMM-yy", "dd-MMM-yyyy", "MMM yy", "MMM yyyy",
                       "dd MMMM yyyy", "MMMM yyyy", "d/M/yy", "d/M/yyyy", "d.M.yy", "d.M.yyyy"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = TimeZone(identifier: "UTC")
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    // MARK: Labels

    /// For each label, the text in its box: below it, or on its right. Each field takes the surest label's value
    /// that looks like one of its own.
    mutating func findLabels() {
        var candidates: [(field: DwgTitleBlock.Field, score: Double, value: String, label: String, bounds: DwgRect)] = []
        for (index, label) in labels {
            let l = texts[index]
            // A label and its value in one: "SCALE: 1:100", "DWG No. A-100".
            if let colon = l.string.firstIndex(of: ":"), colon != l.string.startIndex {
                let head = String(l.string[..<colon]), tail = String(l.string[l.string.index(after: colon)...])
                if let found = DwgTitleWords.field(ofLabel: head), DwgTitleWords.plausible(tail, for: found.field) {
                    candidates.append((found.field, 10 - Double(found.rank), tail.trimmingCharacters(in: .whitespaces),
                                       head, l.bounds))
                }
            }
            for (value, bounds, distance) in [below(index), right(index)].compactMap({ $0 }) {
                guard DwgTitleWords.plausible(value, for: label.field) else { continue }
                // Surer: a better label; a value close by; a label smaller than its value, as title blocks have them.
                var score = 10 - Double(label.rank) - min(distance, 10) * 0.3
                if let h = texts.first(where: { $0.bounds == bounds })?.height, l.height < h { score += 1 }
                candidates.append((label.field, score, value, l.string, bounds))
            }
        }
        for candidate in candidates.sorted(by: { $0.score > $1.score }) {
            set(candidate.field, candidate.value, .label, foundBy: candidate.label, bounds: candidate.bounds)
        }
    }

    func isLabel(_ index: Int) -> Bool { labels[index] != nil || headings[index] != nil || boundaries.contains(index) }

    /// The text below a label, to the next label below it and before the next on its right; lines joined. Its
    /// distance in the label's heights.
    func below(_ index: Int) -> (String, DwgRect, Double)? {
        let l = texts[index].bounds, h = max(texts[index].height, 1e-6)
        let field = labels[index]!.field
        // The next label to the right on its line bounds it there; the next below it bounds it there.
        var right = Double.infinity, bottom = l.minY - 8 * h
        for (i, other) in texts.enumerated() where i != index && isLabel(i) {
            let o = other.bounds
            if o.minX > l.minX + h, abs(o.center.y - l.center.y) < 1.5 * h { right = min(right, o.minX) }
            if o.maxY < l.minY - 0.1 * h, o.maxY > bottom, o.minX < l.maxX + 2 * h, o.maxX > l.minX - h {
                bottom = o.maxY
            }
        }
        var inside = texts.indices.filter { i in
            guard i != index, !isLabel(i) else { return false }
            let t = texts[i].bounds
            return t.maxY <= l.minY + 0.3 * h && t.maxY > bottom && t.minX >= l.minX - 2 * h && t.maxX <= right + h
                && t.minX < l.maxX + 80 * h
        }
        guard !inside.isEmpty else { return nil }
        // Text starting near the label's left is surer than text far across (another box's, beside it).
        // So text far across above the first near the label's left is dropped; text on from it is kept.
        let near = inside.filter { texts[$0].bounds.minX < l.minX + 25 * h }
        if let top = near.map({ texts[$0].bounds.maxY }).max() {
            inside = inside.filter { texts[$0].bounds.minX < l.minX + 25 * h || texts[$0].bounds.maxY <= top + 0.3 * h }
        }
        let value = join(inside, maxLines: DwgTitleWords.maxLines(field), field: field)
        guard let value else { return nil }
        let top = inside.map { texts[$0].bounds.maxY }.max()!
        return (value.0, value.1, (l.minY - top) / h)
    }

    /// The text on a label's right on its line, to the next label.
    func right(_ index: Int) -> (String, DwgRect, Double)? {
        let l = texts[index].bounds, h = max(texts[index].height, 1e-6)
        let field = labels[index]!.field
        var limit = l.maxX + 40 * h
        for (i, other) in texts.enumerated() where i != index && isLabel(i) {
            let o = other.bounds
            if o.minX > l.maxX - 0.5 * h, abs(o.center.y - l.center.y) < h { limit = min(limit, o.minX) }
        }
        let inside = texts.indices.filter { i in
            guard i != index, !isLabel(i) else { return false }
            let t = texts[i]
            return t.bounds.minX >= l.maxX - 0.5 * h && t.bounds.maxX <= limit + h
                && abs(t.bounds.center.y - l.center.y) < 0.6 * max(h, t.height)
        }
        guard !inside.isEmpty, let value = join(inside, maxLines: 1, field: field) else { return nil }
        let left = inside.map { texts[$0].bounds.minX }.min()!
        return (value.0, value.1, (left - l.maxX) / h)
    }

    /// Texts as lines, top to bottom, each left to right: pieces joined by spaces, but not around a separator
    /// ("AB12" "-" "XYZ" as AB12-XYZ). Only the first `maxLines`, and those close under each other.
    func join(_ indices: [Int], maxLines: Int, field: DwgTitleBlock.Field) -> (String, DwgRect)? {
        let ordered = DwgTextWalker.readingOrder(indices.map { texts[$0] })
        var lines: [[DwgText]] = []
        for text in ordered {
            if let last = lines.last?.last, abs(last.bounds.maxY - text.bounds.maxY) <= 0.5 * min(last.height, text.height) {
                lines[lines.count - 1].append(text)
            } else {
                if let previous = lines.last {
                    // A line further below than a line and a half isn't the same value's.
                    let gap = previous.map(\.bounds.minY).min()! - text.bounds.maxY
                    if gap > 1.5 * previous.map(\.height).max()! { break }
                }
                if lines.count == maxLines { break }
                lines.append([text])
            }
        }
        guard !lines.isEmpty else { return nil }
        // Each line only as far as its first gap of more than three heights (beyond is another box's), and lines
        // after the first only where they start under it.
        for n in lines.indices {
            var kept = [lines[n][0]]
            for text in lines[n].dropFirst() {
                let h = max(kept.last!.height, text.height)
                if text.bounds.minX - kept.last!.bounds.maxX > 3 * h { break }
                kept.append(text)
            }
            lines[n] = kept
        }
        if let first = lines.first {
            let minX = first[0].bounds.minX, maxX = first.last!.bounds.maxX, h = first[0].height
            var count = 1
            while count < lines.count {
                let line = lines[count]
                let start = line[0].bounds.minX, end = line.last!.bounds.maxX
                guard abs(start - minX) <= 3 * h || (start < maxX && end > minX && abs(start - minX) <= 10 * h) else { break }
                count += 1
            }
            lines = Array(lines.prefix(count))
        }
        let separators: Set<String> = ["-", "_", "/", ".", "–"]
        let strings = lines.map { line -> String in
            var result = ""
            for (i, piece) in line.enumerated() {
                let s = piece.string.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                if i > 0 {
                    let previous = line[i - 1].string.trimmingCharacters(in: .whitespaces)
                    if !(separators.contains(s) || separators.contains(previous)) { result += " " }
                }
                result += s
            }
            return result
        }
        let bounds = lines.flatMap { $0 }.map(\.bounds).reduce(lines[0][0].bounds) { $0.union($1) }
        return (strings.joined(separator: " ").trimmingCharacters(in: .whitespaces), bounds)
    }

    // MARK: Revision table

    /// A heading row with a revision column and a date or description column; its rows, those of the texts in the
    /// revision column that look like revisions, above it or below it, whichever has more; each row's cells by
    /// column.
    mutating func findRevisionTable() {
        guard block.revisions.isEmpty else { return }
        var best: [DwgRevision] = []
        for (index, column) in headings where column == .revision {
            let head = texts[index], h = max(head.height, 1e-6)
            let row = headings.filter { abs(texts[$0.key].bounds.center.y - head.bounds.center.y) < h }
            guard row.values.contains(where: { $0 == .date || $0 == .description }) else { continue }
            let columns = row.map { (x: texts[$0.key].bounds.minX, column: $0.value, heading: texts[$0.key].string,
                                     bounds: texts[$0.key].bounds) }
                .sorted { $0.x < $1.x }
            let nextX = columns.first { $0.x > head.bounds.minX + h }?.x ?? head.bounds.maxX + 4 * h
            // Revisions in its column, above and below.
            let inColumn = texts.indices.filter { i in
                let t = texts[i].bounds
                return i != index && t.minX >= head.bounds.minX - 2 * h && t.minX < nextX
                    && DwgTitleWords.isRevision(texts[i].string.trimmingCharacters(in: .whitespaces))
            }
            var rows: [DwgRevision] = []
            for above in [true, false] {
                let side = inColumn.filter { above ? texts[$0].bounds.minY > head.bounds.maxY
                                                    : texts[$0].bounds.maxY < head.bounds.minY }
                    .sorted { above ? texts[$0].bounds.minY < texts[$1].bounds.minY
                                    : texts[$0].bounds.maxY > texts[$1].bounds.maxY }
                // Rows run on from the heading with no gap much bigger than the others.
                var taken: [Int] = []
                var edge = above ? head.bounds.maxY : head.bounds.minY
                var spacing = 6 * h
                for i in side {
                    let t = texts[i].bounds
                    let gap = above ? t.minY - edge : edge - t.maxY
                    if gap > max(spacing * 2.5, 3 * h) && !(taken.isEmpty && gap <= 8 * h) { break }
                    if let last = taken.last {
                        spacing = max(abs(texts[last].bounds.center.y - t.center.y), h)
                    }
                    taken.append(i)
                    edge = above ? t.maxY : t.minY
                }
                guard taken.count > rows.count else { continue }
                rows = taken.map { i in
                    let rev = texts[i]
                    var revision = DwgRevision(revision: rev.string.trimmingCharacters(in: .whitespaces))
                    let rh = max(rev.height, 1e-6)
                    for (j, cell) in texts.enumerated() where j != i && !isLabel(j) {
                        let sameRow = abs(cell.bounds.maxY - rev.bounds.maxY) < 0.6 * rh
                            || abs(cell.bounds.center.y - rev.bounds.center.y) < 0.6 * rh
                        guard sameRow, cell.bounds.minX > rev.bounds.maxX - 0.5 * rh else { continue }
                        guard let col = columns.min(by: { Self.columnDistance(cell.bounds, $0.bounds)
                                                          < Self.columnDistance(cell.bounds, $1.bounds) }),
                              col.column != .revision else { continue }
                        let s = cell.string.replacingOccurrences(of: "\n", with: " ")
                            .trimmingCharacters(in: .whitespaces)
                        Self.put(col.column, s, heading: col.heading, in: &revision)
                    }
                    return revision
                }
            }
            if rows.count > best.count { best = rows }
        }
        block.revisions = best
    }

    /// How far a cell is from a column's heading: left edges or centres, whichever are closer (columns are
    /// left-aligned or centred).
    static func columnDistance(_ cell: DwgRect, _ heading: DwgRect) -> Double {
        min(abs(cell.minX - heading.minX), abs(cell.center.x - heading.center.x))
    }

    mutating func fillFromRevisions() {
        guard let last = block.revisions.last else { return }
        set(.revision, last.revision, .revisionTable, foundBy: nil, bounds: nil)
        if let date = last.date, DwgTitleWords.plausible(date, for: .date) {
            set(.date, date, .revisionTable, foundBy: nil, bounds: nil)
        }
    }

    // MARK: Properties and the file's name

    mutating func fillFromProperties(_ summary: DwgSummary?) {
        guard let summary else { return }
        if DwgTitleWords.plausible(summary.title, for: .title) {
            set(.title, summary.title, .properties, foundBy: "Title", bounds: nil)
        }
        if DwgTitleWords.plausible(summary.revisionNumber, for: .revision) {
            set(.revision, summary.revisionNumber, .properties, foundBy: "Revision number", bounds: nil)
        }
        for property in summary.properties {
            guard let found = DwgTitleWords.field(ofLabel: property.name),
                  DwgTitleWords.plausible(property.value, for: found.field) else { continue }
            set(found.field, property.value, .properties, foundBy: property.name, bounds: nil)
        }
    }

    /// A-1234-P05.dwg: the drawing number, and the revision where one's on the end (after a separator, a P, C, T
    /// or similar and digits, or "Rev" and anything short).
    mutating func fillFromFileName(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        let stem = (name as NSString).deletingPathExtension
        var number = stem
        let patterns = [#"[\s_\-\.]+(REV(ISION)?[\s_\-\.]*)([A-Z]{0,2}[0-9]{1,3}|[A-Z])$"#,
                        #"[\s_\-\.]+()()([PCTDSA][0-9]{1,3})$"#, #"\s*[\(\[]()()([A-Z]{1,2}[0-9]{0,3}|[0-9]{1,3})[\)\]]$"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)),
                  let revision = Range(match.range(at: 3), in: stem), let whole = Range(match.range, in: stem)
            else { continue }
            set(.revision, String(stem[revision]).uppercased(), .fileName, foundBy: name, bounds: nil)
            number = String(stem[..<whole.lowerBound])
            break
        }
        if DwgTitleWords.plausible(number, for: .number) {
            set(.number, number, .fileName, foundBy: name, bounds: nil)
        }
    }
}
