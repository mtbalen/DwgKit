import Foundation

/// The compression of 2004 and later's pages: an LZ77 of literal runs and copies back from what's been written. As
/// ACadSharp's DwgLZ77AC18Decompressor (see NOTICE.md). Reads `input` from `start` up to `end`, appending to `output`
/// until the end marker (0x11) or `limit` bytes have been written.
struct DwgDecompressor {
    let input: [UInt8]
    var position: Int
    let end: Int

    init(_ input: [UInt8], start: Int, end: Int) {
        self.input = input
        self.position = start
        self.end = min(end, input.count)
    }

    mutating func byte() throws -> Int {
        guard position < end else { throw DwgError.truncated }
        defer { position += 1 }
        return Int(input[position])
    }

    /// A count whose low bits are `mask`: where they're 0, more follow (0 adds 255, anything else ends it).
    mutating func longCount(_ opcode: Int, mask: Int) throws -> Int {
        var count = opcode & mask
        if count == 0 {
            var last = try byte()
            while last == 0 {
                count += 0xFF
                last = try byte()
            }
            count += last + mask
        }
        return count
    }

    mutating func literal(_ count: Int, into output: inout [UInt8]) throws -> Int {
        guard count >= 0, position + count <= end else { throw DwgError.truncated }
        output.append(contentsOf: input[position..<position + count])
        position += count
        return try byte()
    }

    mutating func decompress(into output: inout [UInt8], limit: Int) throws {
        let base = output.count
        var opcode = try byte()
        if opcode > 0x11 { opcode = try literal(opcode - 17, into: &output) }
        if opcode & 0xF0 == 0 { opcode = try literal(longCount(opcode, mask: 0x0F) + 3, into: &output) }
        while opcode != 0x11 {
            guard output.count - base <= limit else { throw DwgError.invalid("a page decompresses past its size") }
            var offset = 0, count = 0
            if opcode < 0x10 || opcode >= 0x40 {
                count = (opcode >> 4) - 1
                let next = try byte()
                offset = ((opcode >> 2) & 3 | next << 2) + 1
            } else if opcode < 0x20 {
                count = try longCount(opcode, mask: 0x07) + 2
                offset = (opcode & 8) << 11
                let first = try byte()
                offset |= first >> 2
                offset |= try byte() << 6
                offset += 0x4000
                opcode = first
            } else {
                count = try longCount(opcode, mask: 0x1F) + 2
                let first = try byte()
                offset = first >> 2
                offset |= try byte() << 6
                offset += 1
                opcode = first
            }
            let from = output.count - offset
            guard offset > 0, from >= base, count >= 0 else { throw DwgError.invalid("a copy from before the page") }
            output.reserveCapacity(output.count + count)
            for index in 0..<count { output.append(output[from + index]) }
            var literalCount = opcode & 3
            if literalCount == 0 {
                opcode = try byte()
                if opcode & 0xF0 == 0 { literalCount = try longCount(opcode, mask: 0x0F) + 3 }
            }
            if literalCount > 0 { opcode = try literal(literalCount, into: &output) }
        }
    }
}

/// A 2004 and later DWG's layout: the file header, decrypted, gives the page map and the section map; each section
/// (the header, the classes, the objects) is a list of pages, each compressed. As ACadSharp's readFileHeaderAC18.
struct DwgPagedLayout {
    struct Page { var number: Int; var size: Int; var offset: Int }
    struct Section {
        var name: String
        var size: Int
        var pageSize: Int
        var isCompressed: Bool
        var isEncrypted: Bool
        /// Its pages: the page's number, its compressed size, and where it goes in the section.
        var pages: [(number: Int, size: Int, offset: Int)]
    }

    /// Where each page is in the file, by number.
    var pages: [Int: Int] = [:]
    var sections: [String: Section] = [:]

    static let fileID = Array("AcFssFcAJMB\0".utf8)

    init(_ bytes: [UInt8]) throws {
        guard bytes.count >= 0x100 else { throw DwgError.truncated }
        // 0x80: 0x6C bytes, encrypted with a sequence of a linear congruential generator.
        var header = Array(bytes[0x80..<0xEC])
        var seed: UInt32 = 1
        for index in header.indices {
            seed = seed &* 0x343FD &+ 0x269EC3
            header[index] ^= UInt8(truncatingIfNeeded: seed >> 16)
        }
        guard Array(header[0..<12]) == Self.fileID else { throw DwgError.invalid("the file header isn't one") }
        func long(_ array: [UInt8], _ offset: Int) -> Int {
            Int((0..<4).reduce(UInt32(0)) { $0 | UInt32(array[offset + $1]) << (8 * UInt32($1)) })
        }
        func int(_ array: [UInt8], _ offset: Int) -> Int {
            Int(Int32(bitPattern: UInt32(long(array, offset))))
        }
        let pageMapAddress = long(header, 0x54) + 0x100
        let sectionMapID = long(header, 0x5C)

        // The page map: each page's number and size, in the order they are in the file, from 0x100.
        let pageMap = try Self.systemPage(bytes, at: pageMapAddress)
        var position = 0, address = 0x100
        while position + 8 <= pageMap.count {
            let number = int(pageMap, position), size = int(pageMap, position + 4)
            position += 8
            if number >= 0 {
                pages[number] = address
            } else {
                position += 16
            }
            guard size >= 0 else { throw DwgError.invalid("a page of size \(size)") }
            address += size
        }

        // The section map: each section's name and pages.
        guard let sectionMapAddress = pages[sectionMapID] else { throw DwgError.invalid("no section map") }
        let map = try Self.systemPage(bytes, at: sectionMapAddress)
        guard map.count >= 20 else { throw DwgError.truncated }
        let count = int(map, 0)
        position = 20
        for _ in 0..<max(count, 0) {
            guard position + 96 <= map.count else { throw DwgError.truncated }
            let size = long(map, position) | long(map, position + 4) << 32
            let pageCount = int(map, position + 8)
            let pageSize = long(map, position + 12)
            let compressed = int(map, position + 20)
            let encrypted = int(map, position + 28)
            let nameBytes = map[(position + 32)..<(position + 96)].prefix { $0 != 0 }
            let name = String(decoding: nameBytes, as: UTF8.self)
            position += 96
            var sectionPages = [(number: Int, size: Int, offset: Int)]()
            for _ in 0..<max(pageCount, 0) {
                guard position + 16 <= map.count else { throw DwgError.truncated }
                sectionPages.append((int(map, position), long(map, position + 4),
                                     long(map, position + 8) | long(map, position + 12) << 32))
                position += 16
            }
            sections[name] = Section(name: name, size: size, pageSize: pageSize, isCompressed: compressed == 2,
                                     isEncrypted: encrypted == 1, pages: sectionPages)
        }
    }

    /// A page of the page map or section map: five longs (its type, decompressed size, compressed size, compression
    /// and checksum), then its data, compressed.
    static func systemPage(_ bytes: [UInt8], at address: Int) throws -> [UInt8] {
        guard address >= 0, address + 20 <= bytes.count else { throw DwgError.truncated }
        func long(_ offset: Int) -> Int {
            Int((0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[address + offset + $1]) << (8 * UInt32($1)) })
        }
        let size = long(4), compressedSize = long(8), compression = long(12)
        guard size < 1 << 28 else { throw DwgError.invalid("a system page of \(size) bytes") }
        if compression != 2 {
            guard address + 20 + size <= bytes.count else { throw DwgError.truncated }
            return Array(bytes[(address + 20)..<(address + 20 + size)])
        }
        var output = [UInt8]()
        output.reserveCapacity(size)
        var decompressor = DwgDecompressor(bytes, start: address + 20, end: address + 20 + compressedSize)
        try decompressor.decompress(into: &output, limit: size)
        return output
    }

    /// A section's bytes, its pages decompressed and put where they go; nil where there's no such section.
    func section(_ name: String, in bytes: [UInt8]) throws -> [UInt8]? {
        guard let section = sections[name] else { return nil }
        guard !section.isEncrypted else { throw DwgError.encrypted }
        guard section.size >= 0, section.size < 1 << 31 else { throw DwgError.invalid("section \(name) too big") }
        var output = [UInt8](repeating: 0, count: section.size)
        var page = [UInt8]()
        for entry in section.pages {
            guard let address = pages[entry.number], address >= 0, address + 32 <= bytes.count else {
                throw DwgError.invalid("section \(name)'s page \(entry.number) isn't in the file")
            }
            // Each data page's header: eight longs, encrypted with its address.
            let mask = UInt32(0x4164_536B) ^ UInt32(truncatingIfNeeded: address)
            func long(_ index: Int) -> Int {
                let offset = address + 4 * index
                let raw = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << (8 * UInt32($1)) }
                return Int(raw ^ mask)
            }
            let compressedSize = long(2)
            let start = address + 32
            guard compressedSize >= 0, start + compressedSize <= bytes.count else { throw DwgError.truncated }
            page.removeAll(keepingCapacity: true)
            if section.isCompressed {
                var decompressor = DwgDecompressor(bytes, start: start, end: start + compressedSize)
                try decompressor.decompress(into: &page, limit: max(section.pageSize, 0x7400))
            } else {
                page.append(contentsOf: bytes[start..<(start + compressedSize)])
            }
            // A page may decompress to more than the section's size says (its text, at the end): kept, as AutoCAD
            // does.
            guard entry.offset >= 0, entry.offset < 1 << 31 else { continue }
            if output.count < entry.offset + page.count {
                output += [UInt8](repeating: 0, count: entry.offset + page.count - output.count)
            }
            output.replaceSubrange(entry.offset..<(entry.offset + page.count), with: page)
        }
        return output
    }
}
