#if canImport(ImageIO)
import CoreGraphics
import Foundation
import ImageIO

extension DwgThumbnail {
    /// The thumbnail as an image, where it's a bitmap or a PNG (a metafile isn't drawn: nil).
    public func cgImage() -> CGImage? {
        guard case .wmf = self else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        return nil
    }
}
#endif
