import Foundation
#if canImport(CoreText)
import CoreText
#endif

/// The fonts text is drawn in: a style's TrueType font where the computer has it, a font of a like look for an SHX
/// font (AutoCAD's own, which aren't on a Mac). Measures text so it's placed as AutoCAD places it: an SHX font's
/// height is its capitals', so each font is sized to make its capitals the text's height.
final class DwgFonts: @unchecked Sendable {
    struct Face: Hashable {
        var family: String
        var bold: Bool
        var italic: Bool
        /// The SHX font it's drawn in, where it's an SHX font the app gave: its file's name, lower case. Then
        /// `family` is only for the text kept, unseen, under its strokes.
        var shx: String? = nil
        /// And its big font, for Asian text.
        var bigFont: String? = nil
    }

    /// SHX files in the folders the app gave, by name (lower case, no extension).
    let shxFiles: [String: URL]
    /// The codepage a big font's codes are in.
    let bigFontEncoding: String.Encoding

    init(folders: [URL] = [], bigFontEncoding: String.Encoding = .shiftJIS) {
        var files: [String: URL] = [:]
        let manager = FileManager.default
        for folder in folders {
            guard let found = manager.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in found where url.pathExtension.lowercased() == "shx" {
                let key = url.deletingPathExtension().lastPathComponent.lowercased()
                if files[key] == nil { files[key] = url }
            }
        }
        shxFiles = files
        self.bigFontEncoding = bigFontEncoding
    }

    private let lock = NSLock()
    private var glyphs: [GlyphKey: DwgShxGlyph] = [:]
    private var missing: Set<GlyphKey> = []

    struct GlyphKey: Hashable {
        var font: String
        var code: Int
    }

    /// SHX files read, by path: shared, as the same fonts serve every drawing.
    nonisolated(unsafe) private static var shxCache: [URL: DwgShxFont] = [:]
    private static let shxLock = NSLock()
    private var capHeights: [Face: Double] = [:]
    private var resolved: [String: String] = [:]
    #if canImport(CoreText)
    private var fonts: [Face: CTFont] = [:]
    #endif

    static let sans = "Helvetica"
    static let serif = "Times New Roman"
    static let mono = "Courier New"

    /// SHX fonts and what stands for them. Anything else is a plain sans.
    static let shx: [String: String] = [
        "romant": serif, "romanc": serif, "romand": sans, "romans": sans, "complex": serif, "italict": serif,
        "italicc": serif, "italic": serif, "scriptc": serif, "scripts": serif, "gothice": serif, "gothicg": serif,
        "gothici": serif, "greekc": serif, "monotxt": mono, "txt": sans, "simplex": sans, "isocp": sans,
        "isocp2": sans, "isocp3": sans, "isoct": sans, "isoct2": sans, "isoct3": sans,
    ]

    /// TrueType files AutoCAD styles name, by their family.
    static let trueType: [String: String] = [
        "arial": "Arial", "arialbd": "Arial", "ariali": "Arial", "arialn": "Arial Narrow", "arialnb": "Arial Narrow",
        "arialuni": "Arial Unicode MS", "calibri": "Calibri", "cambria": "Cambria", "cour": "Courier New",
        "courbd": "Courier New", "times": "Times New Roman", "timesbd": "Times New Roman", "tahoma": "Tahoma",
        "verdana": "Verdana", "segoeui": "Segoe UI", "isocpeur": "ISOCPEUR", "isocteur": "ISOCTEUR",
        "swiss": "Helvetica", "swissl": "Helvetica", "dutch": "Times New Roman", "romantic": "Times New Roman",
        "gothic": "Helvetica", "century": "Century Gothic", "gil": "Gill Sans", "frabk": "Franklin Gothic Book",
        "comic": "Comic Sans MS", "georgia": "Georgia", "trebuc": "Trebuchet MS", "consola": "Consolas",
        // Bitstream's Swiss 721, as AutoCAD ships it: Helvetica's, condensed as Arial Narrow.
        "swissb": "Helvetica", "swissi": "Helvetica", "swissbi": "Helvetica", "swissk": "Helvetica",
        "swisskb": "Helvetica", "swissko": "Helvetica", "swissel": "Helvetica",
        "swissc": "Arial Narrow", "swisscb": "Arial Narrow", "swisscl": "Arial Narrow", "swissck": "Arial Narrow",
        "swisscbo": "Arial Narrow", "swisscki": "Arial Narrow", "swissci": "Arial Narrow",
        "monos": "Courier New", "monosb": "Courier New", "monosi": "Courier New",
        "romanb": "Times New Roman", "romani": "Times New Roman",
        "sansserif": "Helvetica", "sas": "Helvetica", "sasb": "Helvetica", "techlight": "Helvetica",
        "technic": "Helvetica", "techb": "Helvetica",
    ]

    /// Font files that are their family's bold.
    static let boldFiles: Set<String> = [
        "arialbd", "arialbi", "arialnb", "arialnbi", "timesbd", "timesbi", "courbd", "courbi", "swissb", "swissbi",
        "swisskb", "swisscb", "swisscbo", "sasb", "techb", "romanb", "monosb", "calibrib", "verdanab", "tahomabd",
    ]

    /// A family a font's name says is Swiss 721 or another of Bitstream's, as the computer has it.
    static func standIn(family: String) -> (String, Bool)? {
        let f = family.lowercased()
        let bold = f.contains("bold") || f.contains(" bd") || f.contains("blk") || f.contains("black")
        if f.hasPrefix("swis721") || f.hasPrefix("swiss") {
            return (f.contains("cn") || f.contains("cond") ? "Arial Narrow" : "Helvetica", bold)
        }
        if f.hasPrefix("dutch801") { return ("Times New Roman", bold) }
        if f.hasPrefix("isocpeur") || f.hasPrefix("isocp") { return ("Arial Narrow", bold) }
        return nil
    }

    /// The face to draw a style's font in: its family where the computer has it, else by its file's name.
    func face(font: String, family: String?, bigFont: String? = nil) -> Face {
        let name = self.family(font: font, family: family)
        let base = Self.base(font)
        if family?.isEmpty ?? true, let shx = shxName(font) {
            let big = bigFont.flatMap { $0.isEmpty ? nil : shxFiles[Self.base($0)] != nil ? Self.base($0) : nil }
            return Face(family: name, bold: false, italic: false, shx: shx, bigFont: big)
        }
        var bold = Self.boldFiles.contains(base)
        if let family, let (_, b) = Self.standIn(family: family) { bold = bold || b }
        return Face(family: name, bold: bold, italic: false)
    }

    static func base(_ font: String) -> String {
        ((font as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
    }

    /// The SHX file an SHX font's drawn with: its own where the app gave it, else (as AutoCAD does, its FONTALT)
    /// simplex or txt where those were given. Nil where it isn't an SHX font, or none were given.
    func shxName(_ font: String) -> String? {
        guard !shxFiles.isEmpty else { return nil }
        let ext = (font as NSString).pathExtension.lowercased()
        guard ext == "shx" || ext.isEmpty else { return nil }
        let base = Self.base(font)
        if ext.isEmpty, Self.trueType[base] != nil, shxFiles[base] == nil { return nil }
        for candidate in [base, "simplex", "txt"] where shxFiles[candidate] != nil && shxFont(candidate) != nil {
            return candidate
        }
        return nil
    }

    /// An SHX file the app gave, read.
    func shxFont(_ name: String) -> DwgShxFont? {
        guard let url = shxFiles[name] else { return nil }
        Self.shxLock.lock(); defer { Self.shxLock.unlock() }
        if let found = Self.shxCache[url] { return found }
        guard let font = DwgShxFont(url: url) else { return nil }
        Self.shxCache[url] = font
        return font
    }

    /// A character's shape in a face's SHX fonts (its big font first, for what isn't ASCII), else a question
    /// mark's; and the font's capital height it's scaled by.
    func shxGlyph(_ character: Character, _ face: Face) -> (DwgShxGlyph, Double)? {
        var fonts: [(String, DwgShxFont)] = []
        if let big = face.bigFont, !(character.isASCII), let f = shxFont(big) { fonts.append((big, f)) }
        if let main = face.shx, let f = shxFont(main) { fonts.append((main, f)) }
        for (name, font) in fonts {
            if let code = font.code(for: character, encoding: bigFontEncoding), let g = glyph(name, font, code) {
                return (g, font.above)
            }
        }
        if let (name, font) = fonts.last, let g = glyph(name, font, 63) { return (g, font.above) }
        return nil
    }

    private func glyph(_ name: String, _ font: DwgShxFont, _ code: Int) -> DwgShxGlyph? {
        let key = GlyphKey(font: name, code: code)
        lock.lock()
        if let found = glyphs[key] { lock.unlock(); return found }
        if missing.contains(key) { lock.unlock(); return nil }
        lock.unlock()
        let made = font.glyph(code)
        lock.lock()
        if let made { glyphs[key] = made } else { missing.insert(key) }
        lock.unlock()
        return made
    }

    /// A string drawn in a face's SHX font at a size (its capitals' height): its strokes, from its start on the
    /// baseline, and how wide it is.
    func shxStrokes(_ string: String, _ face: Face, size: Double) -> (strokes: [[DwgPoint2]], width: Double) {
        var strokes: [[DwgPoint2]] = []
        var x = 0.0, y = 0.0
        for character in string {
            guard let (glyph, above) = shxGlyph(character, face) else {
                x += size * 2 / 3
                continue
            }
            let k = size / above
            for stroke in glyph.strokes {
                strokes.append(stroke.map { DwgPoint2(x: x + $0.x * k, y: y + $0.y * k) })
            }
            x += glyph.advance.x * k
            y += glyph.advance.y * k
        }
        return (strokes, x)
    }

    /// The family to draw a style's font in: its family where it has one, else by its file's name.
    func family(font: String, family: String?) -> String {
        let key = "\(font)|\(family ?? "")"
        lock.lock(); defer { lock.unlock() }
        if let found = resolved[key] { return found }
        var result = Self.sans
        if let family, !family.isEmpty, Self.available(family) {
            result = family
        } else if let family, let (stand, _) = Self.standIn(family: family), Self.available(stand) {
            result = stand
        } else {
            let base = ((font as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
            let ext = (font as NSString).pathExtension.lowercased()
            if ext == "shx" || ext.isEmpty, let stand = Self.shx[base] {
                result = stand
            } else if let name = Self.trueType[base], Self.available(name) {
                result = name
            } else if !base.isEmpty, ext != "shx", Self.available(base) {
                result = base
            }
        }
        resolved[key] = result
        return result
    }

    static func available(_ family: String) -> Bool {
        #if canImport(CoreText)
        let font = CTFontCreateWithName(family as CFString, 12, nil)
        let got = CTFontCopyFamilyName(font) as String
        return got.caseInsensitiveCompare(family) == .orderedSame
        #else
        return false
        #endif
    }

    /// Capitals' height over the font's size.
    func capHeight(_ face: Face) -> Double {
        // An SHX font's size is its capitals' height.
        if face.shx != nil { return 1 }
        lock.lock(); defer { lock.unlock() }
        if let found = capHeights[face] { return found }
        var ratio = 0.7
        #if canImport(CoreText)
        let font = ctFontLocked(face)
        let cap = Double(CTFontGetCapHeight(font)) / Double(CTFontGetSize(font))
        if cap > 0.3, cap < 1 { ratio = cap }
        #endif
        capHeights[face] = ratio
        return ratio
    }

    /// The font size whose capitals are `height` high.
    func size(_ face: Face, capitals height: Double) -> Double { height / capHeight(face) }

    /// How wide a string is at a font size.
    func width(_ string: String, _ face: Face, size: Double) -> Double {
        guard !string.isEmpty else { return 0 }
        if face.shx != nil { return shxStrokes(string, face, size: size).width }
        #if canImport(CoreText)
        lock.lock()
        let font = ctFontLocked(face)
        lock.unlock()
        let attributed = CFAttributedStringCreate(nil, string as CFString,
                                                  [kCTFontAttributeName: font] as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attributed)
        return Double(CTLineGetTypographicBounds(line, nil, nil, nil)) / 100 * size
        #else
        return Double(string.count) * 0.6 * size
        #endif
    }

    #if canImport(CoreText)
    /// The font at size 100 (for measuring; drawing makes it at its own size).
    private func ctFontLocked(_ face: Face) -> CTFont {
        if let font = fonts[face] { return font }
        var font = CTFontCreateWithName(face.family as CFString, 100, nil)
        var traits: CTFontSymbolicTraits = []
        if face.bold { traits.insert(.traitBold) }
        if face.italic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let styled = CTFontCreateCopyWithSymbolicTraits(font, 100, nil, traits, traits) {
            font = styled
        }
        fonts[face] = font
        return font
    }

    func ctFont(_ face: Face, size: Double) -> CTFont {
        lock.lock()
        let font = ctFontLocked(face)
        lock.unlock()
        return CTFontCreateCopyWithAttributes(font, CGFloat(size), nil, nil)
    }
    #endif
}
