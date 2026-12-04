import Foundation

/// The summary info section (AcDb:SummaryInfo, 2004 and later): eight strings, the time spent editing, when it was
/// made and changed, and the drawing's own fields. As ACadSharp's DwgSummaryInfoReader (see NOTICE.md). Its strings
/// are a 16-bit length and the drawing's codepage in 2004, a length in characters and UTF-16 from 2010.
enum DwgSummaryReader {
    static func read(_ bytes: [UInt8], version: DwgVersion, encoding: String.Encoding) throws -> DwgSummary {
        var position = 0
        func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, position + count <= bytes.count else { throw DwgError.truncated }
            defer { position += count }
            return bytes[position..<(position + count)]
        }
        func short() throws -> Int { let b = try take(2); return Int(b[b.startIndex]) | Int(b[b.startIndex + 1]) << 8 }
        func long() throws -> Int {
            let b = try take(4)
            return Int(Int32(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[b.startIndex + $1]) << (8 * $1) }))
        }
        func string() throws -> String {
            let length = try short()
            guard length > 0 else { return "" }
            let text: String
            if version >= .r2007 {
                let raw = try take(2 * length)
                let units = stride(from: raw.startIndex, to: raw.endIndex, by: 2).map {
                    UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8
                }
                text = String(decoding: units, as: UTF16.self)
            } else {
                let raw = try take(length)
                text = String(bytes: raw, encoding: encoding) ?? String(decoding: raw, as: UTF8.self)
            }
            return text.replacingOccurrences(of: "\0", with: "")
        }
        var summary = DwgSummary()
        summary.title = try string()
        summary.subject = try string()
        summary.author = try string()
        summary.keywords = try string()
        summary.comments = try string()
        summary.lastSavedBy = try string()
        summary.revisionNumber = try string()
        summary.hyperlinkBase = try string()
        _ = try take(8)
        summary.created = DwgSummary.date(julianDay: try long(), milliseconds: try long())
        summary.modified = DwgSummary.date(julianDay: try long(), milliseconds: try long())
        let count = try short()
        for _ in 0..<count {
            let name = try string()
            summary.properties.append((name, try string()))
        }
        return summary
    }
}

/// The AppInfo section, 2010 and later: what last saved the drawing. As ACadSharp's DwgAppInfoReader reads it, but
/// for the count: a long, the section's name, the number of entries (3: the version, the comment and the product;
/// some files have 2, without the version), and each after 16 bytes of checksum. Strings are a 16-bit length in
/// characters (with its ending 0) and UTF-16. Which entry is which is told from what it says.
enum DwgAppInfoReader {
    static func read(_ bytes: [UInt8]) throws -> DwgApplicationInfo {
        var position = 0
        func skip(_ count: Int) throws {
            guard position + count <= bytes.count else { throw DwgError.truncated }
            position += count
        }
        func long() throws -> Int {
            guard position + 4 <= bytes.count else { throw DwgError.truncated }
            defer { position += 4 }
            return (0..<4).reduce(0) { $0 | Int(bytes[position + $1]) << (8 * $1) }
        }
        func string() throws -> String {
            guard position + 2 <= bytes.count else { throw DwgError.truncated }
            let length = Int(bytes[position]) | Int(bytes[position + 1]) << 8
            position += 2
            guard position + 2 * length <= bytes.count else { throw DwgError.truncated }
            let units = (0..<length).map { UInt16(bytes[position + 2 * $0]) | UInt16(bytes[position + 2 * $0 + 1]) << 8 }
            position += 2 * length
            return String(decoding: units, as: UTF16.self).replacingOccurrences(of: "\0", with: "")
        }
        var info = DwgApplicationInfo()
        try skip(4)
        _ = try string()
        let count = try long()
        guard (0...16).contains(count) else { throw DwgError.invalid("app info of \(count) entries") }
        for _ in 0..<count {
            try skip(16)
            let value = try string()
            if value.contains("ProductInformation") {
                info.product = value
            } else if value.range(of: #"^[0-9]+(\.[0-9]+)+$"#, options: .regularExpression) != nil {
                info.version = value
            } else if !value.isEmpty {
                info.comment = value
            }
        }
        return info
    }
}
