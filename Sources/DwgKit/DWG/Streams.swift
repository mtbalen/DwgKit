import Foundation

/// The streams an object (or the header) is read from: its data, its text, and its handles. Before R2007 text is in
/// the data, and before R2000 handles are too, so the three are one reader; from R2000 handles are a second, at the
/// end of the object; from R2007 text is a third, found from the end of the data. As ACadSharp reads them (its
/// DwgMergedReader).
struct DwgStreams {
    var main: DwgBitReader
    var textReader: DwgBitReader?
    var handleReader: DwgBitReader?
    /// The drawing's codepage, for text before R2007.
    var encoding: String.Encoding

    init(_ main: DwgBitReader, encoding: String.Encoding) {
        self.main = main
        self.encoding = encoding
    }

    var version: DwgVersion { main.version }

    /// T or TU, from the text stream where there is one.
    mutating func text() throws -> String {
        if textReader != nil { return try textReader!.text(encoding: encoding) }
        return try main.text(encoding: encoding)
    }

    /// A handle reference, from the handle stream where there is one, resolved against `reference` (the object's
    /// own handle, for references relative to it).
    mutating func handle(relativeTo reference: UInt64 = 0) throws -> UInt64 {
        let value: DwgHandleReference
        if handleReader != nil { value = try handleReader!.handle() } else { value = try main.handle() }
        return value.resolved(relativeTo: reference)
    }

    /// CMC, its names from the text stream.
    mutating func cmColor() throws -> DwgColor {
        guard version >= .r2004 else { return DwgColor(index: try main.bitShort()) }
        // An index for a true colour, where one's given: AutoCAD writes 0, so it's worked out (its nearest).
        let nearest = try main.bitShort()
        let value = UInt32(bitPattern: try main.bitLong())
        var color: DwgColor
        if value == 0xC000_0000 { color = .byLayer }
        else if value >> 24 == 0xC8 { color = .byBlock }
        else if value & 0x0100_0000 != 0 { color = DwgColor(index: Int16(value & 0xFF)) }
        else {
            let rgb = value & 0xFF_FFFF
            color = DwgColor(index: nearest > 0 && nearest < 256 ? nearest : DwgColor.nearestIndex(to: rgb), rgb: rgb)
        }
        let names = try main.rawByte()
        var name: String?, book: String?
        if names & 1 != 0 { name = try text() }
        if names & 2 != 0 { book = try text() }
        if let name, !name.isEmpty { color.name = book.map { "\($0)$\(name)" } ?? name }
        return color
    }

    /// Where an R2007+ object's (or section's) text starts, from the bit before its handles (`endBit`): a flag, and
    /// if it's set, the text's size in bits in the 16 bits (or 32) before it. Nil where it has no text.
    static func textStart(in reader: DwgBitReader, endBit: Int) throws -> Int? {
        var reader = reader
        try reader.seek(bit: endBit)
        guard try reader.bit() else { return nil }
        var length = endBit - 16
        try reader.seek(bit: length)
        var size = Int(try reader.rawUShort())
        if size & 0x8000 != 0 {
            length -= 16
            try reader.seek(bit: length)
            size &= 0x7FFF
            size += Int(try reader.rawUShort()) << 15
        }
        guard size <= length else { throw DwgError.invalid("text stream of \(size) bits before bit \(length)") }
        return length - size
    }
}
