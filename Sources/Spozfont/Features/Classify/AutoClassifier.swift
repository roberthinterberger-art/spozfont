import CoreText
import Foundation

/// Ordnet Schriften automatisch einer Klasse zu – durch Messen typografischer Merkmale am gerenderten Schriftbild:
///   • Symbol:          keine normalen Buchstaben
///   • Monospace:       alle Zeichen gleich breit
///   • Dekorativ:       Kontur-/Schatten-/Inline-Schrift (das „o“ besteht aus vielen Linien)
///   • Schreibschrift:  die Buchstaben in „minimum“ hängen zusammen
///   • Serifenlos:      „I“ und „H“ werden an den Enden nicht breiter
///   • Egyptienne:      dicke Serifen bei wenig Strichkontrast
///   • Serif:           Serifen mit Strichkontrast
/// Reihenfolge: 1. mitgelieferte Liste bekannter Schriften (Wikipedia + Google Fonts, `typeclasses.json`, nur exakte Namen),
/// 2. eindeutige Hinweise im Namen („Sans“, „Slab“, „Script“, „Fraktur“ …),
/// 3. Messung am Schriftbild. Fehler korrigiert man von Hand (Rechtsklick → Klassifikation).
enum AutoClassifier {

    // MARK: 1. Namenshinweise

    /// Name als Wortfolge mit Leerzeichen am Rand: „MonolineScriptMT-Bold“ → „ monoline script mt bold “.
    static func spacedWords(_ name: String) -> String {
        let split = name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "[^A-Za-z0-9äöüÄÖÜß]+", with: " ", options: .regularExpression)
        return " " + split.lowercased() + " "
    }

    static func nameHint(_ family: String) -> FontClass? {
        let n = spacedWords(family)
        func has(_ words: [String]) -> Bool { words.contains { n.contains($0) } }
        if has(["fraktur", "gotisch", "textura", "schwabacher", "blackletter", "old english", "rotunda"]) { return .blackletter }
        if has(["dingbat", "wingding", "ornament", "zierrat", "bordure", "border", "pictogram", "piktogramm", " pi ", "arrows", "symbols", "emoji"]) { return .symbol }
        if has([" mono ", " monospace ", " monospaced ", " code "]) { return .mono }   // nur ganze Wörter („Monoline“ ≠ Mono)
        if has(["slab", "egyptienne", "egyptian"]) { return .slab }
        if has(["script", "brush", "handwriting", "kalligraf", "calligraph", "schreibschrift"]) { return .script }
        if has([" sans ", "sans serif", "grotesk", "grotesque", "gothic"]) && !has(["serif ", " serif"]) || has(["sans serif"]) { return .sans }
        if has(["antiqua"]) { return .serif }
        if has(["stencil", "outline", "shadow", "inline", "contour", "kontur"]) { return .display }
        return nil
    }

    // MARK: Antiqua-Untergruppen (DIN 16518)

    static func serifGroupByName(_ family: String) -> FontClass? {
        let n = spacedWords(family)
        // Lange, eindeutige Namen dürfen Teil eines Worts sein; kurze nur als ganzes Wort („bell“ ≠ Isabella)
        func has(_ w: [String]) -> Bool { w.contains { $0.count >= 6 ? n.contains($0) : n.contains(" \($0) ") } }
        if has(["century old", "century os"]) || n.contains(" century old") { return .serifRenaissance }
        if has(["bodoni", "didot", "walbaum", "century", "modern no", "modern 20", "torino", "scotch", "normande", "firmin", "didone",
                "klassizist", "classicist", "fenice", "basilia", "onyx", "corvinus", "zentenar", "egmont", "bulmer", "craw modern"]) { return .serifClassicist }
        if has(["times", "baskerville", "caslon", "janson", "georgia", "fournier", "bell", "ehrhardt", "concorde", "imprint", "kis",
                "fleischmann", "transitional", "fairfield", "caledonia", "corona", "excelsior", "lyon",
                "van dijck", "fry", "binny", "electra", "cheltenham", "perpetua", "joanna", "spectrum", "dutch"]) { return .serifBaroque }
        if has(["garamond", "garamont", "bembo", "sabon", "jenson", "centaur", "palatino", "minion", "aldus", "goudy old", "goudy oldstyle",
                "plantin", "poliphilus", "dante", "galliard", "granjon", "berling", "mediaeval", "renaissance", "weiss", "simoncini",
                "aldine", "cloister", "kennerley", "golden type", "venezian", "venetian", "trinité", "trinite", "arno", "manutius",
                "vendome", "vendôme", "schneidler", "palatin"]) { return .serifRenaissance }
        return nil
    }

    /// Achse und Kontrast am „o“: schräge Achse = Renaissance, senkrecht + sehr kontrastreich = Klassizistisch, sonst Barock.
    static func serifGroupByShape(_ faces: [FontFace]) -> FontClass? {
        for f in candidates(faces) {
            guard let ds = CTFontManagerCreateFontDescriptorsFromURL(f.url as CFURL) as? [CTFontDescriptor], f.index < ds.count,
                  let O = Bitmap(CTFontCreateWithFontDescriptor(ds[f.index], 300, nil), "o") else { continue }
            let cy = O.base + (O.h - 3 - O.base) / 2, cx = O.w / 2
            var th: [(Double, Double)] = []
            for deg in stride(from: 0.0, to: 180.0, by: 3.0) {
                let a = deg * .pi / 180
                func thick(_ sgn: Double) -> Double {
                    var r = 0.0, inInk = false, start = 0.0
                    while r < Double(max(O.w, O.h)) {
                        let ink = O.at(Int((Double(cx) + sgn * r * cos(a)).rounded()), Int((Double(cy) + sgn * r * sin(a)).rounded()))
                        if ink && !inInk { inInk = true; start = r } else if !ink && inInk { return r - start }
                        r += 0.5
                    }
                    return 0
                }
                th.append((deg, (thick(1) + thick(-1)) / 2))
            }
            let valid = th.filter { $0.1 > 0 }
            guard valid.count > 40, let mn = valid.min(by: { $0.1 < $1.1 }), let mx = valid.max(by: { $0.1 < $1.1 }), mn.1 > 0 else { continue }
            let contrast = log(mx.1 / mn.1)
            guard contrast > 0.5 else { return nil }              // kaum Kontrast: keine sichere Aussage
            // Achse = Mitte der dünnen Zone (bis 25 % über dem Minimum), als Abweichung von der Senkrechten
            var sx = 0.0, sy = 0.0
            for (d, t) in valid where t <= mn.1 + (mx.1 - mn.1) * 0.25 {
                let w = 1 / max(t, 0.5); sx += w * cos(2 * d * .pi / 180); sy += w * sin(2 * d * .pi / 180)
            }
            var axis = atan2(sy, sx) * 180 / .pi / 2
            if axis < 0 { axis += 180 }
            let tilt = axis - 90
            if contrast >= 1.6 && abs(tilt) <= 2 { return .serifClassicist }
            if tilt >= 7 { return .serifRenaissance }
            if abs(tilt) <= 4 && contrast >= 0.9 && contrast < 1.6 { return .serifBaroque }
            return nil                                            // unklar → bleibt „Serif“
        }
        return nil
    }

    // MARK: 2. Liste bekannter Schriften

    /// Klasse aus der Liste: zuerst exakter Name, dann der bereinigte – doppeldeutige bereinigte Namen zählen nicht.
    static func knownClass(_ family: String) -> FontClass? {
        knownExact[exactKey(family)] ?? knownClasses[normalizedName(family)]
    }

    static func exactKey(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ä", with: "ae").replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue").replacingOccurrences(of: "ß", with: "ss")
            .filter { $0.isLetter || $0.isNumber }
    }

    static let knownExact: [String: FontClass] = {
        var out: [String: FontClass] = [:]
        for (name, c) in rawKnown { if let cls = FontClass(rawValue: c) { out[exactKey(name)] = cls } }
        return out
    }()

    private static let rawKnown: [String: String] = {
        let override = ProcessInfo.processInfo.environment["SPOZFONT_TYPECLASSES"].map(URL.init(fileURLWithPath:))
        guard let url = override ?? Bundle.main.url(forResource: "typeclasses", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return raw
    }()

    static let knownClasses: [String: FontClass] = {
        var out: [String: FontClass] = [:], ambiguous = Set<String>()
        for (name, c) in rawKnown {
            let k = normalizedName(name)
            guard k.count >= 3, let cls = FontClass(rawValue: c) else { continue }
            if let o = out[k], o != cls { ambiguous.insert(k) } else { out[k] = cls }
        }
        for k in ambiguous { out[k] = nil }   // z. B. „Cloister“ (Serif) vs. „Cloister Black“ (Fraktur)
        return out
    }()

    private static let suffixWords: Set<String> = ["std", "pro", "lt", "mt", "bt", "itc", "ef", "bq", "com", "ltd", "ot", "otf", "tt", "ttf", "ps", "ce", "cy",
        "regular", "roman", "book", "plain", "normal", "medium", "light", "bold", "black", "heavy", "italic", "condensed", "cond", "cn",
        "extended", "ext", "narrow", "wide", "display", "text", "caption", "headline", "poster", "d", "t", "p", "a", "ag", "urw",
        "monotype", "linotype", "adobe", "bitstream", "berthold", "bauer", "tf", "sh", "fb", "sb", "ff", "nf", "bv", "aoe", "let",
        "wgl", "x", "sc", "osf", "expert", "alt"]

    /// Name ohne Hersteller-/Stil-Zusätze: „ITC Avant Garde Gothic Std“ → „avantgardegothic“.
    static func normalizedName(_ name: String) -> String {
        var s = name.lowercased().replacingOccurrences(of: "&", with: "and")
            .replacingOccurrences(of: "ä", with: "ae").replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue").replacingOccurrences(of: "ß", with: "ss")
        s = s.replacingOccurrences(of: "[_\\-\\.]", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(of: "(\\D)(\\d+)$", with: "$1", options: .regularExpression)
        let words = s.split(separator: " ").map(String.init).filter { !suffixWords.contains($0) }
        return words.joined()
    }


    /// Klassen für Familien berechnen. `faces` = alle Schnitte, `families` = welche Familien.
    static func classify(families: [String], faces: [FontFace], progress: @escaping @Sendable (Int, Int) -> Void) async -> [String: FontClass] {
        let byFamily = Dictionary(grouping: faces, by: \.family)
        let work = families.compactMap { name -> (String, [FontFace])? in
            guard let fs = byFamily[name] else { return nil }
            return (name, candidates(fs))
        }
        return await Task.detached(priority: .userInitiated) {
            var out: [String: FontClass] = [:]
            let lock = NSLock()
            var done = 0
            DispatchQueue.concurrentPerform(iterations: work.count) { i in
                let fs = work[i].1
            var c = knownClass(work[i].0) ?? nameHint(work[i].0)
                ?? classify(candidates: fs, italicOnly: !(byFamily[work[i].0] ?? []).contains { !$0.italic })
            // Serif/Antiqua genauer: Renaissance, Barock oder Klassizistisch (bleibt „Serif“, wenn unklar)
            if c == .serif { c = serifGroupByName(work[i].0) ?? serifGroupByShape(fs) ?? .serif }
                lock.lock()
                if let c { out[work[i].0] = c }
                done += 1
                let d = done
                lock.unlock()
                if d % 50 == 0 || d == work.count { progress(d, work.count) }
            }
            return out
        }.value
    }

    /// Typische Textschnitte zuerst (Regular, nicht kursiv, keine Expert-/Ornament-Schnitte).
    static func candidates(_ faces: [FontFace]) -> [FontFace] {
        // Zusatzschnitte ohne normales Schriftbild meiden; Kapitälchen, schmale, Poster- und Caption-Varianten nachrangig
        let bad = ["expert", "expt", "ornament", "dingbat", "phonetic", "math", "symbol", "swash", "alternate", "fraction", "euro", "logo", "pi ", "caps exp"]
        let variant = ["sc", "smallcap", "smallcaps", "caps", "cn", "cond", "condensed", "compressed", "comp", "narrow", "capt", "caption",
                       "poster", "display", "titling", "headline", "inline", "outline", "shadow", "extended", "ext", "wide"]
        func tokens(_ f: FontFace) -> Set<String> {
            let style = f.postScriptName.split(separator: "-").dropFirst().joined(separator: " ") + " " + f.style
            let spaced = style.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            return Set(spaced.lowercased().split { !$0.isLetter }.map(String.init))
        }
        return faces.filter { !$0.needsConversionForPreview }.sorted { a, b in
            func k(_ f: FontFace) -> Int {
                let n = (f.postScriptName + " " + f.style).lowercased()
                let t = tokens(f)
                return (bad.contains { n.contains($0) } ? 5000 : 0) + (t.isDisjoint(with: variant) ? 0 : 2000)
                    + (f.italic ? 1000 : 0) + abs(f.weightClass - 400) + abs(f.widthClass - 5) * 100
            }
            return k(a) < k(b)
        }
        .prefix(4).map { $0 }
    }

    /// Bis zu 4 Schnitte probieren: der erste mit normalen Buchstaben entscheidet.
    static func classify(candidates: [FontFace], italicOnly: Bool = false) -> FontClass? {
        var symbol = false, readable = false
        for f in candidates {
            guard let ds = CTFontManagerCreateFontDescriptorsFromURL(f.url as CFURL) as? [CTFontDescriptor], f.index < ds.count else { continue }
            let font = CTFontCreateWithFontDescriptor(ds[f.index], 200, nil)
            readable = true
            switch measure(font) {
            case .symbol: symbol = true; continue
            case .fixed(let c): return c
            case .features(let m):
                let c = decide(m)
                // Familien nur aus schrägen Schnitten ohne Serifen: meist Schreibschriften mit getrennten Buchstaben (z. B. Coronet)
                if italicOnly && (c == .sans || c == .display) && m.contrast > 0.4 { return .script }
                return c
            case .none: continue
            }
        }
        // Lesbar, aber nicht messbar (kein „I“/„H“ in normaler Form) – meist Ornament- oder Spezialschriften
        return symbol ? .symbol : (readable ? .display : nil)
    }

    // MARK: Regeln

    struct Metrics { var serif: Double; var slab: Double; var contrast: Double; var gaps: Double; var oRuns: Int }

    static func decide(_ m: Metrics) -> FontClass {
        if m.oRuns > 4 { return .display }                          // Kontur-, Schatten-, Inline-Schriften
        if m.gaps <= 0.34 { return .script }                        // Buchstaben hängen zusammen
        if m.serif < 1.4 { return .sans }
        if m.slab >= 0.55 && m.contrast < 0.7 { return .slab }      // dicke Serifen, wenig Kontrast
        return .serif
    }

    // MARK: Messen

    enum Measurement { case symbol, fixed(FontClass), features(Metrics), none }

    static func measure(_ font: CTFont) -> Measurement {
        let lower = Array("abcdefghijklmnopqrstuvwxyz".utf16), upper = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf16)
        var gl = [CGGlyph](repeating: 0, count: 26), gu = gl
        CTFontGetGlyphsForCharacters(font, lower, &gl, 26)
        CTFontGetGlyphsForCharacters(font, upper, &gu, 26)
        let nl = gl.filter { $0 != 0 }.count, nu = gu.filter { $0 != 0 }.count
        if nl < 5 && nu < 5 { return .symbol }
        // Monospace: viele unterschiedlich breite Zeichen haben dieselbe Breite
        let probe = Array("iImMW.,ao".utf16)
        var gm = [CGGlyph](repeating: 0, count: probe.count)
        CTFontGetGlyphsForCharacters(font, probe, &gm, probe.count)
        var adv = [CGSize](repeating: .zero, count: probe.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, gm, &adv, probe.count)
        if gm.allSatisfy({ $0 != 0 }), adv[0].width > 1, adv.allSatisfy({ abs($0.width - adv[0].width) < 0.5 }) { return .fixed(.mono) }
        let useLower = nl >= 20

        // Serifen am großen „I“ (oben UND unten – das kleine „l“ hat oft einen Schwung)
        guard let I = Bitmap(font, "I") else { return .none }
        let bot = I.base, top = I.h - 3, gh = max(1, top - bot)
        let stem = Double(max(1, (0..<5).map { I.maxRun(row: bot + gh * (35 + $0 * 6) / 100) }.sorted()[2]))
        let band = max(2, gh / 30)
        let footB = Double((1...band).map { I.extent(row: bot + $0) }.max() ?? 0)
        let footT = Double((1...band).map { I.extent(row: top - $0) }.max() ?? 0)
        var serif = min(footB, footT) / stem
        var serifH = 0
        for y in bot..<max(bot + 1, bot + gh / 3) {
            if Double(I.extent(row: y)) > stem * 1.25 { serifH += 1 } else if y > bot + 2 { break }
        }
        let slab = Double(serifH) / stem
        // Gegenprobe am „H“: Verdana & Co. haben nur am „I“ Querbalken
        if let H = Bitmap(font, "H") {
            let hb = H.base, hh = max(1, H.h - 3 - hb)
            let hstem = Double(max(1, H.runs(row: hb + hh * 30 / 100).map(\.1).min() ?? 1))
            let hfoot = Double((1...max(2, hh / 30)).map { H.runs(row: hb + $0).map(\.1).min() ?? 0 }.max() ?? 0)
            serif = min(serif, hfoot / hstem)
        }
        // Strichkontrast und Linienzahl am „o“
        var contrast = 0.0, oRuns = 2
        if let O = Bitmap(font, useLower ? "o" : "O") {
            let midY = O.base + (O.h - 3 - O.base) / 2
            let rr = O.runs(row: midY), cr = O.colRuns(col: O.w / 2)
            oRuns = rr.count
            if rr.count >= 2, cr.count >= 2 {
                let v = Double(min(rr.first!.1, rr.last!.1)), h = Double(min(cr.first!.1, cr.last!.1))
                contrast = log(max(v, h) / max(1, min(v, h)))
            }
        }
        // Verbundenheit: Lücken zwischen den Buchstaben von „minimum“
        var gaps = 1.0
        if let M = Bitmap(font, useLower ? "minimum" : "MINIMUM") {
            var inGap = false, g = 0
            for x in 0..<M.w {
                let ink = (0..<M.h).contains { M.at(x, $0) }
                if !ink && !inGap { g += 1; inGap = true } else if ink { inGap = false }
            }
            gaps = Double(g - 1) / 6
        }
        return .features(Metrics(serif: min(serif, 4), slab: min(slab, 3), contrast: min(contrast, 3), gaps: gaps, oRuns: oRuns))
    }

    /// Schwarz-Weiß-Bild eines Textes. y = 0 unten, `base` = Grundlinie.
    struct Bitmap {
        let w: Int, h: Int, base: Int
        let px: [Bool]

        init?(_ font: CTFont, _ text: String) {
            let attr = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let line = CTLineCreateWithAttributedString(attr)
            let b = CTLineGetImageBounds(line, nil)
            guard b.width > 2, b.height > 2, b.width < 5000, b.height < 2000 else { return nil }
            let w = Int(ceil(b.width)) + 4, h = Int(ceil(b.height)) + 4
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.textPosition = CGPoint(x: 2 - b.minX, y: 2 - b.minY)
            CTLineDraw(line, ctx)                                   // schwarz auf weiß
            guard let data = ctx.data else { return nil }
            let p = data.bindMemory(to: UInt8.self, capacity: w * h)
            var px = [Bool](repeating: false, count: w * h)
            for y in 0..<h { for x in 0..<w { px[y * w + x] = p[(h - 1 - y) * w + x] < 128 } }
            self.w = w; self.h = h; self.px = px
            self.base = max(0, min(h - 2, Int((2 - b.minY).rounded())))
        }

        func at(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && px[y * w + x] }

        /// Tintenläufe (Start, Länge) in einer Zeile.
        func runs(row y: Int) -> [(Int, Int)] {
            guard y >= 0 && y < h else { return [] }
            var r: [(Int, Int)] = [], s = -1
            for x in 0..<w {
                if px[y * w + x] { if s < 0 { s = x } } else if s >= 0 { r.append((s, x - s)); s = -1 }
            }
            if s >= 0 { r.append((s, w - s)) }
            return r
        }

        func colRuns(col x: Int) -> [(Int, Int)] {
            guard x >= 0 && x < w else { return [] }
            var r: [(Int, Int)] = [], s = -1
            for y in 0..<h {
                if px[y * w + x] { if s < 0 { s = y } } else if s >= 0 { r.append((s, y - s)); s = -1 }
            }
            if s >= 0 { r.append((s, h - s)) }
            return r
        }

        func maxRun(row y: Int) -> Int { runs(row: y).map(\.1).max() ?? 0 }

        func extent(row y: Int) -> Int {
            let r = runs(row: y)
            guard let a = r.first, let z = r.last else { return 0 }
            return z.0 + z.1 - a.0
        }
    }
}
