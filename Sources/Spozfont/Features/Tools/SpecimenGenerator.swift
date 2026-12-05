import Foundation
import CoreGraphics
import CoreText

/// Layouts für das Schriftmuster.
enum SpecimenLayout: String, CaseIterable, Identifiable, Sendable {
    case catalog = "Katalog"
    case specimen = "Schriftmuster"
    case charset = "Zeichensatz"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .catalog: "list.bullet.rectangle"
        case .specimen: "doc.richtext"
        case .charset: "square.grid.4x3.fill"
        }
    }

    var explanation: String {
        switch self {
        case .catalog: "Eine Zeile pro Schnitt – viele Schriften auf einer Seite."
        case .specimen: "Eine Seite pro Familie: Alphabet, Ziffern, Größenreihe, Fließtext und alle Schnitte."
        case .charset: "Alle belegten Zeichen jedes Schnitts als Raster mit Unicode-Nummer."
        }
    }
}

struct SpecimenOptions: Sendable {
    var layout: SpecimenLayout = .catalog
    var sampleText = "Franz jagt im komplett verwahrlosten Taxi quer durch Bayern"
    var size: CGFloat = 24
    var title = "Schriftmuster"
    /// Nach so vielen Seiten aufhören (für die Vorschau). 0 = alle.
    var maxPages = 0
}

/// Erzeugt ein Schriftmuster als PDF (A4 hoch) – direkt aus den Dateien, ohne Aktivierung.
/// Thread-sicher, darf im Hintergrund laufen.
final class SpecimenGenerator {
    static let pageSize = CGSize(width: 595.28, height: 841.89)   // A4
    static let margin: CGFloat = 48
    static let headerHeight: CGFloat = 34
    static let footerHeight: CGFloat = 26

    let faces: [FontFace]
    let options: SpecimenOptions

    private var ctx: CGContext!
    private var pageNumber = 0
    private var pageOpen = false
    private var stop = false
    /// Oberkante des freien Bereichs (von oben gemessen).
    private var cursor: CGFloat = 0
    private var headerTitle = ""
    private var headerSubtitle = ""

    private let ink = CGColor(gray: 0.08, alpha: 1)
    private let gray = CGColor(gray: 0.45, alpha: 1)
    private let light = CGColor(gray: 0.78, alpha: 1)
    private let accent = CGColor(red: 0.85, green: 0.22, blue: 0.16, alpha: 1)

    private lazy var uiRegular = Self.uiFont(9.5, bold: false)
    private lazy var uiBold = Self.uiFont(9.5, bold: true)
    private lazy var uiSmall = Self.uiFont(7, bold: false)
    private lazy var uiTitle = Self.uiFont(13, bold: true)

    private let dateString: String = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateStyle = .long
        return f.string(from: Date())
    }()

    init(faces: [FontFace], options: SpecimenOptions) {
        self.faces = faces.sorted {
            $0.family == $1.family ? $0.styleSortKey < $1.styleSortKey
                : $0.family.localizedStandardCompare($1.family) == .orderedAscending
        }
        self.options = options
    }

    static func makePDF(faces: [FontFace], options: SpecimenOptions) -> Data {
        SpecimenGenerator(faces: faces, options: options).render()
    }

    func render() -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return Data() }
        let info: [CFString: Any] = [kCGPDFContextTitle: options.title, kCGPDFContextCreator: "Spozfont"]
        guard let c = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { return Data() }
        ctx = c
        switch options.layout {
        case .catalog: renderCatalog()
        case .specimen: renderSpecimen()
        case .charset: renderCharset()
        }
        if pageNumber == 0 { beginPage(title: options.title, subtitle: "Keine Schriften"); drawEmpty() }
        endPage()
        ctx.closePDF()
        ctx = nil
        return data as Data
    }

    // MARK: Seiten

    private var contentTop: CGFloat { Self.margin + Self.headerHeight }
    private var contentBottom: CGFloat { Self.pageSize.height - Self.margin - Self.footerHeight }
    private var contentWidth: CGFloat { Self.pageSize.width - 2 * Self.margin }
    private var left: CGFloat { Self.margin }

    /// y von oben → CoreGraphics-y (von unten).
    private func y(_ top: CGFloat) -> CGFloat { Self.pageSize.height - top }

    private func beginPage(title: String, subtitle: String) {
        endPage()
        if options.maxPages > 0 && pageNumber >= options.maxPages { stop = true; return }
        ctx.beginPDFPage(nil)
        pageOpen = true
        pageNumber += 1
        headerTitle = title
        headerSubtitle = subtitle
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: Self.pageSize))
        drawHeader()
        drawFooter()
        cursor = contentTop
    }

    private func endPage() {
        guard pageOpen else { return }
        ctx.endPDFPage()
        pageOpen = false
    }

    /// Platz prüfen; sonst neue Seite mit gleicher Kopfzeile. Gibt `false` zurück, wenn abgebrochen.
    @discardableResult
    private func ensureSpace(_ h: CGFloat) -> Bool {
        if stop { return false }
        if !pageOpen || cursor + h > contentBottom {
            beginPage(title: headerTitle, subtitle: headerSubtitle)
        }
        return !stop
    }

    private func drawHeader() {
        let top = Self.margin
        drawText(headerTitle, font: uiTitle, color: ink, x: left, baseline: top + 14, maxWidth: contentWidth * 0.62)
        drawText(headerSubtitle, font: uiRegular, color: gray, x: left + contentWidth * 0.64, baseline: top + 14, maxWidth: contentWidth * 0.36, alignRight: true)
        // feine Linie + Akzent
        rule(at: top + 24, color: ink, width: 0.6)
        ctx.setFillColor(accent)
        ctx.fill(CGRect(x: left, y: y(top + 24) - 0.6, width: 28, height: 2.2))
    }

    private func drawFooter() {
        let base = Self.pageSize.height - Self.margin
        rule(at: base - 14, color: light, width: 0.4)
        drawText("Spozfont · \(options.title)", font: uiSmall, color: gray, x: left, baseline: base, maxWidth: contentWidth / 3)
        drawText(dateString, font: uiSmall, color: gray, x: left + contentWidth / 3, baseline: base, maxWidth: contentWidth / 3, center: true)
        drawText("Seite \(pageNumber)", font: uiSmall, color: gray, x: left + 2 * contentWidth / 3, baseline: base, maxWidth: contentWidth / 3, alignRight: true)
    }

    private func rule(at top: CGFloat, color: CGColor, width: CGFloat, x: CGFloat? = nil, length: CGFloat? = nil) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.move(to: CGPoint(x: x ?? left, y: y(top)))
        ctx.addLine(to: CGPoint(x: (x ?? left) + (length ?? contentWidth), y: y(top)))
        ctx.strokePath()
    }

    private func drawEmpty() {
        drawText("Keine Schriften gewählt.", font: uiRegular, color: gray, x: left, baseline: cursor + 20, maxWidth: contentWidth)
    }

    // MARK: Katalog

    private func renderCatalog() {
        let size = options.size
        let fams = Set(faces.map(\.family)).count
        headerTitle = options.title
        headerSubtitle = "Katalog · \(fams) Famili\(fams == 1 ? "e" : "en") · \(faces.count) Schnitt\(faces.count == 1 ? "" : "e")"
        var lastFamily: String?
        for face in faces {
            let font = FontCache.shared.font(for: face, size: size)
            let lineH = font.map { CTFontGetAscent($0) + CTFontGetDescent($0) } ?? size
            let rowH = 13 + max(lineH, size * 1.05) + 12
            let newFamily = face.family != lastFamily
            guard ensureSpace(rowH + (newFamily ? 6 : 0)) else { return }
            if newFamily && cursor > contentTop + 1 { cursor += 6 }
            lastFamily = face.family

            // Etikett
            drawText(face.fullName.isEmpty ? face.postScriptName : face.fullName, font: uiBold, color: ink,
                     x: left, baseline: cursor + 9, maxWidth: contentWidth * 0.6)
            let meta = [face.format.rawValue, face.version.isEmpty ? nil : "Version \(face.version)", face.foundry.isEmpty ? nil : face.foundry]
                .compactMap { $0 }.joined(separator: " · ")
            drawText(meta, font: uiSmall, color: gray, x: left + contentWidth * 0.6, baseline: cursor + 9,
                     maxWidth: contentWidth * 0.4, alignRight: true)
            cursor += 13
            // Muster
            let text = sample(for: face)
            if let font {
                drawText(text, font: font, color: ink, x: left, baseline: cursor + CTFontGetAscent(font), maxWidth: contentWidth)
                cursor += max(lineH, size * 1.05)
            } else {
                drawText("(Schrift lässt sich nicht laden)", font: uiRegular, color: accent, x: left, baseline: cursor + 12, maxWidth: contentWidth)
                cursor += size
            }
            cursor += 6
            rule(at: cursor, color: light, width: 0.3)
            cursor += 6
        }
    }

    private func sample(for face: FontFace) -> String {
        let t = options.sampleText.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? (face.fullName.isEmpty ? face.postScriptName : face.fullName) : t
    }

    // MARK: Schriftmuster (eine Seite pro Familie)

    private func renderSpecimen() {
        let families = Dictionary(grouping: faces, by: \.family)
        let names = families.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for name in names {
            guard !stop, let list = families[name] else { return }
            let fam = FontFamily(name: name, faces: list.sorted { $0.styleSortKey < $1.styleSortKey })
            let rep = fam.representative
            let foundry = fam.foundry
            beginPage(title: name, subtitle: [rep.style, "\(list.count) Schnitt\(list.count == 1 ? "" : "e")", foundry.isEmpty ? nil : foundry]
                .compactMap { $0 }.joined(separator: " · "))
            guard !stop else { return }

            guard let big = FontCache.shared.font(for: rep, size: 64) else {
                drawText("(Schrift lässt sich nicht laden)", font: uiRegular, color: accent, x: left, baseline: cursor + 20, maxWidth: contentWidth)
                continue
            }
            // Großer Familienname
            cursor += 6
            drawText(name, font: big, color: ink, x: left, baseline: cursor + CTFontGetAscent(big), maxWidth: contentWidth)
            cursor += CTFontGetAscent(big) + CTFontGetDescent(big) + 14

            // Alphabet
            label("Alphabet")
            if let f = FontCache.shared.font(for: rep, size: 26) {
                for line in ["ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz", "ÄÖÜäöüß ÀÉÎÕÇñ ﬁﬂ"] {
                    drawText(line, font: f, color: ink, x: left, baseline: cursor + CTFontGetAscent(f), maxWidth: contentWidth, fit: true)
                    cursor += CTFontGetAscent(f) + CTFontGetDescent(f) + 4
                }
            }
            cursor += 8

            // Ziffern & Zeichen
            label("Ziffern & Zeichen")
            if let f = FontCache.shared.font(for: rep, size: 20) {
                drawText("0123456789  ½ ¼ ¾  € $ £ ¥ % ‰ & @ # § ¶ © ® ™", font: f, color: ink, x: left,
                         baseline: cursor + CTFontGetAscent(f), maxWidth: contentWidth, fit: true)
                cursor += CTFontGetAscent(f) + CTFontGetDescent(f) + 4
                drawText(". , : ; … ! ? ¿ ¡ ( ) [ ] { } / \\ | – — „ “ ” ‚ ‘ ’ « » ‹ › * + − × ÷ = ≠ ± < >", font: f, color: ink, x: left,
                         baseline: cursor + CTFontGetAscent(f), maxWidth: contentWidth, fit: true)
                cursor += CTFontGetAscent(f) + CTFontGetDescent(f) + 12
            }

            // Größenreihe
            label("Größenreihe")
            let text = sample(for: rep)
            for s in [8, 10, 12, 14, 18, 24, 36] as [CGFloat] {
                guard let f = FontCache.shared.font(for: rep, size: s) else { continue }
                let h = CTFontGetAscent(f) + CTFontGetDescent(f) + 3
                guard ensureSpace(h) else { return }
                drawText("\(Int(s)) pt", font: uiSmall, color: gray, x: left, baseline: cursor + CTFontGetAscent(f), maxWidth: 30)
                drawText(text, font: f, color: ink, x: left + 34, baseline: cursor + CTFontGetAscent(f), maxWidth: contentWidth - 34)
                cursor += h
            }
            cursor += 10

            // Fließtext in zwei Spalten
            if let f = FontCache.shared.font(for: rep, size: 9.5) {
                let colGap: CGFloat = 18
                let colW = (contentWidth - colGap) / 2
                let para = Self.paragraph
                let h1 = paragraphHeight(para, font: f, width: colW, leading: 13.5)
                if cursor + 16 + h1 <= contentBottom {
                    label("Fließtext 9,5/13,5 pt · 12/16 pt")
                    drawParagraph(para, font: f, x: left, top: cursor, width: colW, height: h1, leading: 13.5)
                    if let f2 = FontCache.shared.font(for: rep, size: 12) {
                        let h2 = min(paragraphHeight(para, font: f2, width: colW, leading: 16), contentBottom - cursor)
                        drawParagraph(para, font: f2, x: left + colW + colGap, top: cursor, width: colW, height: h2, leading: 16)
                        cursor += max(h1, h2) + 14
                    } else {
                        cursor += h1 + 14
                    }
                }
            }

            // Alle Schnitte
            if fam.faces.count > 1 || cursor + 40 < contentBottom {
                guard ensureSpace(40) else { return }
                label("Schnitte")
                for face in fam.faces {
                    guard let f = FontCache.shared.font(for: face, size: min(options.size, 28)) else { continue }
                    let h = CTFontGetAscent(f) + CTFontGetDescent(f) + 6
                    guard ensureSpace(h) else { return }
                    drawText(face.style, font: uiSmall, color: gray, x: left, baseline: cursor + CTFontGetAscent(f), maxWidth: 90)
                    drawText(text, font: f, color: ink, x: left + 96, baseline: cursor + CTFontGetAscent(f), maxWidth: contentWidth - 96)
                    cursor += h
                }
            }
        }
    }

    private func label(_ s: String) {
        guard ensureSpace(30) else { return }
        drawText(s.uppercased(), font: uiSmall, color: accent, x: left, baseline: cursor + 7, maxWidth: contentWidth, kern: 0.8)
        cursor += 13
    }

    static let paragraph = """
    Typografie ist die Kunst, Sprache sichtbar zu machen. Eine gute Schrift tritt hinter den Inhalt zurück und trägt ihn doch: Sie bestimmt Rhythmus, Grauwert und Ton eines Textes. Zwischen Buchstaben, Wörtern und Zeilen entsteht ein Gefüge aus Form und Gegenform, das den Lesefluss lenkt. Der Satz verlangt Sorgfalt im Detail – richtige Anführungszeichen „so“ und »so«, echte Gedankenstriche – und Ziffern, die zur Umgebung passen: 1234567890. Franz jagt im komplett verwahrlosten Taxi quer durch Bayern, während zwölf Boxkämpfer Victor quer über den großen Sylter Deich jagen.
    """

    // MARK: Zeichensatz

    private static let charsetCap = 3000

    private func renderCharset() {
        let cols = 12
        let cell = contentWidth / CGFloat(cols)
        let cellH = cell * 1.12
        for face in faces {
            guard !stop else { return }
            let title = face.fullName.isEmpty ? face.postScriptName : face.fullName
            guard let probe = FontCache.shared.font(for: face, size: 12) else {
                beginPage(title: title, subtitle: "Zeichensatz")
                drawText("(Schrift lässt sich nicht laden)", font: uiRegular, color: accent, x: left, baseline: cursor + 20, maxWidth: contentWidth)
                continue
            }
            let chars = Self.characters(of: probe)
            let shown = Array(chars.prefix(Self.charsetCap))
            beginPage(title: title, subtitle: "Zeichensatz · \(chars.count) Zeichen · \(CTFontGetGlyphCount(probe)) Glyphen")
            guard !stop, let glyphFont = FontCache.shared.font(for: face, size: cell * 0.5) else { return }
            let ascent = CTFontGetAscent(glyphFont), descent = CTFontGetDescent(glyphFont)
            var col = 0
            for scalar in shown {
                if col == 0 { guard ensureSpace(cellH) else { return } }
                let x = left + CGFloat(col) * cell
                // Zelle
                ctx.setStrokeColor(light)
                ctx.setLineWidth(0.3)
                ctx.stroke(CGRect(x: x, y: y(cursor + cellH), width: cell, height: cellH))
                // Glyphe zentriert
                let s = String(Character(scalar))
                let line = makeLine(s, font: glyphFont, color: ink)
                let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let glyphArea = cellH - 11
                let baseline = cursor + 3 + (glyphArea - (ascent + descent)) / 2 + ascent
                ctx.textPosition = CGPoint(x: x + (cell - w) / 2, y: y(baseline))
                CTLineDraw(line, ctx)
                // Code
                drawText(String(format: "%04X", scalar.value), font: uiSmall, color: gray, x: x, baseline: cursor + cellH - 3,
                         maxWidth: cell, center: true)
                col += 1
                if col == cols { col = 0; cursor += cellH }
            }
            if col != 0 { cursor += cellH }
            if chars.count > shown.count, ensureSpace(20) {
                drawText("… und \(chars.count - shown.count) weitere Zeichen", font: uiRegular, color: gray, x: left,
                         baseline: cursor + 14, maxWidth: contentWidth)
            }
        }
    }

    /// Alle belegten Unicode-Zeichen (ohne Steuer- und Leerzeichen).
    static func characters(of font: CTFont) -> [Unicode.Scalar] {
        let set = CTFontCopyCharacterSet(font) as CharacterSet
        var result: [Unicode.Scalar] = []
        for plane: UInt8 in 0...16 where set.hasMember(inPlane: plane) {
            let start = UInt32(plane) << 16
            for v in start..<(start + 0x10000) {
                guard let s = Unicode.Scalar(v), set.contains(s) else { continue }
                if s.properties.generalCategory == .control || s.properties.generalCategory == .format
                    || s.properties.generalCategory == .spaceSeparator || s.properties.generalCategory == .lineSeparator { continue }
                result.append(s)
            }
        }
        return result
    }

    // MARK: Text zeichnen

    private func makeLine(_ s: String, font: CTFont, color: CGColor, kern: CGFloat = 0) -> CTLine {
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        if kern != 0 { attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = kern }
        return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    }

    /// Eine Zeile zeichnen. `fit`: bei Überlänge verkleinern statt abschneiden.
    private func drawText(_ s: String, font: CTFont, color: CGColor, x: CGFloat, baseline: CGFloat, maxWidth: CGFloat,
                          alignRight: Bool = false, center: Bool = false, fit: Bool = false, kern: CGFloat = 0) {
        guard !s.isEmpty, pageOpen else { return }
        var line = makeLine(s, font: font, color: color, kern: kern)
        var width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if width > maxWidth {
            if fit {
                let scaled = CTFontCreateCopyWithAttributes(font, CTFontGetSize(font) * maxWidth / width * 0.995, nil, nil)
                line = makeLine(s, font: scaled, color: color, kern: kern)
            } else {
                let token = makeLine("…", font: font, color: color)
                line = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, token) ?? line
            }
            width = min(maxWidth, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }
        var px = x
        if alignRight { px = x + maxWidth - width } else if center { px = x + (maxWidth - width) / 2 }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: px, y: y(baseline))
        CTLineDraw(line, ctx)
    }

    private func paragraphString(_ s: String, font: CTFont, leading: CGFloat) -> NSAttributedString {
        var lh = leading
        let style = withUnsafePointer(to: &lh) { p -> CTParagraphStyle in
            let settings = [
                CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: p),
                CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: p),
            ]
            return CTParagraphStyleCreate(settings, settings.count)
        }
        return NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ])
    }

    private func paragraphHeight(_ s: String, font: CTFont, width: CGFloat, leading: CGFloat) -> CGFloat {
        let fs = CTFramesetterCreateWithAttributedString(paragraphString(s, font: font, leading: leading))
        return ceil(CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRange(), nil,
                                                                  CGSize(width: width, height: .greatestFiniteMagnitude), nil).height)
    }

    private func drawParagraph(_ s: String, font: CTFont, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, leading: CGFloat) {
        guard pageOpen, height > 0 else { return }
        let fs = CTFramesetterCreateWithAttributedString(paragraphString(s, font: font, leading: leading))
        let path = CGPath(rect: CGRect(x: x, y: y(top + height), width: width, height: height), transform: nil)
        let frame = CTFramesetterCreateFrame(fs, CFRange(), path, nil)
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
    }

    // MARK: UI-Schrift

    static func uiFont(_ size: CGFloat, bold: Bool) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        return base
    }
}
