import Foundation

/// DWG 2007's (AC1021's) own layout: a file header coded Reed-Solomon fashion (its bytes interleaved over blocks),
/// compressed by 2007's own LZ77 variant, giving where a page map and a section map are; the maps list pages, each
/// section's pages are interleaved too where the section says so, and compressed. Ported from ACadSharp's
/// readFileHeaderAC21, getSectionBuffer21 and DwgLZ77AC21Decompressor (MIT; see NOTICE.md).
struct DwgR2007Layout {
    struct Page { var offset: Int; var size: Int }
    struct SectionPage {
        var offset: Int
        var number: Int
        var compressedSize: Int
        var decompressedSize: Int
    }
    struct Section {
        var name: String
        var encoding: Int
        var pages: [SectionPage]
    }

    /// Pages by their numbers: where they are, from 0x480, and how big.
    var pages: [Int: Page] = [:]
    var sections: [String: Section] = [:]

    /// Pages' addresses count from here.
    static let base = 0x480

    init(_ bytes: [UInt8]) throws {
        // The file header: 0x400 bytes from 0x80, interleaved over 3 blocks of 239.
        guard bytes.count >= 0x480 else { throw DwgError.invalid("2007 file header cut short") }
        let header = Self.deinterleave(Array(bytes[0x80..<0x480]), factor: 3, block: 239, count: 3 * 239)
        let compressedLength = Int(Int32(bitPattern: UInt32(Self.u32(header, 24))))
        guard compressedLength > 0, 32 + compressedLength <= header.count else {
            throw DwgError.invalid("2007 file header: \(compressedLength) bytes compressed")
        }
        let meta = try DwgR2007Decompressor.decompress(header, start: 32, length: compressedLength, size: 0x110)
        func field(_ offset: Int) -> Int { Self.u64(meta, offset) }
        let pagesMapOffset = field(0x38), pagesMapCompressed = field(0x50), pagesMapSize = field(0x58)
        let pagesMapFactor = field(0x18)
        let sectionsMapId = field(0xC0), sectionsMapCompressed = field(0xB0), sectionsMapSize = field(0xC8)
        let sectionsMapFactor = field(0xD8)

        // The page map: each page's size and number, one after another.
        let pageMap = try Self.systemPage(bytes, offset: pagesMapOffset, compressed: pagesMapCompressed,
                                          size: pagesMapSize, factor: pagesMapFactor, block: 0xEF)
        var offset = 0, i = 0
        while i + 16 <= pageMap.count {
            let size = Self.s64(pageMap, i), number = abs(Self.s64(pageMap, i + 8))
            guard size >= 0, size < 1 << 40 else { throw DwgError.invalid("2007 page of \(size) bytes") }
            pages[number] = Page(offset: offset, size: size)
            offset += size
            i += 16
        }
        guard let sectionsPage = pages[sectionsMapId] else { throw DwgError.invalid("2007: no section map page") }
        // The section map: each section, its name and its pages.
        let sectionMap = try Self.systemPage(bytes, offset: sectionsPage.offset, compressed: sectionsMapCompressed,
                                             size: sectionsMapSize, factor: sectionsMapFactor, block: 239)
        i = 0
        while i + 64 <= sectionMap.count {
            let nameLength = Self.s64(sectionMap, i + 0x20)
            let encoding = Self.s64(sectionMap, i + 0x30)
            let pageCount = Self.s64(sectionMap, i + 0x38)
            i += 64
            guard nameLength >= 0, nameLength <= 512, pageCount >= 0, pageCount < 1 << 20,
                  i + nameLength + pageCount * 56 <= sectionMap.count else {
                throw DwgError.invalid("2007 section map damaged")
            }
            let name = String(decoding: stride(from: i, to: i + nameLength - 1, by: 2).map {
                UInt16(sectionMap[$0]) | UInt16(sectionMap[$0 + 1]) << 8
            }, as: UTF16.self).replacingOccurrences(of: "\0", with: "")
            i += nameLength
            var list: [SectionPage] = []
            for _ in 0..<pageCount {
                list.append(SectionPage(offset: Self.s64(sectionMap, i), number: Self.s64(sectionMap, i + 16),
                                        compressedSize: Self.s64(sectionMap, i + 32),
                                        decompressedSize: Self.s64(sectionMap, i + 24)))
                i += 56
            }
            if nameLength > 0 { sections[name] = Section(name: name, encoding: encoding, pages: list) }
        }
    }

    /// A section's bytes: its pages, de-interleaved and decompressed, gaps (pages of zeros, not kept) as zeros.
    func section(_ name: String, in bytes: [UInt8]) throws -> [UInt8]? {
        guard let section = sections[name] else { return nil }
        var result: [UInt8] = []
        for page in section.pages {
            // A section is at most a gigabyte as it reads, gaps and all: a damaged map's sizes would otherwise ask
            // for more memory than there is, and the allocation aborts the process rather than throwing.
            guard page.offset >= 0, page.decompressedSize >= 0, page.decompressedSize < 1 << 30,
                  page.compressedSize >= 0, page.offset + page.decompressedSize <= 1 << 30 else {
                throw DwgError.invalid("2007 page damaged")
            }
            guard let located = pages[page.number] else { throw DwgError.invalid("2007: no page \(page.number)") }
            let start = Self.base + located.offset
            guard located.size >= 0, start + located.size <= bytes.count else { return nil }
            // Its compressed bytes are within the page as stored, so de-interleaving them takes no more than that.
            guard page.compressedSize <= located.size else { throw DwgError.invalid("2007 page damaged") }
            if result.count < page.offset { result += [UInt8](repeating: 0, count: page.offset - result.count) }
            var data = Array(bytes[start..<(start + located.size)])
            if section.encoding == 4 {
                let aligned = (page.compressedSize + 7) & ~7
                let factor = (aligned + 250) / 251
                data = Self.deinterleave(data, factor: factor, block: 251, count: factor * 251)
            }
            if page.compressedSize != page.decompressedSize {
                data = try DwgR2007Decompressor.decompress(data, start: 0, length: page.compressedSize,
                                                           size: page.decompressedSize)
            }
            guard data.count >= page.decompressedSize else { throw DwgError.invalid("2007 page cut short") }
            result.replaceSubrange(page.offset..<min(result.count, page.offset + page.decompressedSize),
                                   with: data[0..<page.decompressedSize])
        }
        return result
    }

    /// A map's page: at an offset from 0x480, interleaved over blocks, compressed.
    static func systemPage(_ bytes: [UInt8], offset: Int, compressed: Int, size: Int, factor: Int,
                           block: Int) throws -> [UInt8] {
        guard compressed > 0, compressed < 1 << 28, size > 0, size < 1 << 28, factor > 0, factor < 1 << 16,
              offset >= 0 else { throw DwgError.invalid("2007 map damaged") }
        let total = ((compressed + 7) & ~7) * factor
        let blocks = (total + block - 1) / block
        let length = blocks * 255
        let start = base + offset
        guard start + length <= bytes.count || start + total <= bytes.count else {
            throw DwgError.invalid("2007 map past the end of the file")
        }
        let raw = Array(bytes[start..<min(bytes.count, start + length)])
        let data = deinterleave(raw, factor: blocks, block: block, count: total)
        return try DwgR2007Decompressor.decompress(data, start: 0, length: compressed, size: size)
    }

    /// Reed-Solomon coded bytes, interleaved: the i-th byte of block k at k + i × factor. Their check bytes aren't
    /// used: the data is taken as it is.
    static func deinterleave(_ encoded: [UInt8], factor: Int, block: Int, count: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: max(count, 0))
        var index = 0, remaining = out.count
        for k in 0..<factor where k < encoded.count {
            let size = min(remaining, block)
            remaining -= size
            var c = k
            for _ in 0..<size {
                if c < encoded.count { out[index] = encoded[c] }
                index += 1
                c += factor
            }
        }
        return out
    }

    static func u32(_ b: [UInt8], _ i: Int) -> Int {
        guard i + 4 <= b.count else { return 0 }
        return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
    }

    static func u64(_ b: [UInt8], _ i: Int) -> Int { s64(b, i) }

    static func s64(_ b: [UInt8], _ i: Int) -> Int {
        guard i + 8 <= b.count else { return 0 }
        var v: UInt64 = 0
        for k in 0..<8 { v |= UInt64(b[i + k]) << (8 * UInt64(k)) }
        return Int(bitPattern: UInt(v))
    }
}

/// 2007's LZ77 variant: literal runs copied with their bytes reordered in blocks, and back references.
enum DwgR2007Decompressor {
    /// For a literal run of n bytes (1 to 31), which source byte each output byte is; and for 32.
    static let orders: [[Int]] = {
        var tables: [[Int]] = [[]]
        for n in 1...32 { tables.append(order(n)) }
        return tables
    }()

    /// The order ACadSharp's copy functions give: built by running them on the indices.
    static func order(_ n: Int) -> [Int] {
        var dst = [Int](repeating: -1, count: n)
        func c1(_ s: Int, _ d: Int) { dst[d] = s }
        func c2(_ s: Int, _ d: Int) { dst[d] = s + 1; dst[d + 1] = s }
        func c3(_ s: Int, _ d: Int) { dst[d] = s + 2; dst[d + 1] = s + 1; dst[d + 2] = s }
        func c4(_ s: Int, _ d: Int) { for k in 0..<4 { dst[d + k] = s + k } }
        func c8(_ s: Int, _ d: Int) { c4(s, d); c4(s + 4, d + 4) }
        func c16(_ s: Int, _ d: Int) { c8(s + 8, d); c8(s, d + 8) }
        switch n {
        case 1: c1(0, 0)
        case 2: c2(0, 0)
        case 3: c3(0, 0)
        case 4: c4(0, 0)
        case 5: c1(4, 0); c4(0, 1)
        case 6: c1(5, 0); c4(1, 1); c1(0, 5)
        case 7: c2(5, 0); c4(1, 2); c1(0, 6)
        case 8: c8(0, 0)
        case 9: c1(8, 0); c8(0, 1)
        case 10: c1(9, 0); c8(1, 1); c1(0, 9)
        case 11: c2(9, 0); c8(1, 2); c1(0, 10)
        case 12: c4(8, 0); c8(0, 4)
        case 13: c1(12, 0); c4(8, 1); c8(0, 5)
        case 14: c1(13, 0); c4(9, 1); c8(1, 5); c1(0, 13)
        case 15: c2(13, 0); c4(9, 2); c8(1, 6); c1(0, 14)
        case 16: c16(0, 0)
        case 17: c8(9, 0); c1(8, 8); c8(0, 9)
        case 18: c1(17, 0); c16(1, 1); c1(0, 17)
        case 19: c3(16, 0); c16(0, 3)
        case 20: c4(16, 0); c8(8, 4); c8(0, 12)
        case 21: c1(20, 0); c4(16, 1); c8(8, 5); c8(0, 13)
        case 22: c2(20, 0); c4(16, 2); c8(8, 6); c8(0, 14)
        case 23: c3(20, 0); c4(16, 3); c8(8, 7); c8(0, 15)
        case 24: c8(16, 0); c16(0, 8)
        case 25: c8(17, 0); c1(16, 8); c16(0, 9)
        case 26: c1(25, 0); c8(17, 1); c1(16, 9); c16(0, 10)
        case 27: c2(25, 0); c8(17, 2); c1(16, 10); c16(0, 11)
        case 28: c4(24, 0); c8(16, 4); c8(8, 12); c8(0, 20)
        case 29: c1(28, 0); c4(24, 1); c8(16, 5); c8(8, 13); c8(0, 21)
        case 30: c2(28, 0); c4(24, 2); c8(16, 6); c8(8, 14); c8(0, 22)
        case 31: c1(30, 0); c4(26, 1); c8(18, 5); c8(10, 13); c8(2, 21); c2(0, 29)
        default:
            // A whole block of 32.
            c4(24, 0); c4(28, 4); c4(16, 8); c4(20, 12); c4(8, 16); c4(12, 20); c4(0, 24); c4(4, 28)
        }
        return dst
    }

    struct State {
        let src: [UInt8]
        var index: Int
        let end: Int
        var opcode = 0
        var length = 0
        var offset = 0

        mutating func byte() throws -> Int {
            guard index < src.count else { throw DwgError.invalid("2007 compressed data cut short") }
            defer { index += 1 }
            return Int(src[index])
        }
    }

    static func decompress(_ src: [UInt8], start: Int, length: Int, size: Int) throws -> [UInt8] {
        guard start >= 0, length >= 0, start + length <= src.count, size >= 0 else {
            throw DwgError.invalid("2007 compressed data past its page")
        }
        var out = [UInt8](repeating: 0, count: size)
        var s = State(src: src, index: start, end: start + length)
        var dest = 0
        guard length > 0 else { return out }
        s.opcode = try s.byte()
        guard s.index < s.end else { return out }
        if s.opcode & 0xF0 == 0x20 {
            s.index += 3
            guard s.index - 1 < src.count else { throw DwgError.invalid("2007 compressed data cut short") }
            s.length = Int(src[s.index - 1]) & 7
        }
        while s.index < s.end {
            // Literal bytes.
            if s.length == 0 { try literalLength(&s) }
            try copyLiteral(&s, into: &out, at: &dest)
            guard s.index < s.end else { break }
            // Back references.
            s.length = 0
            s.opcode = try s.byte()
            try instructions(&s)
            while true {
                guard s.offset <= dest, s.offset > 0 || s.length == 0, dest + s.length <= out.count else {
                    throw DwgError.invalid("2007 back reference outside its data")
                }
                var from = dest - s.offset
                for _ in 0..<s.length { out[dest] = out[from]; dest += 1; from += 1 }
                s.length = s.opcode & 7
                if s.length != 0 || s.index >= s.end { break }
                s.opcode = try s.byte()
                if s.opcode >> 4 == 0 { break }
                if s.opcode >> 4 == 15 { s.opcode &= 15 }
                try instructions(&s)
            }
        }
        return out
    }

    static func literalLength(_ s: inout State) throws {
        s.length = s.opcode + 8
        if s.length == 0x17 {
            var n = try s.byte()
            s.length += n
            if n == 0xFF {
                repeat {
                    n = try s.byte()
                    n |= try s.byte() << 8
                    s.length += n
                } while n == 0xFFFF
            }
        }
    }

    static func copyLiteral(_ s: inout State, into out: inout [UInt8], at dest: inout Int) throws {
        var n = s.length
        guard s.index + n <= s.src.count, dest + n <= out.count else {
            throw DwgError.invalid("2007 literal run outside its data")
        }
        while n >= 32 {
            for (k, from) in orders[32].enumerated() { out[dest + k] = s.src[s.index + from] }
            s.index += 32
            dest += 32
            n -= 32
        }
        if n > 0 {
            for (k, from) in orders[n].enumerated() { out[dest + k] = s.src[s.index + from] }
            s.index += n
            dest += n
        }
    }

    static func instructions(_ s: inout State) throws {
        switch s.opcode >> 4 {
        case 0:
            s.length = (s.opcode & 0xF) + 0x13
            s.offset = try s.byte()
            s.opcode = try s.byte()
            s.length += (s.opcode >> 3) & 0x10
            s.offset += ((s.opcode & 0x78) << 5) + 1
        case 1:
            s.length = (s.opcode & 0xF) + 3
            s.offset = try s.byte()
            s.opcode = try s.byte()
            s.offset += ((s.opcode & 0xF8) << 5) + 1
        case 2:
            s.offset = try s.byte()
            s.offset |= (try s.byte() << 8) & 0xFF00
            s.length = s.opcode & 7
            if s.opcode & 8 == 0 {
                s.opcode = try s.byte()
                s.length += s.opcode & 0xF8
            } else {
                s.offset += 1
                s.length += try s.byte() << 3
                s.opcode = try s.byte()
                s.length += ((s.opcode & 0xF8) << 8) + 0x100
            }
        default:
            s.length = s.opcode >> 4
            s.offset = s.opcode & 15
            s.opcode = try s.byte()
            s.offset += ((s.opcode & 0xF8) << 1) + 1
        }
    }
}
