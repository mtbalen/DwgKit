import Foundation
import Testing
@testable import DwgKit
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

struct ImageTests {
    /// The fixture with a 40 by 20 pixel picture placed at (200, 100), each pixel 0.5 square; saved where Windows
    /// had it.
    static func drawing() throws -> (DwgDrawing, DwgLayout) {
        var drawing = try ViewTests.fixture()
        let model = drawing.layouts.first { $0.isModel }!
        let i = drawing.blocks.firstIndex { $0.recordHandle == model.blockRecord }!
        drawing.objects[0xD000] = DwgObject(type: "IMAGEDEF", handle: 0xD000, owner: 0,
                                            kind: .imageDefinition(path: "X:\\Logos\\Firm Logo.PNG",
                                                                   size: DwgPoint2(x: 40, y: 20)))
        let raster = DwgEntity.Raster(definition: 0xD000, insertion: DwgPoint3(x: 200, y: 100, z: 0),
                                      u: DwgPoint3(x: 0.5, y: 0, z: 0), v: DwgPoint3(x: 0, y: 0.5, z: 0),
                                      size: DwgPoint2(x: 40, y: 20), displayFlags: 7, isClipped: false,
                                      clipBoundary: [], isClipInverted: false, brightness: 50, contrast: 50, fade: 0)
        drawing.blocks[i].entities.append(DwgEntity(type: "IMAGE", handle: 0xD001, layer: "0", kind: .raster(raster)))
        return (drawing, model)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// A red picture, as a PNG.
    static func png(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let out = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return out as Data
    }

    @Test func foundByName() throws {
        let (drawing, model) = try Self.drawing()
        // Not found: the frame only.
        let plain = drawing.view(of: model)
        #expect(!plain.displayList.items.contains { if case .image = $0 { return true }; return false })
        #expect(plain.displayList.items.contains { if case .stroke(_, _, 0xD001) = $0 { return true }; return false })

        let dir = try ShxWriter.folder(["firm logo.png": try Self.png(width: 40, height: 20)])
        defer { try? FileManager.default.removeItem(at: dir) }
        let view = drawing.view(of: model, options: .init(imageFolders: [dir]))
        let pictures = view.displayList.items.compactMap { item -> DwgPicture? in
            if case .image(let picture, 0xD001) = item { return picture }
            return nil
        }
        let picture = try #require(pictures.first)
        #expect(pictures.count == 1 && picture.name == "Firm Logo.PNG" && picture.mimeType == "image/png")
        // Its unit square on the sheet: 20 wide, 10 high, from (200, 100) in model space.
        let m = picture.transform
        #expect(abs(m.a - 20) < 1e-9 && abs(m.b) < 1e-9 && abs(m.c) < 1e-9 && abs(m.d - 10) < 1e-9)
        #expect(abs(m.tx - 200) < 1e-9 && abs(m.ty - 100) < 1e-9)
        // And its frame, after it.
        let index = view.displayList.items.firstIndex { if case .image = $0 { return true }; return false }!
        if case .stroke(_, _, let entity) = view.displayList.items[index + 1] { #expect(entity == 0xD001) }

        #expect(view.svg().contains("href=\"data:image/png;base64,"))
        // Drawn: red in the middle of its frame.
        let image = try #require(view.cgImage())
        let s = view.pointsPerUnit, frame = view.frame
        let px = Int((210 - frame.minX) * s), py = Int((frame.maxY - 105) * s)
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -px, y: py - image.height + 1, width: image.width, height: image.height))
        let rgba = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(rgba[0] > 200 && rgba[1] < 60 && rgba[2] < 60)
    }
    #endif

    @Test func fileNames() {
        #expect(DwgImageLibrary.fileName("X:\\Logos\\Firm Logo.PNG") == "Firm Logo.PNG")
        #expect(DwgImageLibrary.fileName("../images/plan.jpg") == "plan.jpg")
        #expect(DwgImageLibrary.fileName("") == "")
        #expect(DwgImageLibrary(folders: []).data(for: "X:\\nowhere.png") == nil)
    }
}
