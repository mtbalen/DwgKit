import Foundation

/// A DWG's version, from the six bytes it starts with.
public enum DwgVersion: String, CaseIterable, Comparable, Sendable {
    case r13 = "AC1012"
    case r14 = "AC1014"
    case r2000 = "AC1015"
    case r2004 = "AC1018"
    case r2007 = "AC1021"
    case r2010 = "AC1024"
    case r2013 = "AC1027"
    case r2018 = "AC1032"

    /// The AutoCAD releases that save it.
    public var releases: String {
        switch self {
        case .r13: "R13"
        case .r14: "R14"
        case .r2000: "2000–2002"
        case .r2004: "2004–2006"
        case .r2007: "2007–2009"
        case .r2010: "2010–2012"
        case .r2013: "2013–2017"
        case .r2018: "2018 onwards"
        }
    }

    /// Its order: an earlier version is less.
    var order: Int { Self.allCases.firstIndex(of: self)! }

    public static func < (a: Self, b: Self) -> Bool { a.order < b.order }
}

/// What a file holds, by its first bytes.
public enum DrawingFormat: Equatable, Sendable {
    case dwg(DwgVersion)
    case dxf(binary: Bool)

    static let binaryDxfSentinel = Array("AutoCAD Binary DXF\r\n".utf8) + [0x1A, 0x00]

    /// What the bytes are, or why they're not a drawing DwgKit reads.
    public static func detect(_ data: Data) throws -> DrawingFormat {
        try detect(Array(data.prefix(4096)))
    }

    /// What the file is, reading only its first few kilobytes.
    public static func detect(contentsOf url: URL) throws -> DrawingFormat {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try detect(Array(handle.readData(ofLength: 4096)))
    }

    static func detect(_ head: [UInt8]) throws -> DrawingFormat {
        if head.isEmpty { throw DwgError.empty }
        if head.starts(with: binaryDxfSentinel) { return .dxf(binary: true) }
        if head.count >= 6, head[0] == UInt8(ascii: "A"), head[1] == UInt8(ascii: "C") {
            let magic = String(decoding: head[0..<6], as: UTF8.self)
            if let version = DwgVersion(rawValue: magic) { return .dwg(version) }
            // AC1001…AC1009 (R2.5–R12), AC1.2 and the like (older still), or one not yet made.
            if magic.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }) {
                throw DwgError.unsupportedVersion(magic)
            }
        }
        if isTextDxf(head) { return .dxf(binary: false) }
        throw DwgError.notDrawing
    }

    /// A text DXF starts with group code 0 and SECTION, or a 999 comment, after any byte order mark and spaces.
    static func isTextDxf(_ head: [UInt8]) -> Bool {
        var bytes = head[...]
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        let lines = String(decoding: bytes, as: UTF8.self)
            .split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = lines.firstIndex(where: { !$0.isEmpty }) else { return false }
        if lines[first] == "999" { return true }
        return lines[first] == "0" && lines.count > first + 1 && lines[first + 1] == "SECTION"
    }
}
