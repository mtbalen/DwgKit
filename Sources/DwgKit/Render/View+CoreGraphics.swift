#if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
import CoreGraphics
import CoreText
import Foundation
import ImageIO

extension DwgView {
    /// Draws it into a context whose origin is at the bottom left, Y up, in points (as a PDF's or a bitmap's is).
    public func draw(in context: CGContext) {
        context.saveGState()
        context.setFillColor(cgColor(options.backgroundPaint))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: pointsPerUnit, y: pointsPerUnit)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        var depth = 0
        // Lines of one style running on are stroked as one path: a smaller PDF, drawn faster.
        var pending: (CGMutablePath, DwgStroke)?
        var merged = 0
        func flush() {
            guard let (path, stroke) = pending else { return }
            pending = nil
            merged = 0
            context.addPath(path)
            context.setStrokeColor(cgColor(stroke.paint))
            context.setLineWidth(stroke.units ?? stroke.points / pointsPerUnit)
            if let dashes = stroke.dashes, dashes.reduce(0, +) * pointsPerUnit >= 1 {
                context.setLineDash(phase: 0, lengths: dashes.map { CGFloat($0) })
            } else {
                context.setLineDash(phase: 0, lengths: [])
            }
            context.strokePath()
        }
        for item in displayList.items {
            if case .stroke(let path, let stroke, _) = item {
                // At most a thousand pieces a path: more and Core Graphics is slow to fill it.
                if let (existing, style) = pending, style == stroke, stroke.dashes == nil, merged < 1000 {
                    existing.addPath(cgPath(path))
                    merged += path.elements.count
                } else {
                    flush()
                    let fresh = CGMutablePath()
                    fresh.addPath(cgPath(path))
                    pending = (fresh, stroke)
                }
                continue
            }
            flush()
            switch item {
            case .stroke:
                break
            case .fill(let path, let paint, let evenOdd, _):
                context.addPath(cgPath(path))
                context.setFillColor(cgColor(paint))
                context.fillPath(using: evenOdd ? .evenOdd : .winding)
            case .text(let run, _, _):
                drawText(run, in: context)
            case .image(let picture, _):
                guard let source = CGImageSourceCreateWithData(picture.data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { break }
                let m = picture.transform
                context.saveGState()
                context.addPath(cgPath(picture.clip))
                context.clip(using: .evenOdd)
                context.concatenate(CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: m.tx, ty: m.ty))
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                context.restoreGState()
            case .clip(let path):
                context.saveGState()
                depth += 1
                context.addPath(cgPath(path))
                context.clip(using: .evenOdd)
            case .endClip:
                if depth > 0 { context.restoreGState(); depth -= 1 }
            }
        }
        flush()
        while depth > 0 { context.restoreGState(); depth -= 1 }
        context.restoreGState()
    }

    func drawText(_ run: DwgTextRun, in context: CGContext) {
        let face = DwgFonts.Face(family: run.font, bold: run.bold, italic: run.italic)
        let font = fonts.ctFont(face, size: run.size)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: cgColor(run.paint)]
        if run.underline { attributes[kCTUnderlineStyleAttributeName] = CTUnderlineStyle.single.rawValue }
        guard let string = CFAttributedStringCreate(nil, run.string as CFString, attributes as CFDictionary) else {
            return
        }
        let line = CTLineCreateWithAttributedString(string)
        let m = run.transform
        context.saveGState()
        context.concatenate(CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: m.tx, ty: m.ty))
        context.textMatrix = .identity
        context.textPosition = .zero
        if run.invisible { context.setTextDrawingMode(.invisible) }
        CTLineDraw(line, context)
        context.restoreGState()
    }

    func cgColor(_ paint: DwgPaint) -> CGColor {
        CGColor(srgbRed: paint.red, green: paint.green, blue: paint.blue, alpha: paint.alpha)
    }

    func cgPath(_ path: DwgPath) -> CGPath {
        let result = CGMutablePath()
        for element in path.elements {
            switch element {
            case .move(let p): result.move(to: CGPoint(x: p.x, y: p.y))
            case .line(let p):
                if result.isEmpty { result.move(to: CGPoint(x: p.x, y: p.y)) } else { result.addLine(to: CGPoint(x: p.x, y: p.y)) }
            case .curve(let a, let b, let p):
                if result.isEmpty { result.move(to: CGPoint(x: a.x, y: a.y)) }
                result.addCurve(to: CGPoint(x: p.x, y: p.y), control1: CGPoint(x: a.x, y: a.y),
                                control2: CGPoint(x: b.x, y: b.y))
            case .close: result.closeSubpath()
            }
        }
        return result
    }

    /// As a bitmap: `scale` pixels a point, at most `maxPixels` on its longer side.
    public func cgImage(scale: Double = 1, maxPixels: Int = 16_384) -> CGImage? {
        let longer = max(width, height) * scale
        let s = longer > Double(maxPixels) ? scale * Double(maxPixels) / longer : scale
        let w = max(Int((width * s).rounded()), 1), h = max(Int((height * s).rounded()), 1)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: CGFloat(w) / width, y: CGFloat(h) / height)
        draw(in: context)
        return context.makeImage()
    }

    /// As a PNG.
    public func png(scale: Double = 1) -> Data? {
        guard let image = cgImage(scale: scale) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// As a one-page PDF, the sheet's size, its text as text.
    public func pdf() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        context.beginPDFPage(nil)
        draw(in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
#endif
