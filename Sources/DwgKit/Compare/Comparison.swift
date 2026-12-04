import Foundation

/// What changed from one revision of a drawing to the next: its title block, the rows added to its revision table,
/// its text and entities, layout by layout, and the revision clouds and triangles that say where the drafter meant
/// the change to be. And an overlay of the two, drawn.
///
/// Entities are matched by handle, as handles last across saves of the same drawing; what's left, and every entity
/// of a drawing that was redrawn or copied (few handles in common), by type, layer and where it is. Text the same
/// way, a changed string shown word by word.
public struct DwgComparison: Sendable {
    public enum Change: String, Sendable, Codable {
        case added, removed, moved, changed
    }

    public struct FieldChange: Equatable, Sendable, Codable {
        public var layout: String
        public var field: DwgTitleBlock.Field
        public var old: String?
        public var new: String?
    }

    public struct Word: Equatable, Sendable, Codable {
        public enum Kind: String, Sendable, Codable { case same, added, removed }
        public var kind: Kind
        public var text: String
    }

    public struct TextChange: Equatable, Sendable, Codable {
        public var kind: Change
        public var layout: String
        public var old: DwgText?
        public var new: DwgText?
        /// A changed string, word by word.
        public var words: [Word] = []

        /// Where it is: in the new drawing, or (removed) the old.
        public var bounds: DwgRect { (new ?? old)!.bounds }
    }

    public struct EntityChange: Equatable, Sendable, Codable {
        public var kind: Change
        public var layout: String
        public var type: String
        public var layer: String
        public var old: UInt64?
        public var new: UInt64?
        /// Where it is on its layout (the new one's, or a removed one's), where it's drawn.
        public var bounds: DwgRect?
        /// How far a moved one moved.
        public var offset: DwgPoint2?
    }

    /// Entities changed on a layer.
    public struct LayerChanges: Equatable, Sendable, Codable {
        public var layer: String
        public var added = 0, removed = 0, moved = 0, changed = 0
        public var total: Int { added + removed + moved + changed }
    }

    /// A revision cloud or triangle in the new drawing.
    public struct Mark: Equatable, Sendable, Codable {
        public enum Kind: String, Sendable, Codable { case cloud, triangle }
        public var kind: Kind
        public var layout: String
        public var handle: UInt64
        public var bounds: DwgRect?
        /// A triangle's revision.
        public var label: String?
        /// Not in the old drawing.
        public var isNew: Bool
        /// The text inside a cloud, and how many of the changes are.
        public var text: [String] = []
        public var changes = 0
    }

    /// The layouts compared, old name and new (the same, or a drawing's only sheets).
    public let layouts: [(old: String, new: String)]
    public let titleBlock: [FieldChange]
    /// Rows of the new drawing's revision table that weren't in the old one's.
    public let revisionRows: [DwgRevision]
    public let text: [TextChange]
    public let entities: [EntityChange]
    public let clouds: [Mark]
    /// Blocks whose definitions changed (a title block's, a detail's), by name.
    public let blocks: [String]
    /// Whether entities were matched by their handles (a drawing edited) or, few being in both, where they are (a
    /// drawing redrawn).
    public let matchedByHandle: Bool

    let old: DwgDrawing
    let new: DwgDrawing

    /// Compares two revisions: one layout, by name, or every layout both have (a drawing's only sheet with the
    /// other's, if their names differ).
    public init(old: DwgDrawing, new: DwgDrawing, layout: String? = nil) {
        self.old = old
        self.new = new
        var pairs: [(DwgLayout, DwgLayout)] = []
        func named(_ d: DwgDrawing, _ name: String) -> DwgLayout? {
            d.layouts.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        }
        if let layout {
            if let a = named(old, layout), let b = named(new, layout) { pairs.append((a, b)) }
        } else {
            for a in old.layouts { if let b = named(new, a.name) { pairs.append((a, b)) } }
            let oldPaper = old.layouts.filter { !$0.isModel }, newPaper = new.layouts.filter { !$0.isModel }
            if oldPaper.count == 1, newPaper.count == 1, !pairs.contains(where: { $0.0.name == oldPaper[0].name }) {
                pairs.append((oldPaper[0], newPaper[0]))
            }
        }
        layouts = pairs.map { ($0.0.name, $0.1.name) }

        let changedBlocks = Self.changedBlocks(old, new)

        var fields: [FieldChange] = [], rows: [DwgRevision] = [], texts: [TextChange] = []
        var changes: [EntityChange] = [], marks: [Mark] = []
        var handles = 0, matched = 0
        for (a, b) in pairs {
            // Title block and revision table.
            let ta = old.titleBlock(in: a), tb = new.titleBlock(in: b)
            if ta?.isFound == true || tb?.isFound == true {
                for field in DwgTitleBlock.Field.allCases {
                    let va = ta?[field], vb = tb?[field]
                    if Self.squeezed(va) != Self.squeezed(vb) {
                        fields.append(FieldChange(layout: b.name, field: field, old: va, new: vb))
                    }
                }
                let before = Set((ta?.revisions ?? []).map(Self.rowKey))
                for row in tb?.revisions ?? [] where !before.contains(Self.rowKey(row)) {
                    if !rows.contains(where: { Self.rowKey($0) == Self.rowKey(row) }) { rows.append(row) }
                }
            }
            // Entities.
            var space = Space(old: old, new: new, oldLayout: a, newLayout: b, changedBlocks: changedBlocks)
            space.compare()
            handles += space.handleCandidates
            matched += space.handleMatches
            changes += space.changes
            // Text.
            texts += Self.compareText(old.text(in: a), new.text(in: b), layout: b.name, tolerance: space.tolerance,
                                      byHandle: space.handlesKept)
            // Clouds and triangles.
            marks += space.marks()
        }
        matchedByHandle = handles == 0 || Double(matched) >= 0.2 * Double(handles)
        // What's inside each mark.
        for i in marks.indices {
            guard let box = marks[i].bounds else { continue }
            let layout = marks[i].layout
            marks[i].text = new.text(in: new.layouts.first { $0.name == layout }!)
                .filter { box.contains($0.bounds.center) }.map(\.string)
            marks[i].changes = changes.filter { $0.layout == layout && $0.bounds.map(box.intersects) == true }.count
                + texts.filter { $0.layout == layout && box.intersects($0.bounds) }.count
        }
        // Blocks whose definitions changed, where a reference to one was seen to change.
        let changedHandles = Set(changes.filter { $0.kind == .changed }.compactMap(\.new))
        var placed = Set<String>()
        for (_, b) in pairs {
            for e in new.entities(in: b) where changedHandles.contains(e.handle) {
                if case .insert(let i) = e.kind { placed.insert(i.blockName.uppercased()) }
            }
        }
        blocks = changedBlocks.intersection(placed).sorted()
        titleBlock = fields
        revisionRows = rows
        text = texts
        entities = changes
        clouds = marks
    }

    // MARK: Results

    /// Nothing changed.
    public var isEmpty: Bool {
        titleBlock.isEmpty && revisionRows.isEmpty && text.isEmpty && entities.isEmpty && blocks.isEmpty
    }

    /// Entities changed, by layer, most first.
    public var layers: [LayerChanges] {
        var byLayer: [String: LayerChanges] = [:]
        for change in entities {
            var c = byLayer[change.layer] ?? LayerChanges(layer: change.layer)
            switch change.kind {
            case .added: c.added += 1
            case .removed: c.removed += 1
            case .moved: c.moved += 1
            case .changed: c.changed += 1
            }
            byLayer[change.layer] = c
        }
        return byLayer.values.sorted { $0.total != $1.total ? $0.total > $1.total : $0.layer < $1.layer }
    }

    /// The offset most moved entities moved by, where a third or more moved by the same (a view shifted on its
    /// sheet), and how many.
    public var movedTogether: (DwgPoint2, Int)? {
        let moved = entities.compactMap(\.offset)
        guard moved.count >= 10 else { return nil }
        let size = moved.map { hypot($0.x, $0.y) }.max() ?? 0
        let q = max(size * 1e-4, 1e-9)
        var groups: [String: (DwgPoint2, Int)] = [:]
        for o in moved {
            let key = "\(Int((o.x / q).rounded())),\(Int((o.y / q).rounded()))"
            groups[key] = (groups[key]?.0 ?? o, (groups[key]?.1 ?? 0) + 1)
        }
        guard let best = groups.values.max(by: { $0.1 < $1.1 }), best.1 * 3 >= moved.count else { return nil }
        return best
    }

    static func number(_ v: Double) -> String {
        let a = abs(v)
        return a >= 100 ? String(format: "%.0f", v) : a >= 1 ? String(format: "%.1f", v) : String(format: "%.3g", v)
    }

    /// What changed, in a few lines, as a person would put it.
    public var summary: [String] {
        var lines: [String] = []
        var seen = Set<String>()
        for change in titleBlock {
            let line = "\(Self.label(change.field)): \(change.old ?? "none") → \(change.new ?? "none")"
            if seen.insert(line).inserted { lines.append(line) }
        }
        for row in revisionRows {
            let parts = [row.revision, row.date, row.status, row.description].compactMap { $0 }.filter { !$0.isEmpty }
            lines.append("Revision row added: " + parts.joined(separator: " · "))
        }
        if !text.isEmpty {
            let count = { (k: Change) in self.text.filter { $0.kind == k }.count }
            var parts: [String] = []
            for k in [Change.added, .removed, .changed, .moved] where count(k) > 0 { parts.append("\(count(k)) \(k.rawValue)") }
            lines.append("Text: " + parts.joined(separator: ", "))
            let fieldStrings = Set(titleBlock.flatMap { [$0.old, $0.new] }.compactMap { $0 })
            let order: [Change: Int] = [.changed: 0, .added: 1, .removed: 2, .moved: 3]
            let examples = text.filter { change in
                !fieldStrings.contains(change.new?.string ?? "") && !fieldStrings.contains(change.old?.string ?? "")
            }.enumerated().sorted { (order[$0.element.kind]!, $0.offset) < (order[$1.element.kind]!, $1.offset) }
                .map(\.element).prefix(6)
            for change in examples {
                switch change.kind {
                case .added: lines.append("  + \(Self.short(change.new!.string))")
                case .removed: lines.append("  − \(Self.short(change.old!.string))")
                case .changed: lines.append("  ~ \(Self.short(change.old!.string)) → \(Self.short(change.new!.string))")
                case .moved: lines.append("  ↔ \(Self.short(change.new!.string))")
                }
            }
        }
        if !entities.isEmpty {
            let count = { (k: Change) in self.entities.filter { $0.kind == k }.count }
            var parts: [String] = []
            for k in [Change.added, .removed, .changed, .moved] where count(k) > 0 { parts.append("\(count(k)) \(k.rawValue)") }
            let top = layers.prefix(4).map { "\($0.layer) (\($0.total))" }.joined(separator: ", ")
            lines.append("Entities: " + parts.joined(separator: ", ") + (top.isEmpty ? "" : "; most on \(top)"))
            if let (offset, n) = movedTogether {
                lines.append("  \(n) of them moved together, by \(Self.number(offset.x)), \(Self.number(offset.y))")
            }
        }
        if !blocks.isEmpty {
            lines.append("Blocks changed: " + blocks.prefix(6).joined(separator: ", ") + (blocks.count > 6 ? ", …" : ""))
        }
        let newMarks = clouds.filter(\.isNew)
        if !newMarks.isEmpty {
            let c = newMarks.filter { $0.kind == .cloud }.count, t = newMarks.filter { $0.kind == .triangle }
            var parts: [String] = []
            if c > 0 { parts.append("\(c) new revision cloud\(c == 1 ? "" : "s")") }
            if !t.isEmpty {
                let labels = Set(t.compactMap(\.label)).sorted().joined(separator: ", ")
                parts.append("\(t.count) new revision triangle\(t.count == 1 ? "" : "s")" + (labels.isEmpty ? "" : " (\(labels))"))
            }
            lines.append(parts.joined(separator: "; "))
        }
        if !matchedByHandle, !entities.isEmpty {
            lines.append("Handles not kept (exported afresh, or redrawn): matched by what's drawn and where")
        }
        if lines.isEmpty { lines.append("No changes") }
        return lines
    }

    /// Both drawn on one sheet: what's the same in grey, what was removed (or was before it changed) in red, what
    /// was added (or is after it changed) in green. A layout by its new name.
    public func overlay(layout name: String? = nil, options: DwgRenderOptions = .init()) -> DwgView? {
        guard let pair = layouts.first(where: { name == nil ? true : $0.new.caseInsensitiveCompare(name!) == .orderedSame }),
              let a = old.layouts.first(where: { $0.name == pair.old }),
              let b = new.layouts.first(where: { $0.name == pair.new }) else { return nil }
        var gone = Set<UInt64>(), came = Set<UInt64>()
        for change in entities {
            if change.kind != .added, let h = change.old { gone.insert(h) }
            if change.kind != .removed, let h = change.new { came.insert(h) }
        }
        for change in text {
            if let t = change.old { gone.insert(t.insert ?? t.handle) }
            if let t = change.new { came.insert(t.insert ?? t.handle) }
        }
        let fonts = DwgFonts(folders: options.fontFolders, bigFontEncoding: DwgView.encoding(new))
        func render(_ d: DwgDrawing, _ layout: DwgLayout) -> DwgDisplayList {
            var renderer = DwgRenderer(drawing: d, options: options, fonts: fonts)
            renderer.tagOutermost = true
            renderer.draw(layout: layout)
            return renderer.list
        }
        let before = render(old, a), after = render(new, b)
        var list = DwgDisplayList()
        list.extend(before.bounds)
        list.extend(after.bounds)
        let grey = DwgPaint(rgb: 0xB4B4B4), red = DwgPaint(rgb: 0xD7261E), green = DwgPaint(rgb: 0x1A9E3C)
        func add(_ from: DwgDisplayList, paint: DwgPaint, where keep: (UInt64) -> Bool) {
            for item in from.items {
                switch item {
                case .fill(let path, let p, let evenOdd, let entity):
                    // Fills see-through, so they don't hide what's under them.
                    if keep(entity) { list.items.append(.fill(path, DwgPaint(red: paint.red, green: paint.green,
                        blue: paint.blue, alpha: p.alpha * 0.3), evenOdd: evenOdd, entity: entity)) }
                case .stroke(let path, var stroke, let entity):
                    if keep(entity) { stroke.paint = paint; list.items.append(.stroke(path, stroke, entity: entity)) }
                case .text(var run, let bounds, let entity):
                    if keep(entity) { run.paint = paint; list.items.append(.text(run, bounds: bounds, entity: entity)) }
                case .image:
                    // Pictures left out, in their colours; their frames show.
                    continue
                case .clip, .endClip:
                    list.items.append(item)
                }
            }
        }
        add(after, paint: grey) { !came.contains($0) }
        add(before, paint: red) { gone.contains($0) }
        add(after, paint: green) { came.contains($0) }
        return DwgView(layout: b.name, isModel: b.isModel, imperial: new.header.integer("$MEASUREMENT") == 0,
                       list: list, options: options, fonts: fonts)
    }

    // MARK: Helpers

    static func squeezed(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? nil : t
    }

    static func rowKey(_ row: DwgRevision) -> String {
        [row.revision, row.date ?? "", row.description ?? ""].map { squeezed($0)?.uppercased() ?? "" }
            .joined(separator: "|")
    }

    static func label(_ field: DwgTitleBlock.Field) -> String {
        switch field {
        case .number: return "Number"
        case .title: return "Title"
        case .revision: return "Revision"
        case .status: return "Status"
        case .date: return "Date"
        case .scale: return "Scale"
        case .paperSize: return "Paper"
        case .project: return "Project"
        case .projectNumber: return "Project number"
        case .client: return "Client"
        case .drawnBy: return "Drawn by"
        case .checkedBy: return "Checked by"
        case .approvedBy: return "Approved by"
        case .designedBy: return "Designed by"
        }
    }

    static func short(_ s: String) -> String {
        let one = s.split(whereSeparator: \.isNewline).joined(separator: " / ")
        return one.count > 70 ? String(one.prefix(69)) + "…" : one
    }

    /// The words of two strings: the same, removed and added, by their longest common run.
    static func words(_ a: String, _ b: String) -> [Word] {
        let x = a.split(whereSeparator: \.isWhitespace).map(String.init)
        let y = b.split(whereSeparator: \.isWhitespace).map(String.init)
        guard x.count * y.count <= 250_000 else {
            return x.map { Word(kind: .removed, text: $0) } + y.map { Word(kind: .added, text: $0) }
        }
        var table = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in stride(from: x.count - 1, through: 0, by: -1) {
            for j in stride(from: y.count - 1, through: 0, by: -1) {
                table[i][j] = x[i] == y[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var result: [Word] = [], i = 0, j = 0
        while i < x.count || j < y.count {
            if i < x.count, j < y.count, x[i] == y[j] {
                result.append(Word(kind: .same, text: x[i])); i += 1; j += 1
            } else if i < x.count, j == y.count || table[i + 1][j] >= table[i][j + 1] {
                result.append(Word(kind: .removed, text: x[i])); i += 1
            } else {
                result.append(Word(kind: .added, text: y[j])); j += 1
            }
        }
        return result
    }

    /// How alike two strings are: the characters they have in common, in order, over the longer's length.
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a.lowercased()), y = Array(b.lowercased())
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        guard x.count * y.count <= 250_000 else { return 0 }
        var previous = Array(repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            var row = Array(repeating: 0, count: y.count + 1)
            for j in 1...y.count {
                row[j] = x[i - 1] == y[j - 1] ? previous[j - 1] + 1 : max(previous[j], row[j - 1])
            }
            previous = row
        }
        return Double(previous[y.count]) / Double(max(x.count, y.count))
    }

    /// Text matched: by its entity (and the block reference it's in), then the same string in the same place, then
    /// a different string in the same place (changed), then the same string elsewhere (moved).
    static func compareText(_ a: [DwgText], _ b: [DwgText], layout: String, tolerance: Double,
                            byHandle: Bool = true) -> [TextChange] {
        struct Key: Hashable { var handle: UInt64; var insert: UInt64; var tag: String }
        func key(_ t: DwgText) -> Key { Key(handle: t.handle, insert: t.insert ?? 0, tag: t.tag ?? "") }
        func near(_ s: DwgText, _ t: DwgText) -> Bool {
            let d = hypot(s.position.x - t.position.x, s.position.y - t.position.y)
            return d <= max(0.5 * max(s.height, t.height), tolerance)
        }
        var result: [TextChange] = []
        var leftA: [DwgText] = [], leftB: [DwgText] = []
        var byKey: [Key: [DwgText]] = [:]
        for t in b { byKey[key(t), default: []].append(t) }
        for s in a {
            guard byHandle, var list = byKey[key(s)], !list.isEmpty else { leftA.append(s); continue }
            let t = list.removeFirst()
            byKey[key(s)] = list
            if s.string == t.string {
                if !near(s, t) { result.append(TextChange(kind: .moved, layout: layout, old: s, new: t)) }
            } else {
                result.append(TextChange(kind: .changed, layout: layout, old: s, new: t, words: words(s.string, t.string)))
            }
        }
        leftB = byKey.values.flatMap { $0 }
        // The same string in the same place: the same text (redrawn, or another handle).
        func cell(_ t: DwgText) -> String {
            let q = max(tolerance * 100, 1e-9)
            return "\(t.string)|\(Int((t.position.x / q).rounded()))|\(Int((t.position.y / q).rounded()))"
        }
        var available: [String: Int] = [:]
        for t in leftB { available[cell(t), default: 0] += 1 }
        var consumed: [String: Int] = [:]
        var stillA: [DwgText] = []
        for s in leftA {
            let c = cell(s)
            if available[c, default: 0] > 0 {
                available[c]! -= 1
                consumed[c, default: 0] += 1
            } else {
                stillA.append(s)
            }
        }
        var stillB: [DwgText] = []
        for t in leftB {
            let c = cell(t)
            if consumed[c, default: 0] > 0 { consumed[c]! -= 1 } else { stillB.append(t) }
        }
        leftA = stillA
        leftB = stillB
        // The same string elsewhere: moved (the nearest).
        var used = Set<Int>()
        var unmatched: [DwgText] = []
        for s in leftA {
            let candidates = leftB.indices.filter { !used.contains($0) && leftB[$0].string == s.string }
            if let j = candidates.min(by: { hypot(leftB[$0].position.x - s.position.x, leftB[$0].position.y - s.position.y)
                < hypot(leftB[$1].position.x - s.position.x, leftB[$1].position.y - s.position.y) }) {
                used.insert(j)
                result.append(TextChange(kind: .moved, layout: layout, old: s, new: leftB[j]))
            } else {
                unmatched.append(s)
            }
        }
        // A like string in the same place (or the same attribute): changed.
        var removed: [DwgText] = []
        for s in unmatched {
            if let j = leftB.indices.first(where: { j in
                let t = leftB[j]
                guard !used.contains(j), t.kind == s.kind, near(s, t) else { return false }
                return (s.tag != nil && s.tag == t.tag) || similarity(s.string, t.string) >= 0.5
            }) {
                used.insert(j)
                result.append(TextChange(kind: .changed, layout: layout, old: s, new: leftB[j],
                                         words: words(s.string, leftB[j].string)))
            } else {
                removed.append(s)
            }
        }
        for s in removed { result.append(TextChange(kind: .removed, layout: layout, old: s, new: nil)) }
        for j in leftB.indices where !used.contains(j) {
            result.append(TextChange(kind: .added, layout: layout, old: nil, new: leftB[j]))
        }
        return result
    }

    /// An entity as it'd be compared: what it is and where, not which handles it has or points to.
    static func normalized(_ entity: DwgEntity) -> DwgEntity {
        var e = entity
        e.handle = 0
        e.owner = 0
        e.extendedData = [:]
        switch e.kind {
        case .insert(var insert):
            insert.attributes = insert.attributes.map(normalized)
            e.kind = .insert(insert)
        case .dimension(var dimension):
            // Its block is made again, under another name, whenever it changes.
            dimension.blockName = ""
            e.kind = .dimension(dimension)
        case .hatch(var hatch):
            hatch.paths = hatch.paths.map { var p = $0; p.sources = []; return p }
            e.kind = .hatch(hatch)
        case .leader(var leader):
            leader.annotation = nil
            e.kind = .leader(leader)
        case .raster(var raster):
            raster.definition = nil
            e.kind = .raster(raster)
        case .viewport(var viewport):
            viewport.frozenLayers = []
            viewport.clipBoundary = nil
            e.kind = .viewport(viewport)
        default:
            break
        }
        return e
    }

    /// Blocks both drawings define, by name, whose entities differ (and those that place them).
    static func changedBlocks(_ a: DwgDrawing, _ b: DwgDrawing) -> Set<String> {
        func named(_ d: DwgDrawing) -> [String: DwgBlock] {
            var result: [String: DwgBlock] = [:]
            for block in d.blocks {
                let name = block.name.uppercased()
                // Model and paper space are compared as layouts; anonymous blocks (dimensions', dynamic blocks')
                // are named afresh on each save.
                guard !name.hasPrefix("*") else { continue }
                result[name] = block
            }
            return result
        }
        let x = named(a), y = named(b)
        var changed = Set<String>()
        for (name, block) in x {
            guard let other = y[name] else { continue }
            if block.entities.count != other.entities.count
                || zip(block.entities, other.entities).contains(where: { normalized($0) != normalized($1) }) {
                changed.insert(name)
            }
        }
        // And blocks that place a changed one.
        var grew = true
        while grew {
            grew = false
            for (name, block) in y where !changed.contains(name) && x[name] != nil {
                if block.entities.contains(where: { e in
                    if case .insert(let i) = e.kind { return changed.contains(i.blockName.uppercased()) }
                    return false
                }) {
                    changed.insert(name)
                    grew = true
                }
            }
        }
        return changed
    }
}

extension DwgRect {
    func intersects(_ other: DwgRect) -> Bool {
        minX <= other.maxX && maxX >= other.minX && minY <= other.maxY && maxY >= other.minY
    }
}

/// One layout's entities, old and new, matched.
struct Space {
    let old: DwgDrawing
    let new: DwgDrawing
    let oldLayout: DwgLayout
    let newLayout: DwgLayout
    let changedBlocks: Set<String>
    var oldBounds: [UInt64: DwgRect] = [:]
    var newBounds: [UInt64: DwgRect] = [:]
    /// What each entity draws, rounded to the tolerance, hashed: where it is, and (to tell one moved) its shape
    /// from its box's corner.
    var oldPrints: [UInt64: Prints] = [:]
    var newPrints: [UInt64: Prints] = [:]
    var tolerance = 1e-9
    var changes: [DwgComparison.EntityChange] = []
    var handleCandidates = 0, handleMatches = 0
    /// Whether most of what's the same kept its handle: handles can be gone by.
    var handlesKept = true
    /// New entities matched to old ones, and new entities that weren't.
    var matchedNew = Set<UInt64>()

    init(old: DwgDrawing, new: DwgDrawing, oldLayout: DwgLayout, newLayout: DwgLayout, changedBlocks: Set<String>) {
        self.old = old
        self.new = new
        self.oldLayout = oldLayout
        self.newLayout = newLayout
        self.changedBlocks = changedBlocks
    }

    struct Prints: Equatable {
        var absolute: Int
        var relative: Int
    }

    /// A layout's entities drawn (a block reference's, all it places): where each is, and its prints.
    static func drawn(_ drawing: DwgDrawing, _ layout: DwgLayout) -> DwgDisplayList {
        var renderer = DwgRenderer(drawing: drawing, options: DwgRenderOptions(plottedOnly: false), fonts: DwgFonts())
        renderer.tagOutermost = true
        renderer.viewportContents = false
        renderer.draw(layout: layout)
        return renderer.list
    }

    static func bounds(_ list: DwgDisplayList) -> [UInt64: DwgRect] {
        var result: [UInt64: DwgRect] = [:]
        func add(_ h: UInt64, _ box: DwgRect?) {
            guard let box else { return }
            result[h] = result[h].map { $0.union(box) } ?? box
        }
        for item in list.items {
            switch item {
            case .fill(let path, _, _, let h), .stroke(let path, _, let h): add(h, path.bounds)
            case .text(_, let box, let h): add(h, box)
            case .image(let picture, let h): add(h, picture.clip.bounds)
            case .clip, .endClip: continue
            }
        }
        return result
    }

    static func prints(_ list: DwgDisplayList, bounds: [UInt64: DwgRect], grid q: Double) -> [UInt64: Prints] {
        var absolute: [UInt64: Hasher] = [:], relative: [UInt64: Hasher] = [:]
        func cell(_ v: Double) -> Int { v.isFinite ? Int((v / q).rounded()) : 0 }
        func point(_ h: UInt64, _ p: DwgPoint2, _ origin: DwgPoint2) {
            absolute[h, default: Hasher()].combine(cell(p.x))
            absolute[h, default: Hasher()].combine(cell(p.y))
            relative[h, default: Hasher()].combine(cell(p.x - origin.x))
            relative[h, default: Hasher()].combine(cell(p.y - origin.y))
        }
        func both(_ h: UInt64, _ value: some Hashable) {
            absolute[h, default: Hasher()].combine(value)
            relative[h, default: Hasher()].combine(value)
        }
        func path(_ h: UInt64, _ path: DwgPath, _ origin: DwgPoint2) {
            for element in path.elements {
                switch element {
                case .move(let p): both(h, 1); point(h, p, origin)
                case .line(let p): both(h, 2); point(h, p, origin)
                case .curve(let a, let b, let p): both(h, 3); point(h, a, origin); point(h, b, origin); point(h, p, origin)
                case .close: both(h, 4)
                }
            }
        }
        for item in list.items {
            switch item {
            case .fill(let p, let paint, _, let h):
                guard let box = bounds[h] else { continue }
                both(h, paint.hex)
                path(h, p, DwgPoint2(x: box.minX, y: box.minY))
            case .stroke(let p, let stroke, let h):
                guard let box = bounds[h] else { continue }
                both(h, stroke.paint.hex)
                both(h, Int((stroke.points * 100).rounded()))
                path(h, p, DwgPoint2(x: box.minX, y: box.minY))
            case .text(let run, _, let h):
                guard let box = bounds[h] else { continue }
                both(h, run.string)
                both(h, run.paint.hex)
                let m = run.transform
                for v in [m.a, m.b, m.c, m.d] { both(h, Int((v / max(run.size, 1e-12) * 1e4).rounded())) }
                point(h, DwgPoint2(x: m.tx, y: m.ty), DwgPoint2(x: box.minX, y: box.minY))
            case .image(let picture, let h):
                // Another picture in the same frame is a change.
                guard bounds[h] != nil else { continue }
                both(h, picture.data.count)
                both(h, picture.data.prefix(4096))
            case .clip, .endClip:
                continue
            }
        }
        var result: [UInt64: Prints] = [:]
        for (h, a) in absolute { result[h] = Prints(absolute: a.finalize(), relative: relative[h]!.finalize()) }
        return result
    }

    mutating func compare() {
        let a = old.entities(in: oldLayout), b = new.entities(in: newLayout)
        let oldList = Self.drawn(old, oldLayout), newList = Self.drawn(new, newLayout)
        oldBounds = Self.bounds(oldList)
        newBounds = Self.bounds(newList)
        var span = 0.0
        for box in Array(oldBounds.values) + Array(newBounds.values) {
            span = max(span, abs(box.minX), abs(box.maxX), abs(box.minY), abs(box.maxY))
        }
        tolerance = max(span * 1e-7, 1e-9)
        oldPrints = Self.prints(oldList, bounds: oldBounds, grid: tolerance * 10)
        newPrints = Self.prints(newList, bounds: newBounds, grid: tolerance * 10)

        // Drawing just the same: the same entity, whatever its handle (Revit numbers them afresh on each export).
        var byPrint: [Int: [DwgEntity]] = [:]
        for y in b { if let p = newPrints[y.handle] { byPrint[p.absolute, default: []].append(y) } }
        var leftOld: [DwgEntity] = []
        var sameHandle = 0, identical = 0
        for x in a {
            guard let p = oldPrints[x.handle], var list = byPrint[p.absolute], !list.isEmpty,
                  let i = list.firstIndex(where: { $0.handle == x.handle && $0.layer == x.layer })
                    ?? list.firstIndex(where: { $0.layer == x.layer }) else { leftOld.append(x); continue }
            let y = list.remove(at: i)
            byPrint[p.absolute] = list
            matchedNew.insert(y.handle)
            identical += 1
            if y.handle == x.handle { sameHandle += 1 }
        }
        // Handles kept, where most of what's the same kept its own.
        handleCandidates = identical
        handleMatches = sameHandle
        let byHandle = identical == 0 || Double(sameHandle) >= 0.5 * Double(identical)
        handlesKept = byHandle
        var leftNew = b.filter { !matchedNew.contains($0.handle) }
        if byHandle {
            // The rest by handle: of the same type, and on the same layer or in the same place.
            let newByHandle = Dictionary(leftNew.map { ($0.handle, $0) }, uniquingKeysWith: { x, _ in x })
            var rest: [DwgEntity] = []
            for x in leftOld {
                guard let y = newByHandle[x.handle], y.type == x.type, !matchedNew.contains(y.handle),
                      y.layer == x.layer || (oldBounds[x.handle].flatMap { bx in newBounds[y.handle].map(bx.intersects) }
                                              ?? false) else { rest.append(x); continue }
                compare(x, y)
            }
            leftOld = rest
            leftNew = leftNew.filter { !matchedNew.contains($0.handle) }
        }
        matchLeftovers(leftOld, leftNew)
    }

    /// Two entities matched: the same, moved, or changed.
    mutating func compare(_ x: DwgEntity, _ y: DwgEntity) {
        matchedNew.insert(y.handle)
        let bx = oldBounds[x.handle], by = newBounds[y.handle]
        let px = oldPrints[x.handle], py = newPrints[y.handle]
        // What it draws, where it draws something; else what it is.
        var same: Bool
        if let px, let py {
            same = px.absolute == py.absolute && x.layer == y.layer
        } else {
            same = DwgComparison.normalized(x) == DwgComparison.normalized(y)
            if same, case .insert(let i) = y.kind, changedBlocks.contains(i.blockName.uppercased()) { same = false }
        }
        guard !same else { return }
        if let px, let py, let bx, let by, px.relative == py.relative, px.absolute != py.absolute {
            add(.moved, x, y, offset: DwgPoint2(x: by.minX - bx.minX, y: by.minY - bx.minY))
        } else if px == nil || py == nil, let bx, let by, abs(bx.width - by.width) <= 10 * tolerance,
           abs(bx.height - by.height) <= 10 * tolerance,
           hypot(bx.minX - by.minX, bx.minY - by.minY) > 10 * tolerance, sameShape(x, y) {
            add(.moved, x, y, offset: DwgPoint2(x: by.minX - bx.minX, y: by.minY - bx.minY))
        } else {
            add(.changed, x, y)
        }
    }

    /// Whether two entities differ only in where they are: the same once one's box is moved onto the other's.
    func sameShape(_ x: DwgEntity, _ y: DwgEntity) -> Bool {
        var a = DwgComparison.normalized(x), b = DwgComparison.normalized(y)
        a.layer = ""; b.layer = ""
        if case .insert(var i) = a.kind, case .insert(var j) = b.kind {
            i.insertion = .zero; j.insertion = .zero
            i.attributes = []; j.attributes = []
            return i == j && a.color == b.color
        }
        // Otherwise their properties match, and their boxes are the same size (checked already).
        return a.type == b.type && a.color == b.color && a.linetype == b.linetype && a.lineweight == b.lineweight
    }

    mutating func add(_ kind: DwgComparison.Change, _ x: DwgEntity?, _ y: DwgEntity?, offset: DwgPoint2? = nil) {
        let e = (y ?? x)!
        let bounds = y.flatMap { newBounds[$0.handle] } ?? x.flatMap { oldBounds[$0.handle] }
        changes.append(DwgComparison.EntityChange(kind: kind, layout: newLayout.name, type: e.type, layer: e.layer,
                                                  old: x?.handle, new: y?.handle, bounds: bounds, offset: offset))
    }

    /// Entities not matched by handle: the same where they're alike and in the same place (redrawn), moved where
    /// alike and the same size elsewhere, else added or removed.
    mutating func matchLeftovers(_ a: [DwgEntity], _ b: [DwgEntity]) {
        let q = max(tolerance * 1000, 1e-9)
        func cell(_ v: Double) -> Int { Int((v / q).rounded()) }
        func place(_ e: DwgEntity, _ box: DwgRect?) -> String {
            guard let box else { return "\(e.type)|\(e.layer)|-" }
            return "\(e.type)|\(e.layer)|\(cell(box.minX))|\(cell(box.minY))|\(cell(box.maxX))|\(cell(box.maxY))"
        }
        func size(_ e: DwgEntity, _ box: DwgRect?) -> String? {
            guard let box else { return nil }
            return "\(e.type)|\(e.layer)|\(cell(box.width))|\(cell(box.height))"
        }
        // Drawing just the same: the same entity (another handle, or redrawn).
        var byPrint: [Int: [DwgEntity]] = [:]
        for y in b { if let p = newPrints[y.handle] { byPrint[p.absolute, default: []].append(y) } }
        var a = a
        a.removeAll { x in
            guard let p = oldPrints[x.handle], var list = byPrint[p.absolute],
                  let i = list.firstIndex(where: { $0.layer == x.layer }) else { return false }
            matchedNew.insert(list.remove(at: i).handle)
            byPrint[p.absolute] = list
            return true
        }
        let b = b.filter { !matchedNew.contains($0.handle) }
        // Drawing the same shape elsewhere: moved.
        var byShape: [Int: [DwgEntity]] = [:]
        for y in b { if let p = newPrints[y.handle] { byShape[p.relative, default: []].append(y) } }
        a.removeAll { x in
            guard let p = oldPrints[x.handle], let bx = oldBounds[x.handle], var list = byShape[p.relative],
                  !list.isEmpty else { return false }
            let i = list.indices.min { i, j in
                let bi = newBounds[list[i].handle]!, bj = newBounds[list[j].handle]!
                return hypot(bi.minX - bx.minX, bi.minY - bx.minY) < hypot(bj.minX - bx.minX, bj.minY - bx.minY)
            }!
            let y = list.remove(at: i)
            byShape[p.relative] = list
            matchedNew.insert(y.handle)
            let by = newBounds[y.handle]!
            add(.moved, x, y, offset: DwgPoint2(x: by.minX - bx.minX, y: by.minY - bx.minY))
            return true
        }
        let rest = b.filter { !matchedNew.contains($0.handle) }
        // In the same place: the same entity, or (handles not kept) one changed.
        var byPlace: [String: [DwgEntity]] = [:]
        for y in rest { byPlace[place(y, newBounds[y.handle]), default: []].append(y) }
        var restOld: [DwgEntity] = []
        for x in a {
            let key = place(x, oldBounds[x.handle])
            guard var list = byPlace[key], !list.isEmpty else { restOld.append(x); continue }
            let nx = DwgComparison.normalized(x)
            let i = list.firstIndex { DwgComparison.normalized($0) == nx } ?? (oldBounds[x.handle] == nil ? nil : 0)
            guard let i else { restOld.append(x); continue }
            let y = list.remove(at: i)
            byPlace[key] = list
            compare(x, y)
        }
        // The same size elsewhere: moved.
        var bySize: [String: [DwgEntity]] = [:]
        for list in byPlace.values {
            for y in list { if let k = size(y, newBounds[y.handle]) { bySize[k, default: []].append(y) } }
        }
        var removed: [DwgEntity] = []
        for x in restOld {
            guard let k = size(x, oldBounds[x.handle]), var list = bySize[k], !list.isEmpty,
                  let bx = oldBounds[x.handle] else { removed.append(x); continue }
            let i = list.indices.min { i, j in
                let bi = newBounds[list[i].handle]!, bj = newBounds[list[j].handle]!
                return hypot(bi.minX - bx.minX, bi.minY - bx.minY) < hypot(bj.minX - bx.minX, bj.minY - bx.minY)
            }!
            let y = list.remove(at: i)
            bySize[k] = list
            guard sameShape(x, y) else { removed.append(x); list.append(y); bySize[k] = list; continue }
            matchedNew.insert(y.handle)
            let by = newBounds[y.handle]!
            add(.moved, x, y, offset: DwgPoint2(x: by.minX - bx.minX, y: by.minY - bx.minY))
        }
        for x in removed { add(.removed, x, nil) }
        for y in b where !matchedNew.contains(y.handle) { add(.added, nil, y) }
    }

    /// The new layout's revision clouds (polylines of arcs, or AutoCAD's REVCLOUD) and triangles (a block of a
    /// triangle and a short label).
    func marks() -> [DwgComparison.Mark] {
        let blocks = Dictionary(new.blocks.map { ($0.name.uppercased(), $0) }, uniquingKeysWith: { x, _ in x })
        var result: [DwgComparison.Mark] = []
        for e in new.entities(in: newLayout) {
            let isNew = !matchedNew.contains(e.handle) || changes.contains { $0.new == e.handle && $0.kind == .changed }
            if Self.isCloud(e, tolerance: tolerance) {
                result.append(DwgComparison.Mark(kind: .cloud, layout: newLayout.name, handle: e.handle,
                                                 bounds: newBounds[e.handle], label: nil, isNew: isNew))
            } else if case .insert(let insert) = e.kind, let block = blocks[insert.blockName.uppercased()],
                      let label = Self.triangleLabel(insert, block) {
                result.append(DwgComparison.Mark(kind: .triangle, layout: newLayout.name, handle: e.handle,
                                                 bounds: newBounds[e.handle], label: label, isNew: isNew))
            }
        }
        return result
    }

    static func isCloud(_ e: DwgEntity, tolerance: Double) -> Bool {
        if e.extendedData.keys.contains(where: { $0.uppercased().contains("REVCLOUD") }) { return true }
        guard case .polyline(let p) = e.kind, !p.isMesh, p.vertices.count >= 6 else { return false }
        let segments = p.isClosed ? p.vertices : Array(p.vertices.dropLast())
        let arcs = segments.filter { abs($0.bulge) > 0.05 }.count
        guard Double(arcs) >= 0.8 * Double(segments.count) else { return false }
        // All bulging the same way, round a closed loop.
        let positive = segments.filter { $0.bulge > 0.05 }.count
        guard positive == 0 || positive == arcs else { return false }
        if p.isClosed { return true }
        let first = p.vertices.first!.point, last = p.vertices.last!.point
        let size = p.vertices.map(\.point.x).max()! - p.vertices.map(\.point.x).min()!
        return hypot(first.x - last.x, first.y - last.y) <= max(size * 0.05, tolerance)
    }

    /// A revision triangle's label: a block drawing a triangle, with one short attribute or text.
    static func triangleLabel(_ insert: DwgEntity.Insert, _ block: DwgBlock) -> String? {
        var triangle = false, lines = 0, labels: [String] = []
        for e in block.entities {
            switch e.kind {
            case .polyline(let p):
                let n = p.isClosed ? p.vertices.count : p.vertices.count - 1
                if n == 3, p.vertices.allSatisfy({ abs($0.bulge) < 1e-9 }) { triangle = true }
            case .line: lines += 1
            case .text(let t): labels.append(DwgTextFormat.plainText(t.string))
            case .attributeDefinition: break
            default: break
            }
        }
        if lines == 3 { triangle = true }
        guard triangle else { return nil }
        for a in insert.attributes {
            if case .attribute(let value) = a.kind { labels.insert(DwgTextFormat.plainText(value.text.string), at: 0) }
        }
        // A revision's mark: A, P03, C2 (not a tag like RWP).
        return labels.map { $0.trimmingCharacters(in: .whitespaces) }.first {
            !$0.isEmpty && $0 != "-" && $0.count <= 4 && DwgTitleWords.isRevision($0.uppercased())
        }
    }
}
