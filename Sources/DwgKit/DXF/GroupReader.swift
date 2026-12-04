import Foundation

/// The kind of value a DXF group code has, as Autodesk's DXF reference (and ACadSharp) give them.
enum DxfValueType {
    case string, double, int16, int32, int64, bool, bytes

    init(code: Int) {
        switch code {
        case 10...59, 110...149, 210...239, 460...469, 1010...1059: self = .double
        case 60...79, 170...179, 270...289, 370...389, 400...409, 1060...1070: self = .int16
        case 90...99, 420...429, 440...459, 1071: self = .int32
        case 160...169: self = .int64
        case 290...299: self = .bool
        case 310...319, 1004: self = .bytes
        default: self = .string
        }
    }
}

/// Reads a DXF's groups one after another, from text or binary DXF.
///
/// Text in a DXF before R2007 is in the drawing's codepage ($DWGCODEPAGE), and from R2007 in UTF-8; `encoding` is
/// set by the reader once the header says which. Characters a codepage lacks are written `\U+XXXX`; `DxfRecord` reads
/// them as themselves, but in MTEXT, where they're kept with its other codes.
struct DxfGroupReader {
    let bytes: [UInt8]
    let isBinary: Bool
    /// Binary DXF before R13 writes group codes in one byte (255 then two for larger ones); later in two.
    var hasShortCodes = false
    var offset: Int
    var encoding: String.Encoding = .utf8
    /// The line number of the group code just read (text DXF), for warnings.
    var line = 0
    private var peeked: DwgGroup?

    init(_ bytes: [UInt8]) throws {
        self.bytes = bytes
        if bytes.starts(with: DrawingFormat.binaryDxfSentinel) {
            isBinary = true
            offset = DrawingFormat.binaryDxfSentinel.count
            // The first group is 0 SECTION: a one-byte code is followed at once by "S".
            hasShortCodes = offset + 1 < bytes.count && bytes[offset] == 0 && bytes[offset + 1] == UInt8(ascii: "S")
        } else {
            isBinary = false
            offset = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        }
    }

    /// The next group without moving past it.
    mutating func peek() throws -> DwgGroup? {
        if peeked == nil { peeked = try read() }
        return peeked
    }

    /// The next group, or nil at the end of the file.
    mutating func next() throws -> DwgGroup? {
        if let group = peeked {
            peeked = nil
            return group
        }
        return try read()
    }

    private mutating func read() throws -> DwgGroup? {
        isBinary ? try readBinary() : try readText()
    }

    // MARK: Text

    /// The next line's bytes, without its line ending, or nil at the end.
    private mutating func nextLine() -> ArraySlice<UInt8>? {
        guard offset < bytes.count else { return nil }
        let start = offset
        var end = start
        while end < bytes.count, bytes[end] != 0x0A { end += 1 }
        offset = min(bytes.count, end + 1)
        line += 1
        var lineEnd = end
        if lineEnd > start, bytes[lineEnd - 1] == 0x0D { lineEnd -= 1 }
        return bytes[start..<lineEnd]
    }

    private mutating func readText() throws -> DwgGroup? {
        // Blank lines between groups are passed over, as AutoCAD does at the end of a file.
        var codeLine: ArraySlice<UInt8>
        repeat {
            guard let next = nextLine() else { return nil }
            codeLine = next
        } while codeLine.allSatisfy { $0 == 0x20 || $0 == 0x09 } && offset < bytes.count
        guard let code = Self.integer(codeLine) else {
            if codeLine.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x00 || $0 == 0x1A }) { return nil }
            throw DwgError.invalid("DXF group code \"\(String(decoding: codeLine.prefix(20), as: UTF8.self))\" at line \(line)")
        }
        guard let valueLine = nextLine() else { throw DwgError.truncated }
        return DwgGroup(code, textValue(valueLine, code: code))
    }

    private func textValue(_ raw: ArraySlice<UInt8>, code: Int) -> DwgValue {
        switch DxfValueType(code: code) {
        case .string:
            let text = decode(raw)
            return .string(raw.contains(0x5E) ? Self.caretDecoded(text) : text)
        case .double:
            if let value = Self.double(raw) { return .double(value) }
        case .int16, .int32, .int64:
            if let value = Self.integer(raw) { return .integer(Int64(value)) }
            // Some writers put a double where an integer goes.
            if let value = Self.double(raw), value.rounded() == value, abs(value) < 9e18 { return .integer(Int64(value)) }
        case .bool:
            if let value = Self.integer(raw) { return .bool(value != 0) }
        case .bytes:
            if let value = Self.hex(raw) { return .bytes(value) }
        }
        // What doesn't read as its type is kept as text, so it's seen for what it is.
        return .string(decode(raw))
    }

    static func integer(_ raw: ArraySlice<UInt8>) -> Int? {
        var index = raw.startIndex
        while index < raw.endIndex, raw[index] == 0x20 || raw[index] == 0x09 { index += 1 }
        var negative = false
        if index < raw.endIndex, raw[index] == UInt8(ascii: "-") || raw[index] == UInt8(ascii: "+") {
            negative = raw[index] == UInt8(ascii: "-")
            index += 1
        }
        var value = 0
        var digits = 0
        while index < raw.endIndex, raw[index] >= 0x30, raw[index] <= 0x39 {
            let (product, overflow) = value.multipliedReportingOverflow(by: 10)
            guard !overflow else { return nil }
            value = product + Int(raw[index] - 0x30)
            digits += 1
            index += 1
        }
        while index < raw.endIndex, raw[index] == 0x20 || raw[index] == 0x09 { index += 1 }
        guard digits > 0, index == raw.endIndex else { return nil }
        return negative ? -value : value
    }

    static func double(_ raw: ArraySlice<UInt8>) -> Double? {
        let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        if let value = Double(text) { return value }
        // A comma for the point, as some writers in some regions put.
        return Double(text.replacingOccurrences(of: ",", with: "."))
    }

    static func hex(_ raw: ArraySlice<UInt8>) -> [UInt8]? {
        let digits = raw.filter { $0 != 0x20 && $0 != 0x09 }
        guard digits.count % 2 == 0 else { return nil }
        var result = [UInt8]()
        result.reserveCapacity(digits.count / 2)
        var high: UInt8 = 0
        for (index, byte) in digits.enumerated() {
            let value: UInt8
            switch byte {
            case 0x30...0x39: value = byte - 0x30
            case 0x41...0x46: value = byte - 0x41 + 10
            case 0x61...0x66: value = byte - 0x61 + 10
            default: return nil
            }
            if index % 2 == 0 { high = value } else { result.append(high << 4 | value) }
        }
        return result
    }

    // MARK: Binary

    private mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, offset + count <= bytes.count else { throw DwgError.truncated }
        defer { offset += count }
        return bytes[offset..<offset + count]
    }

    private mutating func littleEndian(_ count: Int) throws -> UInt64 {
        var value: UInt64 = 0
        for (index, byte) in try take(count).enumerated() { value |= UInt64(byte) << UInt64(8 * index) }
        return value
    }

    private mutating func readBinary() throws -> DwgGroup? {
        guard offset < bytes.count else { return nil }
        var code: Int
        if hasShortCodes {
            code = Int(try take(1).first!)
            if code == 255 { code = Int(Int16(bitPattern: UInt16(try littleEndian(2)))) }
        } else {
            code = Int(Int16(bitPattern: UInt16(try littleEndian(2))))
        }
        let value: DwgValue
        switch DxfValueType(code: code) {
        case .string:
            guard let end = bytes[offset...].firstIndex(of: 0) else { throw DwgError.truncated }
            let raw = bytes[offset..<end]
            offset = end + 1
            value = .string(decode(raw))
        case .double:
            value = .double(Double(bitPattern: try littleEndian(8)))
        case .int16:
            // R12's binary DXF wrote 70 to 78 in two bytes too; 280 to 289 in one there.
            if hasShortCodes, (280...289).contains(code) {
                value = .integer(Int64(Int8(bitPattern: try take(1).first!)))
            } else {
                value = .integer(Int64(Int16(bitPattern: UInt16(try littleEndian(2)))))
            }
        case .int32:
            value = .integer(Int64(Int32(bitPattern: UInt32(try littleEndian(4)))))
        case .int64:
            value = .integer(Int64(bitPattern: try littleEndian(8)))
        case .bool:
            value = .bool(try take(1).first! != 0)
        case .bytes:
            let count = Int(try take(1).first!)
            value = .bytes(Array(try take(count)))
        }
        return DwgGroup(code, value)
    }

    // MARK: Text encoding

    func decode(_ raw: ArraySlice<UInt8>) -> String {
        let text: String
        if encoding == .utf8 {
            // UTF-8 that isn't (an older file with no codepage in its header) is read as Windows-1252.
            text = String(bytes: raw, encoding: .utf8) ?? String(bytes: raw, encoding: .windowsCP1252) ?? ""
        } else {
            text = String(bytes: raw, encoding: encoding) ?? String(decoding: raw, as: UTF8.self)
        }
        return text
    }

    /// Text DXF's control characters, as AutoCAD writes them: `^` and the character 64 past (`^J` a line feed, `^I`
    /// a tab, `^@` a NUL), and `^ ` a caret.
    static func caretDecoded(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar?
        while let scalar = pending ?? scalars.next() {
            pending = nil
            guard scalar == "^", let next = scalars.next() else {
                result.append(scalar)
                continue
            }
            if next == " " {
                result.append("^")
            } else if (0x40...0x5F).contains(next.value) {
                result.append(Unicode.Scalar(next.value - 0x40)!)
            } else {
                result.append(scalar)
                pending = next
            }
        }
        return String(result)
    }

    /// `\U+XXXX` (as AutoCAD writes a character the codepage lacks, in a DXF and in a DWG's text) as the character it
    /// names, unless its backslash is itself escaped (`\\U+0041`, in MTEXT).
    static func unescape(_ text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        var result = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "\\", index + 1 < scalars.count, scalars[index + 1] == "\\" {
                result.append(scalar)
                result.append(scalars[index + 1])
                index += 2
                continue
            }
            if scalar == "\\", index + 7 <= scalars.count,
               scalars[index + 1] == "U" || scalars[index + 1] == "u", scalars[index + 2] == "+",
               let value = UInt32(String(String.UnicodeScalarView(scalars[index + 3..<index + 7])), radix: 16),
               let decoded = Unicode.Scalar(value) {
                result.append(decoded)
                index += 7
                continue
            }
            result.append(scalar)
            index += 1
        }
        scalars.removeAll()
        return String(result)
    }

    /// The encoding a $DWGCODEPAGE names: ANSI_1252, ANSI_932, DOS850, ...
    static func encoding(codepage: String) -> String.Encoding? {
        let digits = codepage.drop { !$0.isNumber }
        guard let number = UInt32(digits) else { return nil }
        let cf = CFStringConvertWindowsCodepageToEncoding(number)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }
}
