import Foundation

/// One record of a DXF: an entity, table record or object, from its `0 TYPE` group to the next group 0.
///
/// Its groups are split into what's read: the record's own groups, without the application groups in braces
/// (`102 {ACAD_REACTORS` ... `102 }`, whose 330s would be taken for the owner) and without an embedded object
/// (`101`, as R2018 puts after an MTEXT or attribute, whose groups would be taken for its own); and its extended data,
/// by application.
struct DxfRecord {
    var type: String
    var groups: [DwgGroup]
    var extendedData: [String: [DwgGroup]]
    /// The line of the file it starts at (text DXF), for warnings.
    var line: Int

    init(type: String, raw: [DwgGroup], line: Int = 0) {
        self.type = type
        self.line = line
        var groups = [DwgGroup]()
        groups.reserveCapacity(raw.count)
        var extendedData = [String: [DwgGroup]]()
        var application: String?
        var braces = 0
        var embedded = false
        for group in raw {
            if group.code == 1001 {
                application = group.value.string ?? ""
                if extendedData[application!] == nil { extendedData[application!] = [] }
                continue
            }
            if let application {
                extendedData[application, default: []].append(group)
                continue
            }
            if group.code == 102, let text = group.value.string {
                if text.hasPrefix("{") { braces += 1 } else if text.hasPrefix("}") { braces = max(0, braces - 1) }
                continue
            }
            if braces > 0 { continue }
            if group.code == 101 { embedded = true }
            if embedded { continue }
            groups.append(Self.unescaped(group, type: type))
        }
        self.groups = groups
        self.extendedData = extendedData
    }

    /// Text formatted as MTEXT is: an MTEXT's, a dimension's, a multileader's. Its `\U+XXXX` stay, with its other
    /// codes.
    static let formattedTypes: Set<String> = ["MTEXT", "DIMENSION", "MULTILEADER", "ACAD_TABLE"]

    /// A group with `\U+XXXX` read as the character it names, but in formatted text.
    static func unescaped(_ group: DwgGroup, type: String) -> DwgGroup {
        guard case .string(let text) = group.value, text.contains("\\U+") || text.contains("\\u+") else { return group }
        if formattedTypes.contains(type), group.code == 1 || group.code == 3 { return group }
        return DwgGroup(group.code, .string(DxfGroupReader.unescape(text)))
    }

    func first(_ code: Int) -> DwgValue? { groups.first { $0.code == code }?.value }
    func all(_ code: Int) -> [DwgValue] { groups.filter { $0.code == code }.map(\.value) }

    func string(_ code: Int) -> String? { first(code)?.string }
    func double(_ code: Int) -> Double? { first(code)?.double }
    func int(_ code: Int) -> Int? { first(code)?.integer.map { Int(clamping: $0) } }
    func handle(_ code: Int) -> UInt64? { first(code)?.handle }
    func bool(_ code: Int) -> Bool? { first(code)?.bool }

    /// A point: its X at `code`, and Y and Z at `code + 10` and `code + 20` after it.
    func point(_ code: Int) -> DwgPoint3? {
        guard let index = groups.firstIndex(where: { $0.code == code }) else { return nil }
        return Self.point(in: groups, at: index)
    }

    /// The point whose X is the group at `index`, its Y and Z from the groups after it.
    static func point(in groups: [DwgGroup], at index: Int) -> DwgPoint3? {
        guard index < groups.count, let x = groups[index].value.double else { return nil }
        let code = groups[index].code
        var y = 0.0, z = 0.0
        var next = index + 1
        if next < groups.count, groups[next].code == code + 10 {
            y = groups[next].value.double ?? 0
            next += 1
            if next < groups.count, groups[next].code == code + 20 { z = groups[next].value.double ?? 0 }
        }
        return DwgPoint3(x: x, y: y, z: z)
    }

    /// The handle: group 5, or 105 in a dimension style.
    var handle: UInt64 { handle(5) ?? handle(105) ?? 0 }

    /// The owner: the 330 before the first subclass marker.
    var owner: UInt64 {
        for group in groups {
            if group.code == 100 { break }
            if group.code == 330 { return group.value.handle ?? 0 }
        }
        return 0
    }

    /// The groups of one subclass (from `100 name` to the next 100), or nil where it has no such marker.
    func subclass(_ name: String) -> DxfRecord? {
        guard let start = groups.firstIndex(where: { $0.code == 100 && $0.value.string == name }) else { return nil }
        let rest = groups[(start + 1)...]
        let end = rest.firstIndex { $0.code == 100 } ?? groups.endIndex
        var record = self
        record.groups = Array(groups[(start + 1)..<end])
        return record
    }

    /// The groups after the common entity ones: after the second subclass marker (AcDbEntity's end), or all of them
    /// in a file without markers (R12).
    var body: DxfRecord {
        let markers = groups.indices.filter { groups[$0].code == 100 }
        guard let entity = markers.firstIndex(where: { groups[$0].value.string == "AcDbEntity" }) else {
            return self
        }
        var record = self
        let start = entity + 1 < markers.count ? markers[entity + 1] : groups.endIndex
        record.groups = Array(groups[start...])
        return record
    }

    /// The common groups: up to the subclass after AcDbEntity, or all of them without markers.
    var common: DxfRecord {
        let markers = groups.indices.filter { groups[$0].code == 100 }
        guard let entity = markers.firstIndex(where: { groups[$0].value.string == "AcDbEntity" }) else {
            return self
        }
        var record = self
        let end = entity + 1 < markers.count ? markers[entity + 1] : groups.endIndex
        record.groups = Array(groups[..<end])
        return record
    }
}

/// Reads groups in order, for records whose groups repeat (polylines' vertices, hatches' paths).
struct DxfCursor {
    let groups: [DwgGroup]
    var index = 0

    init(_ groups: [DwgGroup]) { self.groups = groups }

    var isAtEnd: Bool { index >= groups.count }
    var code: Int? { isAtEnd ? nil : groups[index].code }

    /// The next group's value if its code is `code`, moving past it; else nil, not moving.
    mutating func take(_ code: Int) -> DwgValue? {
        guard !isAtEnd, groups[index].code == code else { return nil }
        defer { index += 1 }
        return groups[index].value
    }

    mutating func double(_ code: Int) -> Double? { take(code)?.double }
    mutating func int(_ code: Int) -> Int? { take(code)?.integer.map { Int(clamping: $0) } }

    /// A point at `code` (and `code + 10`, and `code + 20` if `threeD`), if the next group is its X.
    mutating func point2(_ code: Int) -> DwgPoint2? {
        guard let x = double(code) else { return nil }
        return DwgPoint2(x: x, y: double(code + 10) ?? 0)
    }

    mutating func point3(_ code: Int) -> DwgPoint3? {
        guard let x = double(code) else { return nil }
        let y = double(code + 10) ?? 0
        return DwgPoint3(x: x, y: y, z: double(code + 20) ?? 0)
    }

    /// Moves to the next group with `code`, from here, passing others; false if there's none.
    mutating func seek(_ code: Int) -> Bool {
        while !isAtEnd {
            if groups[index].code == code { return true }
            index += 1
        }
        return false
    }

    mutating func skip() { index += 1 }
}
