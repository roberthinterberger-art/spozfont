import SwiftUI
import CoreText

// MARK: - Lesen der Feature-Tags (GSUB/GPOS FeatureList)

/// Liest die OpenType-Feature-Tags einer Schrift aus den Tabellen GSUB und GPOS.
/// Kleiner, defensiver Big-Endian-Parser – liest nie über das Tabellenende hinaus.
enum OpenTypeFeatureReader {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: [String]] = [:]

    static func tags(for face: FontFace) -> [String] {
        lock.lock()
        if let hit = cache[face.id] { lock.unlock(); return hit }
        lock.unlock()
        var result: [String] = []
        if let font = FontCache.shared.font(for: face, size: 12) { result = tags(for: font) }
        lock.lock()
        cache[face.id] = result
        lock.unlock()
        return result
    }

    static func tags(for font: CTFont) -> [String] {
        var set = Set<String>()
        for table: UInt32 in [0x4753_5542 /* GSUB */, 0x4750_4F53 /* GPOS */] {
            guard let data = CTFontCopyTable(font, CTFontTableTag(table), []) as Data? else { continue }
            set.formUnion(featureTags(in: data))
        }
        return set.sorted()
    }

    /// Header: u16 major, u16 minor, Offset16 scriptList, Offset16 featureList, …
    /// FeatureList: u16 count, dann count × (Tag[4], Offset16).
    static func featureTags(in data: Data) -> [String] {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [String] in
            let n = raw.count
            func u16(_ o: Int) -> Int? {
                guard o >= 0, o + 2 <= n else { return nil }
                return Int(raw[o]) << 8 | Int(raw[o + 1])
            }
            guard let major = u16(0), major == 1,
                  let listOffset = u16(6), listOffset > 0,
                  let count = u16(listOffset) else { return [] }
            var tags: [String] = []
            var seen = Set<String>()
            for i in 0..<min(count, 4096) {
                let rec = listOffset + 2 + i * 6
                guard rec + 6 <= n else { break }
                let bytes = (0..<4).map { raw[rec + $0] }
                guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }),
                      let tag = String(bytes: bytes, encoding: .ascii) else { continue }
                if seen.insert(tag).inserted { tags.append(tag) }
            }
            return tags
        }
    }
}

// MARK: - Katalog mit deutschen Namen

enum OpenTypeFeatureCatalog {
    enum Group: String, CaseIterable {
        case ligatures = "Ligaturen"
        case letters = "Buchstaben"
        case figures = "Ziffern"
        case position = "Position"
        case stylistic = "Stilsets"
        case variants = "Zeichenvarianten"
        case spacing = "Abstand"
        case other = "Weitere"
    }

    /// Vom Textsystem standardmäßig eingeschaltet.
    static let defaultOn: Set<String> = ["liga", "clig", "calt", "kern", "ccmp", "locl", "mark", "mkmk", "rlig", "rvrn", "curs", "dist"]

    /// Technische Features, die man nicht sinnvoll umschalten kann (werden nur aufgelistet).
    static let technical: Set<String> = [
        "ccmp", "locl", "mark", "mkmk", "rlig", "rvrn", "curs", "dist", "aalt", "init", "medi", "fina", "isol",
        "med2", "fin2", "fin3", "abvm", "blwm", "abvs", "blws", "akhn", "rphf", "pref", "half", "pres", "psts",
        "haln", "nukt", "cjct", "vatu", "blwf", "abvf", "pstf", "rkrf", "ljmo", "vjmo", "tjmo", "vert", "vrt2",
        "vkrn", "vpal", "vhal", "valt", "size", "rclt", "stch", "dtls", "flac", "ssty", "mset", "numr", "dnom",
    ]

    private static let names: [String: (String, Group)] = [
        "liga": ("Ligaturen", .ligatures),
        "dlig": ("Seltene Ligaturen", .ligatures),
        "clig": ("Kontextbezogene Ligaturen", .ligatures),
        "hlig": ("Historische Ligaturen", .ligatures),
        "calt": ("Kontextbezogene Varianten", .letters),
        "smcp": ("Kapitälchen", .letters),
        "c2sc": ("Versalien zu Kapitälchen", .letters),
        "pcap": ("Petite Caps", .letters),
        "c2pc": ("Versalien zu Petite Caps", .letters),
        "unic": ("Unicase", .letters),
        "case": ("Versalformen (Satzzeichen)", .letters),
        "swsh": ("Schwungbuchstaben", .letters),
        "cswh": ("Kontext-Schwungbuchstaben", .letters),
        "salt": ("Stilvarianten", .letters),
        "titl": ("Titelformen", .letters),
        "hist": ("Historische Formen", .letters),
        "nalt": ("Alternative Notation", .letters),
        "ornm": ("Ornamente", .letters),
        "rand": ("Zufällige Varianten", .letters),
        "lnum": ("Versalziffern", .figures),
        "onum": ("Mediävalziffern", .figures),
        "tnum": ("Tabellenziffern", .figures),
        "pnum": ("Proportionalziffern", .figures),
        "zero": ("Null mit Schrägstrich", .figures),
        "frac": ("Brüche", .figures),
        "afrc": ("Brüche (gestapelt)", .figures),
        "sups": ("Hochgestellt", .position),
        "subs": ("Tiefgestellt", .position),
        "sinf": ("Wissenschaftlich tiefgestellt", .position),
        "ordn": ("Ordinalzeichen", .position),
        "kern": ("Unterschneidung (Kerning)", .spacing),
        "cpsp": ("Versalabstand", .spacing),
        "palt": ("Proportionale Breiten", .spacing),
        "halt": ("Halbe Breiten", .spacing),
        "fwid": ("Volle Breite", .spacing),
        "hwid": ("Halbe Breite", .spacing),
        "pwid": ("Proportionale Breite", .spacing),
        "lfbd": ("Linker Randausgleich", .spacing),
        "rtbd": ("Rechter Randausgleich", .spacing),
        "opbd": ("Optischer Randausgleich", .spacing),
        "smpl": ("Vereinfachte Formen", .other),
        "trad": ("Traditionelle Formen", .other),
        "jp78": ("JIS78-Formen", .other),
        "jp83": ("JIS83-Formen", .other),
        "jp90": ("JIS90-Formen", .other),
        "jp04": ("JIS2004-Formen", .other),
        "expt": ("Expertenformen", .other),
        "ruby": ("Ruby-Formen", .other),
        "mgrk": ("Mathematisches Griechisch", .other),
        "dnom": ("Nenner", .figures),
        "numr": ("Zähler", .figures),
    ]

    static func name(_ tag: String) -> String {
        if let n = names[tag] { return n.0 }
        if let n = numberedSuffix(tag, prefix: "ss") { return "Stilset \(n)" }
        if let n = numberedSuffix(tag, prefix: "cv") { return "Zeichenvariante \(n)" }
        return tag
    }

    static func group(_ tag: String) -> Group {
        if let n = names[tag] { return n.1 }
        if numberedSuffix(tag, prefix: "ss") != nil { return .stylistic }
        if numberedSuffix(tag, prefix: "cv") != nil { return .variants }
        return .other
    }

    private static func numberedSuffix(_ tag: String, prefix: String) -> Int? {
        guard tag.hasPrefix(prefix), tag.count == 4 else { return nil }
        return Int(tag.dropFirst(2))
    }
}

// MARK: - Bedienelement

/// Umschalter für die OpenType-Features der gewählten Schnitte (Vereinigungsmenge).
struct FeatureControls: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]

    private var allTags: [String] {
        var set = Set<String>()
        for f in faces.prefix(40) { set.formUnion(OpenTypeFeatureReader.tags(for: f)) }
        return set.sorted()
    }

    var body: some View {
        let tags = allTags
        let toggleable = tags.filter { !OpenTypeFeatureCatalog.technical.contains($0) }
        let technical = tags.filter { OpenTypeFeatureCatalog.technical.contains($0) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("OpenType-Features").font(.headline)
                Spacer()
                Button("Zurücksetzen") { model.features = [:] }
                    .disabled(model.features.isEmpty)
            }
            if tags.isEmpty {
                Text("Diese Schrift enthält keine OpenType-Features (GSUB/GPOS).")
                    .foregroundStyle(.secondary).font(.callout)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(OpenTypeFeatureCatalog.Group.allCases, id: \.self) { group in
                            let items = toggleable.filter { OpenTypeFeatureCatalog.group($0) == group }
                            if !items.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(group.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    ForEach(items, id: \.self) { tag in
                                        Toggle(isOn: Binding(get: { model.isFeatureOn(tag) },
                                                             set: { model.setFeature(tag, $0) })) {
                                            HStack {
                                                Text(OpenTypeFeatureCatalog.name(tag))
                                                Spacer()
                                                Text(tag).font(.caption.monospaced()).foregroundStyle(.tertiary)
                                            }
                                        }
                                        .toggleStyle(.checkbox)
                                    }
                                }
                            }
                        }
                        if !technical.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Technisch (immer aktiv)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text(technical.joined(separator: " · ")).font(.caption.monospaced()).foregroundStyle(.tertiary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 420)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
