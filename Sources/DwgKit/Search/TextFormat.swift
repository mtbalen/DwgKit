import Foundation

/// Text as it's shown, from the codes AutoCAD keeps it with.
public enum DwgTextFormat {
    /// MTEXT's string as plain text: paragraphs (`\P`) as new lines, stacked fractions (`\S1/2;`) as "1/2", the codes
    /// for fonts, heights, colours, widths, tracking, alignment and underlining dropped, braces dropped, `\~` a space,
    /// `\\` `\{` `\}` the characters, and `%%c` `%%d` `%%p` and `\U+XXXX` `\M+NXXXX` as the characters they name.
    public static func plainMText(_ string: String) -> String {
        let s = Array(string.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        func skipToSemicolon() {
            while i < s.count, s[i] != ";" { i += 1 }
            if i < s.count { i += 1 }
        }
        while i < s.count {
            let c = s[i]
            if c == "{" || c == "}" { i += 1; continue }
            if c == "%", i + 2 < s.count, s[i + 1] == "%", let (scalar, length) = percentCode(s, at: i) {
                if let scalar { out.append(scalar) }
                i += length
                continue
            }
            guard c == "\\", i + 1 < s.count else { out.append(c); i += 1; continue }
            let code = s[i + 1]
            i += 2
            switch code {
            case "P", "X": out.append("\n")
            case "~": out.append(" ")
            case "\\", "{", "}": out.append(code)
            case "L", "l", "O", "o", "K", "k", "N": break
            case "S":
                // A stack: top, a separator (/ # ^), bottom, to ";".
                var parts = String.UnicodeScalarView()
                while i < s.count, s[i] != ";" {
                    if s[i] == "\\", i + 1 < s.count { parts.append(s[i + 1]); i += 2; continue }
                    parts.append(s[i] == "#" || s[i] == "^" ? "/" : s[i])
                    i += 1
                }
                if i < s.count { i += 1 }
                var stacked = String(parts)
                if stacked.hasSuffix("/") { stacked.removeLast() }
                out.append(contentsOf: stacked.trimmingCharacters(in: .whitespaces).unicodeScalars)
            case "U", "M":
                if let (scalar, length) = escapedCharacter(code, s, at: i) {
                    out.append(scalar)
                    i += length
                }
            case "f", "F", "H", "h", "W", "w", "Q", "q", "T", "t", "A", "a", "C", "c", "p":
                skipToSemicolon()
            default:
                // An unknown code: kept as written.
                out.append("\\")
                out.append(code)
            }
        }
        return String(out)
    }

    /// TEXT's (and attributes') string as shown: `%%c` `%%d` `%%p` `%%nnn` as their characters, `%%u` `%%o` (under
    /// and over lines) dropped, `%%%` a percent sign, and `\U+XXXX` `\M+NXXXX` as the characters they name.
    public static func plainText(_ string: String) -> String {
        guard string.contains("%%") || string.contains("\\U+") || string.contains("\\M+") else { return string }
        let s = Array(string.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < s.count {
            if s[i] == "%", i + 2 < s.count, s[i + 1] == "%", let (scalar, length) = percentCode(s, at: i) {
                if let scalar { out.append(scalar) }
                i += length
                continue
            }
            if s[i] == "\\", i + 1 < s.count, s[i + 1] == "U" || s[i + 1] == "M",
               let (scalar, length) = escapedCharacter(s[i + 1], s, at: i + 2) {
                out.append(scalar)
                i += 2 + length
                continue
            }
            out.append(s[i])
            i += 1
        }
        return String(out)
    }

    /// A `%%` code at `i`: the character it stands for (nil for one that's only a style), and its length.
    static func percentCode(_ s: [Unicode.Scalar], at i: Int) -> (Unicode.Scalar?, Int)? {
        let code = s[i + 2]
        switch code {
        case "c", "C": return ("\u{2300}", 3)
        case "d", "D": return ("\u{00B0}", 3)
        case "p", "P": return ("\u{00B1}", 3)
        case "%": return ("%", 3)
        case "u", "U", "o", "O", "k", "K": return (nil, 3)
        default:
            var digits = ""
            var j = i + 2
            while j < s.count, digits.count < 3, ("0"..."9").contains(s[j]) { digits.unicodeScalars.append(s[j]); j += 1 }
            guard digits.count == 3, let value = Int(digits), let scalar = Unicode.Scalar(value) else { return nil }
            return (scalar, 2 + 3)
        }
    }

    /// The character of `\U+XXXX` (`code` U) or `\M+NXXXX` (`code` M, a double-byte character in an Asian codepage)
    /// starting at `i`, just after the code letter, and how many scalars it took.
    static func escapedCharacter(_ code: Unicode.Scalar, _ s: [Unicode.Scalar], at i: Int) -> (Unicode.Scalar, Int)? {
        guard i < s.count, s[i] == "+" else { return nil }
        if code == "U" {
            guard i + 5 <= s.count, let value = UInt32(String(String.UnicodeScalarView(s[(i + 1)..<(i + 5)])), radix: 16),
                  let scalar = Unicode.Scalar(value) else { return nil }
            return (scalar, 5)
        }
        guard i + 6 <= s.count, let page = Int(String(s[i + 1])),
              let value = UInt16(String(String.UnicodeScalarView(s[(i + 2)..<(i + 6)])), radix: 16) else { return nil }
        let encodings: [Int: CFStringEncodings] = [1: .dosJapanese, 2: .dosChineseTrad, 3: .dosKorean, 4: .windowsKoreanJohab,
                                                   5: .dosChineseSimplif]
        guard let encoding = encodings[page] else { return nil }
        let bytes = [UInt8(value >> 8), UInt8(value & 0xFF)]
        let ns = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))
        guard let text = String(bytes: bytes, encoding: String.Encoding(rawValue: ns)),
              let scalar = text.unicodeScalars.first else { return nil }
        return (scalar, 6)
    }
}
