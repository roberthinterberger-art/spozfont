import Foundation
import CoreText

/// Liest Schriftdateien ein (CoreText, ohne sie zu aktivieren) und hält einen Index auf der Platte,
/// damit beim Start nichts neu gelesen werden muss.
enum FontScanner {
    static let fontExtensions: Set<String> = ["otf", "ttf", "ttc", "otc", "dfont", "woff", "woff2", "pfb", "pfa", "suit"]

    // MARK: Index (Cache auf der Platte)

    struct IndexEntry: Codable, Sendable {
        let size: Int64
        let modified: Double
        let faces: [FontFace]   // leer = nicht lesbar
        var kind: String? = nil // Mac-Dateityp bei Dateien ohne Endung („FFIL“ Koffer, „LWFN“ PostScript-Druckerschrift)
    }

    static var supportDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spozfont", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static var indexURL: URL { supportDir.appendingPathComponent("index-v3.json") }

    static func loadIndex() -> [String: IndexEntry] {
        guard let data = try? Data(contentsOf: indexURL),
              let idx = try? JSONDecoder().decode([String: IndexEntry].self, from: data) else { return [:] }
        return idx
    }

    static func saveIndex(_ idx: [String: IndexEntry]) {
        guard let data = try? JSONEncoder().encode(idx) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    // MARK: Dateien finden

    struct FileInfo: Sendable { let path: String; let size: Int64; let modified: Double; var kind: String? = nil }

    /// Alle Schriftdateien unter den Wurzelordnern (rekursiv, Pakete werden nicht betreten).
    static func enumerate(roots: [String]) -> [FileInfo] {
        var result: [FileInfo] = []
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileSizeKey, .contentModificationDateKey]
        for root in roots {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {   // einzelne Datei als Quelle
                let url = URL(fileURLWithPath: root)
                if let v = try? url.resourceValues(forKeys: Set(keys)), seen.insert(url.standardizedFileURL.path).inserted {
                    result.append(FileInfo(path: url.standardizedFileURL.path, size: Int64(v.totalFileSize ?? 0),
                                           modified: v.contentModificationDate?.timeIntervalSince1970 ?? 0))
                }
                continue
            }
            guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in en {
                let ext = url.pathExtension.lowercased()
                var kind: String?
                if ext == "suit" {
                    kind = "FFIL"                       // Koffer mit Endung – gehört zu den Druckerdateien daneben
                } else if ext.isEmpty || !fontExtensions.contains(ext) {
                    // Alte Mac-Schriften haben oft keine oder eine „falsche“ Endung („Futura Bk.BT“) – am Dateityp erkennen
                    kind = classicMacFontKind(url)
                    if kind == nil { continue }
                }
                guard
                      let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                result.append(FileInfo(path: path, size: Int64(v.totalFileSize ?? 0),
                                       modified: v.contentModificationDate?.timeIntervalSince1970 ?? 0, kind: kind))
            }
        }
        return result
    }

    /// Klassische Mac-Schriften ohne Endung (Koffer „FFIL“, PostScript „LWFN“).
    private static func classicMacFontKind(_ url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let code = attrs[.hfsTypeCode] as? NSNumber else { return nil }
        switch code.uint32Value {
        case 0x4646_494C: return "FFIL"   // Schriftkoffer
        case 0x4C57_464E: return "LWFN"   // PostScript-Druckerschrift
        default: return nil
        }
    }

    /// Alte Mac-PostScript-Schriften bestehen aus Koffer (FFIL) + Druckerdatei (LWFN) im selben Ordner.
    /// Sie erscheinen als *ein* Eintrag (der Koffer); die Druckerdateien werden als Begleiter mit aktiviert.
    static func consolidate(_ index: [String: IndexEntry]) -> (faces: [FontFace], companions: [String: [String]]) {
        var suitcaseByKey: [String: String] = [:]   // "Ordner|PS-Name" → Koffer-Pfad
        for (path, e) in index where e.kind == "FFIL" {
            let dir = (path as NSString).deletingLastPathComponent
            for f in e.faces { suitcaseByKey[dir + "|" + f.postScriptName] = path }
        }
        var faces: [FontFace] = []
        var companions: [String: [String]] = [:]
        faces.reserveCapacity(index.count)
        for (path, e) in index {
            if e.kind == "LWFN" {
                let dir = (path as NSString).deletingLastPathComponent
                var kept: [FontFace] = []
                for f in e.faces {
                    if let suitcase = suitcaseByKey[dir + "|" + f.postScriptName] {
                        if !(companions[suitcase]?.contains(path) ?? false) { companions[suitcase, default: []].append(path) }
                    } else {
                        kept.append(f)
                    }
                }
                faces += kept
            } else {
                faces += e.faces
            }
        }
        return (faces, companions)
    }

    // MARK: Einlesen

    /// Beschreibungen der Schnitte in einer Datei. Variable Schriften liefern alle benannten
    /// Instanzen – wir behalten nur die Grundschnitte (bzw. den ersten).
    static func descriptors(for url: URL) -> [CTFontDescriptor] {
        guard let all = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor], !all.isEmpty else { return [] }
        let base = all.filter { CTFontDescriptorCopyAttribute($0, kCTFontVariationAttribute) == nil }
        return base.isEmpty ? [all[0]] : base
    }

    /// Die ersten vier Bytes einer Datei (Formatkennung bei OpenType/TrueType).
    static func fileMagic(_ path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        guard let d = try? fh.read(upToCount: 4), d.count == 4 else { return nil }
        return String(data: d, encoding: .isoLatin1)
    }

    static func readFaces(_ file: FileInfo) -> [FontFace] {
        let url = URL(fileURLWithPath: file.path)
        let ext = url.pathExtension.lowercased()
        let faces = descriptors(for: url).enumerated().compactMap { i, d in
            let font = CTFontCreateWithFontDescriptor(d, 12, nil)
            return makeFace(font: font, descriptor: d, index: i, file: file, ext: ext)
        }
        // Windows-Type-1 (PFB/PFA) kann macOS nicht mehr lesen → Namen direkt aus dem Dateikopf
        if faces.isEmpty, ext == "pfb" || ext == "pfa", let f = readType1Header(file) { return [f] }
        // Mac-Druckerdatei ohne Koffer: macOS kann sie nicht laden, umwandeln geht trotzdem
        if faces.isEmpty, file.kind == "LWFN", let f = readType1Header(file, data: lwfnText(file.path)) { return [f] }
        return faces
    }

    /// Liest Namen und Grunddaten aus dem Klartext-Kopf einer PFB/PFA-Datei.
    /// Klartext-Anfang einer Mac-Druckerdatei: die POST-Ressourcen vom Typ 1 (ASCII) aus dem Resource Fork.
    static func lwfnText(_ path: String) -> Data? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path + "/..namedfork/rsrc")), d.count > 32 else { return nil }
        func u32(_ o: Int) -> Int { o + 4 <= d.count ? d[o..<o + 4].reduce(0) { $0 << 8 | Int($1) } : 0 }
        func u16(_ o: Int) -> Int { o + 2 <= d.count ? d[o..<o + 2].reduce(0) { $0 << 8 | Int($1) } : 0 }
        let dataOff = u32(0), mapOff = u32(4)
        let typeList = mapOff + u16(mapOff + 24)
        let types = u16(typeList) + 1
        var parts: [(Int, Data)] = []
        for t in 0..<types {
            let e = typeList + 2 + 8 * t
            guard e + 8 <= d.count, String(data: d[e..<e + 4], encoding: .isoLatin1) == "POST" else { continue }
            let count = u16(e + 4) + 1, refs = typeList + u16(e + 6)
            for r in 0..<count {
                let ref = refs + 12 * r
                guard ref + 12 <= d.count else { break }
                let id = Int(Int16(truncatingIfNeeded: u16(ref)))
                let off = dataOff + (u32(ref + 4) & 0xFF_FFFF)
                let len = u32(off)
                guard off + 4 + len <= d.count, len > 2, d[off + 4] == 1 else { continue }   // Typ 1 = Klartext
                parts.append((id, d[(off + 6)..<(off + 4 + len)]))
            }
        }
        guard !parts.isEmpty else { return nil }
        return parts.sorted { $0.0 < $1.0 }.prefix(8).reduce(Data()) { $0 + $1.1 }
    }

    static func readType1Header(_ file: FileInfo, data provided: Data? = nil) -> FontFace? {
        var data: Data
        if let provided { data = provided } else {
            guard let fh = FileHandle(forReadingAtPath: file.path) else { return nil }
            defer { try? fh.close() }
            guard let d = try? fh.read(upToCount: 64 * 1024), d.count > 16 else { return nil }
            data = d
        }
        guard data.count > 16 else { return nil }
        if data[data.startIndex] == 0x80, data[data.startIndex + 1] == 0x01 {        // PFB: erstes Segment = Klartext
            let len = data[(data.startIndex + 2)..<(data.startIndex + 6)].enumerated()
                .reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            data = data[(data.startIndex + 6)..<min(data.endIndex, data.startIndex + 6 + len)]
        }
        guard let text = String(data: data, encoding: .isoLatin1), text.contains("/FontName") else { return nil }
        func literal(_ key: String) -> String {
            guard let r = text.range(of: "/\(key)\\s*\\(", options: .regularExpression) else { return "" }
            var depth = 1, out = ""
            for ch in text[r.upperBound...] {
                if ch == "(" { depth += 1 } else if ch == ")" { depth -= 1; if depth == 0 { break } }
                out.append(ch)
            }
            return out.trimmingCharacters(in: .whitespaces)
        }
        func token(_ key: String) -> String {
            guard let r = text.range(of: "/\(key)\\s+/?[^\\s/]+", options: .regularExpression) else { return "" }
            return String(text[r].dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "/")))
        }
        let ps = token("FontName")
        guard !ps.isEmpty else { return nil }
        let family = literal("FamilyName").isEmpty ? ps.components(separatedBy: "-")[0] : literal("FamilyName")
        let full = literal("FullName").isEmpty ? ps : literal("FullName")
        let weightName = literal("Weight")
        let italic = (Double(token("ItalicAngle")) ?? 0) != 0
        var style = full.hasPrefix(family) ? String(full.dropFirst(family.count)).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-"))) : ""
        if style.isEmpty { style = weightName.isEmpty || weightName == "Medium" && !full.contains("Medium") ? "Regular" : weightName }
        let w = weightName.lowercased()
        let weight = w.contains("thin") || w.contains("hair") ? 100 : w.contains("extralight") || w.contains("ultralight") ? 200
            : w.contains("light") ? 300 : w.contains("demi") || w.contains("semi") ? 600 : w.contains("extrabold") || w.contains("heavy") ? 800
            : w.contains("black") || w.contains("ultra") ? 900 : w.contains("bold") ? 700 : w.contains("medium") ? 500 : 400
        return FontFace(
            path: file.path, index: 0, postScriptName: ps, family: family, style: style, fullName: full,
            version: literal("version"), foundry: "", designer: "", copyright: literal("Notice"), license: "",
            glyphCount: 0, weightClass: weight, widthClass: 5, italic: italic,
            monospaced: token("isFixedPitch") == "true", variableAxes: [], format: .type1,
            classification: token("isFixedPitch") == "true" ? .mono : .unknown, embedding: 0,
            fileSize: file.size, modified: file.modified)
    }

    private static func name(_ font: CTFont, _ key: CFString) -> String {
        (CTFontCopyName(font, key) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func makeFace(font: CTFont, descriptor: CTFontDescriptor, index: Int, file: FileInfo, ext: String) -> FontFace? {
        let ps = CTFontCopyPostScriptName(font) as String
        guard !ps.isEmpty else { return nil }
        var family = CTFontCopyFamilyName(font) as String
        if family.isEmpty { family = ps }
        var style = name(font, kCTFontStyleNameKey)
        if style.isEmpty { style = "Regular" }
        // Alten Schriften fehlt oft der Familienname – macOS rät dann „F“ für „FFDirtyTwo“.
        // Lieber den vollen Namen nehmen, als fremde Schriften in eine Familie „F“ zu werfen.
        if family.count <= 2 && ps.count > 3 {
            let full = name(font, kCTFontFullNameKey)
            family = full.count > 2 ? full : (ps.components(separatedBy: "-").first ?? ps)
            style = "Regular"
        }

        let traits = CTFontGetSymbolicTraits(font)
        var weight = 400, width = 5, fsType = 0, familyClass = 0, panoseFamily = 0, panoseSerif = 0
        var vendor = ""
        if let os2 = CTFontCopyTable(font, CTFontTableTag(kCTFontTableOS2), []) as Data?, os2.count >= 62 {
            func u16(_ o: Int) -> Int { Int(os2[os2.startIndex + o]) << 8 | Int(os2[os2.startIndex + o + 1]) }
            weight = u16(4); width = u16(6); fsType = u16(8); familyClass = u16(30) >> 8
            panoseFamily = Int(os2[os2.startIndex + 32]); panoseSerif = Int(os2[os2.startIndex + 33])
            vendor = String(bytes: os2[(os2.startIndex + 58)..<(os2.startIndex + 62)], encoding: .ascii)?
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) ?? ""
        } else {
            if traits.contains(.traitBold) { weight = 700 }
        }
        if weight < 1 || weight > 1000 { weight = 400 }
        if width < 1 || width > 9 { width = 5 }

        let axes = (CTFontCopyVariationAxes(font) as? [[CFString: Any]] ?? []).compactMap { axis -> String? in
            guard let n = axis[kCTFontVariationAxisIdentifierKey] as? NSNumber else { return nil }
            return fourCC(n.uint32Value)
        }

        let mono = traits.contains(.traitMonoSpace)
        let cls: FontClass = {
            if mono { return .mono }
            switch familyClass {
            case 1, 2, 3, 4, 7: return .serif
            case 5: return .slab
            case 8: return .sans
            case 9: return .display
            case 10: return .script
            case 12: return .symbol
            default: break
            }
            // PANOSE: Familienart + Serifenstil
            switch panoseFamily {
            case 2:
                switch panoseSerif {
                case 2...10: return panoseSerif == 7 || panoseSerif == 8 || panoseSerif == 9 ? .slab : .serif
                case 11...15: return .sans
                default: break
                }
            case 3: return .script
            case 4: return .display
            case 5: return .symbol
            default: break
            }
            let sc = traits.rawValue & CTFontSymbolicTraits.traitClassMask.rawValue
            switch sc {
            case CTFontStylisticClass.classOldStyleSerifs.rawValue, CTFontStylisticClass.classTransitionalSerifs.rawValue,
                 CTFontStylisticClass.classModernSerifs.rawValue, CTFontStylisticClass.classClarendonSerifs.rawValue,
                 CTFontStylisticClass.classFreeformSerifs.rawValue: return .serif
            case CTFontStylisticClass.classSlabSerifs.rawValue: return .slab
            case CTFontStylisticClass.classSansSerif.rawValue: return .sans
            case CTFontStylisticClass.classOrnamentals.rawValue: return .display
            case CTFontStylisticClass.classScripts.rawValue: return .script
            case CTFontStylisticClass.classSymbolic.rawValue: return .symbol
            default: break
            }
            // Letzter Versuch: der Name
            let n = (family + " " + ps).lowercased()
            let rules: [(FontClass, [String])] = [
                (.mono, ["mono", "courier", "typewriter", "code"]),
                (.script, ["script", "hand", "brush", "signature", "kalligraf", "calligra", "schreibschrift", "pinsel"]),
                (.slab, ["slab", "egyptienne", "clarendon", "rockwell", "serifa", "memphis"]),
                (.sans, ["sans", "grotesk", "grotesque", "gothic", "helvetica", "frutiger", "univers", "futura", "din", "arial", "avenir", "gill", "akzidenz", "myriad", "verdana", "tahoma"]),
                (.serif, ["serif", "antiqua", "roman", "garamond", "times", "bodoni", "caslon", "baskerville", "minion", "palatino", "didot", "georgia", "sabon", "bembo", "janson", "walbaum"]),
                (.symbol, ["dings", "symbol", "ornament", "pi ", "icons", "wingdings", "zapf dingbats"]),
            ]
            for (c, words) in rules where words.contains(where: { n.contains($0) }) { return c }
            return .unknown
        }()

        let format: FontFormat = {
            switch ext {
            case "woff": return .woff
            case "woff2": return .woff2
            case "ttc", "otc": return .collection
            case "dfont": return .dfont
            case "pfb", "pfa": return .type1
            default: break
            }
            // Zuerst die Datei selbst fragen: CoreText meldet manche OpenType-CFF-Schriften fälschlich als „PostScript“
            if let magic = fileMagic(file.path) {
                switch magic {
                case "OTTO": return .openTypePS
                case "true", "\u{0}\u{1}\u{0}\u{0}": return ext == "otf" ? .openTypeTT : .trueType
                default: break
                }
            }
            let raw = (CTFontDescriptorCopyAttribute(descriptor, kCTFontFormatAttribute) as? NSNumber)?.uint32Value ?? 0
            switch CTFontFormat(rawValue: raw) {
            case .openTypePostScript: return .openTypePS
            case .openTypeTrueType: return ext == "otf" ? .openTypeTT : (ext == "ttf" ? .trueType : .openTypeTT)
            case .trueType: return .trueType
            case .postScript: return .type1
            case .bitmap: return .bitmap
            default: return .unknown
            }
        }()

        let manufacturer = name(font, kCTFontManufacturerNameKey)
        return FontFace(
            path: file.path, index: index, postScriptName: ps, family: family, style: style,
            fullName: CTFontCopyFullName(font) as String,
            version: name(font, kCTFontVersionNameKey).replacingOccurrences(of: "Version ", with: ""),
            foundry: manufacturer.isEmpty ? vendor : manufacturer,
            designer: name(font, kCTFontDesignerNameKey),
            copyright: name(font, kCTFontCopyrightNameKey),
            license: name(font, kCTFontLicenseNameKey),
            glyphCount: CTFontGetGlyphCount(font),
            weightClass: weight, widthClass: width,
            italic: traits.contains(.traitItalic), monospaced: mono,
            variableAxes: axes, format: format, classification: cls, embedding: fsType,
            fileSize: file.size, modified: file.modified)
    }

    static func fourCC(_ v: UInt32) -> String {
        let bytes = [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
        return String(bytes: bytes, encoding: .ascii) ?? "\(v)"
    }

    // MARK: Gesamter Scan

    /// Scannt alle Wurzeln. Unveränderte Dateien kommen aus dem Index. `progress(done, total)`.
    static func scan(roots: [String], index: [String: IndexEntry],
                     progress: @escaping @Sendable (Int, Int) -> Void) async -> (faces: [FontFace], index: [String: IndexEntry]) {
        let files = enumerate(roots: roots)
        var newIndex: [String: IndexEntry] = [:]
        var todo: [FileInfo] = []
        for f in files {
            let ext = (f.path as NSString).pathExtension.lowercased()
            let staleType1 = (ext == "pfb" || ext == "pfa") && index[f.path]?.faces.isEmpty == true   // früher nicht lesbar
                || (ext == "otf" || ext == "ttf") && index[f.path]?.faces.contains { $0.format == .type1 } == true   // früher falsch erkannt
                || ext == "suit" && index[f.path]?.kind == nil   // früher nicht als Koffer erkannt
                || index[f.path]?.faces.contains { $0.family.count <= 2 && $0.postScriptName.count > 3 } == true   // verstümmelter Familienname
                || f.kind == "LWFN" && index[f.path]?.faces.isEmpty == true   // Druckerdatei ohne Koffer, früher nicht lesbar
            if let e = index[f.path], e.size == f.size, e.modified == f.modified, !staleType1 {
                newIndex[f.path] = e
            } else {
                todo.append(f)
            }
        }
        let total = todo.count
        if total > 0 {
            progress(0, total)
            let workers = max(2, ProcessInfo.processInfo.activeProcessorCount)
            let chunks = stride(from: 0, to: todo.count, by: 64).map { Array(todo[$0..<min($0 + 64, todo.count)]) }
            var done = 0
            await withTaskGroup(of: [(FileInfo, [FontFace])].self) { group in
                var it = chunks.makeIterator()
                for _ in 0..<workers { if let c = it.next() { group.addTask { c.map { ($0, readFaces($0)) } } } }
                for await res in group {
                    for (f, faces) in res { newIndex[f.path] = IndexEntry(size: f.size, modified: f.modified, faces: faces, kind: f.kind) }
                    done += res.count
                    progress(done, total)
                    if let c = it.next() { group.addTask { c.map { ($0, readFaces($0)) } } }
                }
            }
        }
        let faces = newIndex.values.flatMap(\.faces)
        return (faces, newIndex)
    }
}

/// Zwischenspeicher für Schriften zur Vorschau – lädt direkt aus der Datei, ohne zu aktivieren.
final class FontCache: @unchecked Sendable {
    static let shared = FontCache()
    private let descriptors = NSCache<NSString, NSArray>()
    private let fonts = NSCache<NSString, AnyObject>()

    init() {
        descriptors.countLimit = 4000
        fonts.countLimit = 3000
    }

    func descriptor(for face: FontFace) -> CTFontDescriptor? {
        let key = face.path as NSString
        let list: [CTFontDescriptor]
        if let cached = descriptors.object(forKey: key) as? [CTFontDescriptor] {
            list = cached
        } else {
            list = FontScanner.descriptors(for: face.url)
            descriptors.setObject(list as NSArray, forKey: key)
        }
        return face.index < list.count ? list[face.index] : list.first
    }

    func font(for face: FontFace, size: CGFloat) -> CTFont? {
        let key = "\(face.id)@\(size)" as NSString
        if let f = fonts.object(forKey: key) { return (f as! CTFont) }
        guard let d = descriptor(for: face) else { return nil }
        let f = CTFontCreateWithFontDescriptor(d, size, nil)
        fonts.setObject(f, forKey: key)
        return f
    }

    /// Schrift mit Variations- und OpenType-Einstellungen (für die Vorschau).
    func font(for face: FontFace, size: CGFloat, variations: [String: Double], features: [String: Int]) -> CTFont? {
        guard var d = descriptor(for: face) else { return nil }
        var attrs: [CFString: Any] = [:]
        if !variations.isEmpty {
            var v: [NSNumber: NSNumber] = [:]
            for (tag, value) in variations {
                let code = tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                v[NSNumber(value: code)] = NSNumber(value: value)
            }
            attrs[kCTFontVariationAttribute] = v
        }
        if !features.isEmpty {
            attrs[kCTFontFeatureSettingsAttribute] = features.map {
                [kCTFontOpenTypeFeatureTag: $0.key, kCTFontOpenTypeFeatureValue: $0.value] as [CFString: Any]
            }
        }
        if !attrs.isEmpty { d = CTFontDescriptorCreateCopyWithAttributes(d, attrs as CFDictionary) }
        return CTFontCreateWithFontDescriptor(d, size, nil)
    }
}
