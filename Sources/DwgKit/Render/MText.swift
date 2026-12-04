import Foundation

/// MTEXT as runs: each piece of text with the font, height, colour and the rest its codes give it, in paragraphs.
struct DwgMTextRun: Equatable {
    var text = ""
    /// A family (`\f`) or a font file (`\F`); nil for the style's.
    var font: String?
    var fontIsFamily = false
    var bold = false
    var italic = false
    /// Capitals' height.
    var height: Double
    var color: DwgColor?
    var widthFactor = 1.0
    var oblique = 0.0
    var underline = false

    func sameStyle(_ other: DwgMTextRun) -> Bool {
        var a = self, b = other
        a.text = ""; b.text = ""
        return a == b
    }
}

struct DwgMTextParagraph: Equatable {
    var runs: [DwgMTextRun] = []
    /// 1 left, 2 centre, 3 right, where `\pq` gives it; nil to follow the attachment.
    var alignment: Int?
}

enum DwgMTextParser {
    static func parse(_ string: String, height: Double, widthFactor: Double = 1) -> [DwgMTextParagraph] {
        let s = Array(string.unicodeScalars)
        var paragraphs = [DwgMTextParagraph()]
        var state = DwgMTextRun(height: height, widthFactor: widthFactor)
        var stack: [DwgMTextRun] = []
        var text = String.UnicodeScalarView()
        var i = 0

        func flush() {
            guard !text.isEmpty else { return }
            var run = state
            run.text = String(text)
            text = String.UnicodeScalarView()
            if let last = paragraphs[paragraphs.count - 1].runs.last, last.sameStyle(run) {
                paragraphs[paragraphs.count - 1].runs[paragraphs[paragraphs.count - 1].runs.count - 1].text += run.text
            } else {
                paragraphs[paragraphs.count - 1].runs.append(run)
            }
        }
        func argument() -> String {
            var value = String.UnicodeScalarView()
            while i < s.count, s[i] != ";" { value.append(s[i]); i += 1 }
            if i < s.count { i += 1 }
            return String(value)
        }
        func number(_ value: String, relativeTo base: Double) -> Double? {
            let v = value.trimmingCharacters(in: .whitespaces)
            if v.lowercased().hasSuffix("x"), let factor = Double(v.dropLast()) { return base * factor }
            return Double(v)
        }

        while i < s.count {
            let c = s[i]
            if c == "{" { flush(); stack.append(state); i += 1; continue }
            if c == "}" { flush(); if let last = stack.popLast() { state = last }; i += 1; continue }
            if c == "%", i + 2 < s.count, s[i + 1] == "%", let (scalar, length) = DwgTextFormat.percentCode(s, at: i) {
                if let scalar {
                    text.append(scalar)
                } else if s[i + 2] == "u" || s[i + 2] == "U" {
                    flush(); state.underline.toggle()
                }
                i += length
                continue
            }
            if c == "\n" { flush(); paragraphs.append(DwgMTextParagraph()); i += 1; continue }
            guard c == "\\", i + 1 < s.count else { text.append(c); i += 1; continue }
            let code = s[i + 1]
            i += 2
            switch code {
            case "P", "X", "N":
                flush()
                let alignment = paragraphs[paragraphs.count - 1].alignment
                paragraphs.append(DwgMTextParagraph(alignment: alignment))
            case "~": text.append("\u{00A0}")
            case "\\", "{", "}": text.append(code)
            case "L": flush(); state.underline = true
            case "l": flush(); state.underline = false
            case "O", "o", "K", "k": break
            case "S":
                var parts = String.UnicodeScalarView()
                while i < s.count, s[i] != ";" {
                    if s[i] == "\\", i + 1 < s.count { parts.append(s[i + 1]); i += 2; continue }
                    parts.append(s[i] == "#" || s[i] == "^" ? "/" : s[i])
                    i += 1
                }
                if i < s.count { i += 1 }
                var stacked = String(parts).trimmingCharacters(in: .whitespaces)
                if stacked.hasSuffix("/") { stacked.removeLast() }
                text.append(contentsOf: stacked.unicodeScalars)
            case "U", "M":
                if let (scalar, length) = DwgTextFormat.escapedCharacter(code, s, at: i) {
                    text.append(scalar)
                    i += length
                }
            case "f", "F":
                flush()
                let parts = argument().split(separator: "|").map(String.init)
                state.font = parts.first.flatMap { $0.isEmpty ? nil : $0 }
                state.fontIsFamily = code == "f" && !(parts.first ?? "").lowercased().hasSuffix(".shx")
                state.bold = parts.contains("b1")
                state.italic = parts.contains("i1")
            case "H":
                flush()
                if let h = number(argument(), relativeTo: state.height), h > 0 { state.height = h }
            case "W":
                flush()
                if let w = number(argument(), relativeTo: state.widthFactor), w > 0 { state.widthFactor = w }
            case "Q":
                flush()
                if let q = Double(argument().trimmingCharacters(in: .whitespaces)) { state.oblique = q * .pi / 180 }
            case "C":
                flush()
                if let index = Int16(argument().trimmingCharacters(in: .whitespaces)) {
                    state.color = DwgColor(index: index)
                }
            case "c":
                flush()
                if let value = UInt32(argument().trimmingCharacters(in: .whitespaces)) {
                    // As AutoCAD writes it: blue, green, red from the low byte up.
                    let rgb = (value & 0xFF) << 16 | (value & 0xFF00) | (value >> 16 & 0xFF)
                    state.color = DwgColor(index: DwgColor.nearestIndex(to: rgb), rgb: rgb)
                }
            case "p":
                let value = argument()
                if let q = value.range(of: #"q[lcrjd]"#, options: .regularExpression) {
                    let letter = value[value.index(after: q.lowerBound)]
                    paragraphs[paragraphs.count - 1].alignment = letter == "c" ? 2 : letter == "r" ? 3 : 1
                }
            case "T", "t", "A", "a", "q", "h", "w":
                _ = argument()
            default:
                text.append("\\")
                text.append(code)
            }
        }
        flush()
        return paragraphs
    }
}

/// MTEXT laid out: its lines, each run placed on its baseline, in the text's own frame (X along it, Y up, the
/// insertion at the origin).
struct DwgMTextLayout {
    struct Piece {
        var run: DwgMTextRun
        var face: DwgFonts.Face
        var size: Double
        var x: Double
        var baseline: Double
        var width: Double
    }

    var pieces: [Piece] = []

    init(_ mtext: DwgEntity.MText, styleFont: (String?, Bool) -> DwgFonts.Face, fonts: DwgFonts,
         string: String, widthFactor: Double) {
        let paragraphs = DwgMTextParser.parse(string, height: mtext.height > 0 ? mtext.height : 2.5,
                                              widthFactor: widthFactor)
        let wrap = mtext.width > 0 ? mtext.width * 1.001 : .infinity
        struct Line { var pieces: [Piece] = []; var width = 0.0; var height = 0.0; var alignment: Int? }
        var lines: [Line] = []
        for paragraph in paragraphs {
            var line = Line(alignment: paragraph.alignment)
            line.height = paragraph.runs.first?.height ?? mtext.height
            for run in paragraph.runs {
                let face = styleFont(run.font, run.fontIsFamily)
                var styled = DwgFonts.Face(family: face.family, bold: face.bold || run.bold,
                                           italic: face.italic || run.italic)
                if styled.family.isEmpty { styled.family = DwgFonts.sans }
                let size = fonts.size(styled, capitals: run.height)
                // Words, each with the spaces after it.
                var words: [String] = []
                var word = ""
                for ch in run.text {
                    if ch == " " { word.append(ch) } else {
                        if word.last == " " { words.append(word); word = "" }
                        word.append(ch)
                    }
                }
                if !word.isEmpty { words.append(word) }
                for w in words {
                    let width = fonts.width(w, styled, size: size) * run.widthFactor
                    let trimmed = fonts.width(String(w.reversed().drop { $0 == " " }.reversed()), styled, size: size)
                        * run.widthFactor
                    if !line.pieces.isEmpty, line.width + trimmed > wrap {
                        lines.append(line)
                        line = Line(alignment: paragraph.alignment)
                    }
                    var piece = run
                    piece.text = w
                    if let last = line.pieces.last, last.run.sameStyle(piece) {
                        line.pieces[line.pieces.count - 1].run.text += w
                        line.pieces[line.pieces.count - 1].width += width
                    } else {
                        line.pieces.append(Piece(run: piece, face: styled, size: size, x: line.width, baseline: 0,
                                                 width: width))
                    }
                    line.width += width
                    line.height = max(line.height, run.height)
                }
            }
            lines.append(line)
        }
        // Trailing spaces don't count in a line's width.
        for index in lines.indices {
            guard let last = lines[index].pieces.last else { continue }
            let trimmed = String(last.run.text.reversed().drop { $0 == " " }.reversed())
            let cut = fonts.width(last.run.text, last.face, size: last.size) - fonts.width(trimmed, last.face, size: last.size)
            lines[index].width -= cut * last.run.widthFactor
        }
        // Baselines: the first a capital's height under the top, each next a line's pitch below.
        let factor = mtext.lineSpacingFactor > 0 ? mtext.lineSpacingFactor : 1
        let base = mtext.height > 0 ? mtext.height : 2.5
        var baselines: [Double] = []
        var y = 0.0
        for (index, line) in lines.enumerated() {
            let h = mtext.lineSpacingStyle == 2 ? base : max(line.height, base * 0.0001)
            if index == 0 { y = -h } else { y -= 5.0 / 3.0 * factor * (mtext.lineSpacingStyle == 2 ? base : h) }
            baselines.append(y)
        }
        let total = -(baselines.last ?? 0)
        let attachment = (1...9).contains(mtext.attachment) ? mtext.attachment : 1
        let row = (attachment - 1) / 3, column = (attachment - 1) % 3
        let shiftY = row == 0 ? 0 : row == 1 ? total / 2 : total
        let boxWidth = mtext.width > 0 ? mtext.width : (lines.map(\.width).max() ?? 0)
        let boxLeft = column == 0 ? 0 : column == 1 ? -boxWidth / 2 : -boxWidth
        for (index, line) in lines.enumerated() {
            let alignment = line.alignment ?? (column + 1)
            let x0 = alignment == 2 ? boxLeft + (boxWidth - line.width) / 2
                : alignment == 3 ? boxLeft + boxWidth - line.width : boxLeft
            for var piece in line.pieces {
                piece.x += x0
                piece.baseline = baselines[index] + shiftY
                pieces.append(piece)
            }
        }
    }
}
