import Foundation

/// A DWG's thumbnail, R13 to R2000 at the address the file header gives (as ACadSharp's DwgPreviewReader reads it;
/// see NOTICE.md): a sentinel, the size of what follows, and a list of entries, each a code (1 a header, 2 a bitmap,
/// 3 a metafile, 6 a PNG), where its data starts and its size; then the data. Nil where there's none, or it can't be read.
enum DwgPreviewReader {
    static let startSentinel: [UInt8] = [0x1F, 0x25, 0x6D, 0x07, 0xD4, 0x36, 0x28, 0x28, 0x9D, 0x57, 0xCA, 0x3F,
                                         0x9D, 0x44, 0x10, 0x2B]

    static func read(_ bytes: [UInt8], at address: Int) -> DwgThumbnail? {
        let sentinel = startSentinel.count
        guard address >= 0, address + sentinel + 5 <= bytes.count,
              Array(bytes[address..<address + sentinel]) == startSentinel else { return nil }
        func long(_ offset: Int) -> Int {
            (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
        }
        var position = address + sentinel + 4
        let count = Int(bytes[position])
        position += 1
        var entries = [(code: UInt8, size: Int)]()
        for _ in 0..<count {
            guard position + 9 <= bytes.count else { return nil }
            entries.append((bytes[position], long(position + 5)))
            position += 9
        }
        // Each entry's data follows, in order. (Where each starts is given too, but from 2004 it's where it was in
        // the file, not in the section.)
        for entry in entries {
            guard entry.size >= 0, position + entry.size <= bytes.count else { return nil }
            let data = Array(bytes[position..<position + entry.size])
            position += entry.size
            switch entry.code {
            case 2: if let thumbnail = DwgThumbnail.bitmap(dib: data) { return thumbnail }
            case 3: return .wmf(Data(data))
            case 6: return .png(Data(data))
            default: continue
            }
        }
        return nil
    }
}
