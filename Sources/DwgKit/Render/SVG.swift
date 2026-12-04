import Foundation

/// A view as SVG: Y turned up the right way, the sheet's units as points, paths, clips and text as SVG has them.
struct DwgSVGWriter {
    let view: DwgView

    func write() -> String {
        let s = view.pointsPerUnit, frame = view.frame
        let w = view.width, h = view.height
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(n(w))pt" height="\(n(h))pt" viewBox="0 0 \(n(w)) \(n(h))">
        <rect width="100%" height="100%" fill="\(view.options.backgroundPaint.hex)"/>
        <g stroke-linecap="round" stroke-linejoin="round" transform="matrix(\(n(s)) 0 0 \(n(-s)) 0 \(n(h)))">

        """
        var clips = 0
        func x(_ p: DwgPoint2) -> String { "\(n(p.x - frame.minX)) \(n(p.y - frame.minY))" }
        func d(_ path: DwgPath) -> String {
            var parts: [String] = []
            for element in path.elements {
                switch element {
                case .move(let p): parts.append("M\(x(p))")
                case .line(let p): parts.append("L\(x(p))")
                case .curve(let a, let b, let p): parts.append("C\(x(a)) \(x(b)) \(x(p))")
                case .close: parts.append("Z")
                }
            }
            return parts.joined(separator: " ")
        }
        func color(_ paint: DwgPaint) -> String {
            paint.alpha < 1 ? "\(paint.hex)\" fill-opacity=\"\(n(paint.alpha))" : paint.hex
        }
        var pending: (String, DwgStroke)?
        func flush() {
            guard let (path, stroke) = pending else { return }
            pending = nil
            let width = stroke.units ?? stroke.points / s
            var attributes = "fill=\"none\" stroke=\"\(stroke.paint.hex)\" stroke-width=\"\(n(width))\""
            if let dashes = stroke.dashes, dashes.reduce(0, +) * s >= 1 {
                attributes += " stroke-dasharray=\"\(dashes.map { n(max($0, 0.0001)) }.joined(separator: " "))\""
            }
            out += "<path d=\"\(path)\" \(attributes)/>\n"
        }
        for item in view.displayList.items {
            if case .stroke(let path, let stroke, _) = item {
                // Lines of one style running on, as one path.
                if let (existing, style) = pending, style == stroke, stroke.dashes == nil {
                    pending = (existing + " " + d(path), style)
                } else {
                    flush()
                    pending = (d(path), stroke)
                }
                continue
            }
            flush()
            switch item {
            case .fill(let path, let paint, let evenOdd, _):
                out += "<path d=\"\(d(path))\" fill=\"\(color(paint))\"\(evenOdd ? " fill-rule=\"evenodd\"" : "")/>\n"
            case .stroke:
                break
            case .text(let run, _, _):
                let m = run.transform
                let matrix = [m.a, m.b, -m.c, -m.d, m.tx - frame.minX, m.ty - frame.minY].map(n).joined(separator: " ")
                let weight = run.bold ? " font-weight=\"bold\"" : "", style = run.italic ? " font-style=\"italic\"" : ""
                let decoration = run.underline ? " text-decoration=\"underline\"" : ""
                out += "<text transform=\"matrix(\(matrix))\" font-family=\"\(escape(run.font))\" font-size=\"\(n(run.size))\"\(weight)\(style)\(decoration) fill=\"\(run.paint.hex)\"\(run.invisible ? " fill-opacity=\"0\"" : "") xml:space=\"preserve\">\(escape(run.string))</text>\n"
            case .image(let picture, _):
                // SVG's image runs down from its top: turned up, into the unit square.
                let m = picture.transform
                let matrix = [m.a, m.b, -m.c, -m.d, m.tx + m.c - frame.minX, m.ty + m.d - frame.minY].map(n)
                    .joined(separator: " ")
                clips += 1
                out += "<clipPath id=\"c\(clips)\"><path d=\"\(d(picture.clip))\" clip-rule=\"evenodd\"/></clipPath>"
                out += "<g clip-path=\"url(#c\(clips))\"><image transform=\"matrix(\(matrix))\" width=\"1\" height=\"1\" "
                out += "preserveAspectRatio=\"none\" href=\"data:\(picture.mimeType);base64,"
                out += picture.data.base64EncodedString() + "\"/></g>\n"
            case .clip(let path):
                clips += 1
                out += "<clipPath id=\"c\(clips)\"><path d=\"\(d(path))\" clip-rule=\"evenodd\"/></clipPath><g clip-path=\"url(#c\(clips))\">\n"
            case .endClip:
                out += "</g>\n"
            }
        }
        flush()
        out += "</g>\n</svg>\n"
        return out
    }

    func n(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        let rounded = (v * 1000).rounded() / 1000
        if rounded == rounded.rounded() && abs(rounded) < 1e15 { return String(Int64(rounded)) }
        return String(rounded)
    }

    func escape(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                if ch.value < 0x20 && ch != "\t" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}
