import Foundation

/// A raster image placed on the sheet: the picture file's bytes (PNG, JPEG, TIFF, BMP, GIF, as the computer reads
/// them), and where it goes.
public struct DwgPicture: Sendable {
    /// The file's bytes, as found.
    public var data: Data
    /// The file's name, as the drawing saved it.
    public var name: String
    /// From the picture's own unit square (its bottom left corner at 0, its top right at 1, Y up) to the sheet.
    public var transform: DwgTextMatrix
    /// What of it shows: its frame, or its clip boundary, on the sheet.
    public var clip: DwgPath

    /// Its MIME type, from its first bytes.
    public var mimeType: String {
        let b = [UInt8](data.prefix(4))
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if b.starts(with: [0xFF, 0xD8]) { return "image/jpeg" }
        if b.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
        if b.starts(with: [0x42, 0x4D]) { return "image/bmp" }
        if b.starts(with: [0x49, 0x49, 0x2A, 0x00]) || b.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) { return "image/tiff" }
        return "application/octet-stream"
    }
}

/// Finds the picture files a drawing's images name: where it saved them, if they're there, or by name in folders
/// given (wherever the pictures that went with the drawing were put).
final class DwgImageLibrary: @unchecked Sendable {
    /// Files in the folders, by lowercased name.
    let files: [String: URL]
    private var loaded: [String: Data?] = [:]
    private let lock = NSLock()
    /// Larger than this, a file isn't read.
    static let maxBytes = 256 << 20

    init(folders: [URL]) {
        var files: [String: URL] = [:]
        for folder in folders {
            guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
            else { continue }
            for case let url as URL in walk {
                let name = url.lastPathComponent.lowercased()
                if files[name] == nil { files[name] = url }
            }
        }
        self.files = files
    }

    /// A saved path's last part, Windows' or Unix's.
    static func fileName(_ path: String) -> String {
        String(path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "")
    }

    /// The bytes of the picture a saved path names; nil where it isn't found.
    func data(for path: String) -> Data? {
        let name = Self.fileName(path)
        guard !name.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let cached = loaded[path] { return cached }
        var candidates: [URL] = []
        if path.hasPrefix("/") { candidates.append(URL(fileURLWithPath: path)) }
        if let url = files[name.lowercased()] { candidates.append(url) }
        var data: Data?
        for url in candidates {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size > 0, size <= Self.maxBytes, let d = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                continue
            }
            data = d
            break
        }
        loaded[path] = data
        return data
    }
}
