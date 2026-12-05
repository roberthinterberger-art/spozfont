import Foundation
import CoreGraphics

// Liest die verwendeten Schriften aus Dokumenten (PDF, AI, EPS, IDML, INDD).
// Bewusst eigenständig (nur Foundation + CoreGraphics), damit die Datei auch allein
// mit `swiftc` übersetzt und getestet werden kann.

/// Eine im Dokument verwendete Schrift.
struct UsedFont: Hashable, Identifiable, Sendable {
    /// PostScript-Name ohne Untersetzungs-Präfix „ABCDEF+“ (bei INDD ggf. der volle Name).
    var postScriptName: String
    var family: String?
    var style: String?
    /// Nur bei PDF/EPS bekannt: ist die Schrift im Dokument eingebettet?
    var embedded: Bool?
    /// z. B. „Type1“, „TrueType“, „OpenType“ (soweit bekannt).
    var fontType: String?
    /// Status laut Dokument (IDML: „Installed“, „NotAvailable“, „Substituted“ …).
    var documentStatus: String?
    /// Dateinamen der Dokumente, in denen die Schrift vorkommt.
    var sources: [String] = []

    var id: String { postScriptName.lowercased() }

    /// Lesbarer Name für die Anzeige („Familie Stil“).
    var displayFamilyStyle: String {
        [family, style].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

enum DocumentFontError: LocalizedError {
    case unreadable(String)
    case unsupported(String)
    case inddWithoutFontList
    case idmlWithoutFonts

    var errorDescription: String? {
        switch self {
        case .unreadable(let s): "Datei konnte nicht gelesen werden: \(s)"
        case .unsupported(let ext): "Dateityp „\(ext)“ wird nicht unterstützt."
        case .inddWithoutFontList: "In dieser InDesign-Datei wurde keine Schriftliste gefunden. Bitte in InDesign als IDML exportieren (Datei › Exportieren › InDesign Markup) und die IDML-Datei hier ablegen."
        case .idmlWithoutFonts: "Die IDML-Datei enthält keine Schriftliste (Resources/Fonts.xml)."
        }
    }
}

enum DocumentFontReader {
    static let supportedExtensions: Set<String> = ["pdf", "ai", "eps", "epsf", "ps", "idml", "indd", "indt"]

    static func isSupported(_ url: URL) -> Bool { supportedExtensions.contains(url.pathExtension.lowercased()) }

    /// Dateien und Ordner (rekursiv) → alle unterstützten Dokumente.
    static func collectDocuments(from urls: [URL]) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        func add(_ u: URL) {
            let p = u.standardizedFileURL.path
            if seen.insert(p).inserted { result.append(u.standardizedFileURL) }
        }
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                guard let en = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let f as URL in en where isSupported(f) { add(f) }
            } else if isSupported(url) {
                add(url)
            }
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Schriften eines Dokuments (Typ wird am Dateiinhalt erkannt, nicht nur an der Endung).
    static func fonts(in url: URL) throws -> [UsedFont] {
        let ext = url.pathExtension.lowercased()
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw DocumentFontError.unreadable(url.lastPathComponent) }
        let head = (try? handle.read(upToCount: 1024)) ?? Data()
        try? handle.close()
        let headText = String(decoding: head, as: UTF8.self)
        let source = url.lastPathComponent
        var fonts: [UsedFont]

        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) || ext == "idml" {          // ZIP → IDML
            fonts = try idmlFonts(url)
        } else if ext == "indd" || ext == "indt" || head.starts(with: inddMagic) {
            fonts = try inddFonts(url)
        } else if headText.contains("%PDF-") {
            fonts = pdfFonts(url)
            if fonts.isEmpty, ext == "ai" { fonts = try postScriptFonts(url) }   // ohne PDF-Kompatibilität gesichert
        } else if headText.hasPrefix("%!") || head.starts(with: [0xC5, 0xD0, 0xD3, 0xC6]) {
            fonts = try postScriptFonts(url)
        } else if supportedExtensions.contains(ext) {
            fonts = try postScriptFonts(url)
        } else {
            throw DocumentFontError.unsupported(ext)
        }
        for i in fonts.indices { fonts[i].sources = [source] }
        return merge(fonts)
    }

    /// Fasst gleiche Schriften (PostScript-Name) zusammen.
    static func merge(_ list: [UsedFont]) -> [UsedFont] {
        var order: [String] = []
        var byKey: [String: UsedFont] = [:]
        for f in list {
            let k = f.id
            guard var existing = byKey[k] else { byKey[k] = f; order.append(k); continue }
            existing.family = existing.family ?? f.family
            existing.style = existing.style ?? f.style
            existing.fontType = existing.fontType ?? f.fontType
            existing.documentStatus = existing.documentStatus ?? f.documentStatus
            if let e = f.embedded { existing.embedded = (existing.embedded ?? false) || e }
            for s in f.sources where !existing.sources.contains(s) { existing.sources.append(s) }
            byKey[k] = existing
        }
        return order.compactMap { byKey[$0] }
            .sorted { $0.postScriptName.localizedStandardCompare($1.postScriptName) == .orderedAscending }
    }

    /// Entfernt das Untersetzungs-Präfix „ABCDEF+“.
    static func stripSubsetPrefix(_ name: String) -> String {
        let chars = Array(name)
        if chars.count > 7, chars[6] == "+", chars[0..<6].allSatisfy({ $0 >= "A" && $0 <= "Z" }) {
            return String(chars[7...])
        }
        return name
    }

    // MARK: - PDF / PDF-kompatibles AI

    static func pdfFonts(_ url: URL) -> [UsedFont] {
        guard let doc = CGPDFDocument(url as CFURL) else { return [] }
        if !doc.isUnlocked { _ = doc.unlockWithPassword("") }
        let walker = PDFFontWalker()
        if doc.numberOfPages > 0 {
            for i in 1...doc.numberOfPages {
                guard let page = doc.page(at: i), let pageDict = page.dictionary else { continue }
                // Ressourcen der Seite, sonst vom Seitenbaum geerbt
                var node: CGPDFDictionaryRef? = pageDict
                var depth = 0
                while let n = node, depth < 32 {
                    var res: CGPDFDictionaryRef?
                    if CGPDFDictionaryGetDictionary(n, "Resources", &res), let res {
                        walker.walkResources(res, depth: 0)
                        break
                    }
                    var parent: CGPDFDictionaryRef?
                    node = CGPDFDictionaryGetDictionary(n, "Parent", &parent) ? parent : nil
                    depth += 1
                }
                walker.walkAnnotations(of: pageDict)
            }
        }
        // Formularfelder (AcroForm /DR)
        if let catalog = doc.catalog {
            var acro: CGPDFDictionaryRef?, dr: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(catalog, "AcroForm", &acro), let acro,
               CGPDFDictionaryGetDictionary(acro, "DR", &dr), let dr {
                walker.walkResources(dr, depth: 0)
            }
        }
        return walker.fonts
    }

    // MARK: - EPS / PostScript / altes AI

    static func postScriptFonts(_ url: URL) throws -> [UsedFont] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { throw DocumentFontError.unreadable(url.lastPathComponent) }
        var section = data.startIndex..<data.endIndex
        // DOS-EPS mit Binär-Kopf: PostScript-Abschnitt herausschneiden
        if data.count > 30, data.starts(with: [0xC5, 0xD0, 0xD3, 0xC6]) {
            func u32(_ o: Int) -> Int { data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: o, as: UInt32.self))) } }
            let start = u32(4), len = u32(8)
            if start > 0, len > 0, start + len <= data.count { section = (data.startIndex + start)..<(data.startIndex + start + len) }
        }
        let mb = 1 << 20
        var chunks: [Data] = []
        if section.count <= 2 * mb {
            chunks = [data[section]]
        } else {
            chunks = [data[section.lowerBound..<(section.lowerBound + mb)], data[(section.upperBound - mb)..<section.upperBound]]
        }
        var fonts: [UsedFont] = []
        for chunk in chunks { fonts += parseDSCComments(String(data: chunk, encoding: .isoLatin1) ?? "") }
        return fonts
    }

    /// Wertet DSC-Kommentare aus (`%%DocumentFonts:`, `%%DocumentNeededResources: font …`, `%%+` …).
    static func parseDSCComments(_ text: String) -> [UsedFont] {
        enum Kind { case none, fonts(embedded: Bool?), resources(embedded: Bool?) }
        var fonts: [UsedFont] = []
        var current = Kind.none
        var lastResourceWasFont = false

        func addNames(_ tokens: [Substring], embedded: Bool?) {
            for t in tokens {
                let n = String(t)
                if n.isEmpty || n == "(atend)" || n.hasPrefix("(") { continue }
                fonts.append(UsedFont(postScriptName: stripSubsetPrefix(n), embedded: embedded))
            }
        }
        func handleResources(_ tokens: [Substring], embedded: Bool?, continuation: Bool) {
            // „font A B“ – im Fortsetzungsfall ohne Typ gilt der vorige Typ
            guard let first = tokens.first else { return }
            if first == "(atend)" { return }
            let types: Set<Substring> = ["font", "procset", "file", "pattern", "form", "encoding", "cmap", "fontset"]
            var rest = tokens[...]
            if types.contains(first) {
                lastResourceWasFont = first == "font"
                rest = tokens.dropFirst()
            } else if !continuation {
                lastResourceWasFont = false
            }
            // Mehrere Typen in einer Zeile: „font A font B procset X“
            var isFont = lastResourceWasFont
            var names: [Substring] = []
            for t in rest {
                if types.contains(t) { isFont = t == "font"; lastResourceWasFont = isFont; continue }
                if isFont { names.append(t) }
            }
            addNames(names, embedded: embedded)
        }

        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            guard rawLine.hasPrefix("%") else { current = .none; continue }
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            func value(after prefix: String) -> [Substring] {
                line.dropFirst(prefix.count).split(whereSeparator: { $0 == " " || $0 == "\t" })
            }
            if line.hasPrefix("%%+") {
                switch current {
                case .fonts(let e): addNames(value(after: "%%+"), embedded: e)
                case .resources(let e): handleResources(value(after: "%%+"), embedded: e, continuation: true)
                case .none: break
                }
                continue
            }
            current = .none
            if line.hasPrefix("%%DocumentFonts:") {
                current = .fonts(embedded: nil); addNames(value(after: "%%DocumentFonts:"), embedded: nil)
            } else if line.hasPrefix("%%DocumentNeededFonts:") {
                current = .fonts(embedded: false); addNames(value(after: "%%DocumentNeededFonts:"), embedded: false)
            } else if line.hasPrefix("%%DocumentSuppliedFonts:") {
                current = .fonts(embedded: true); addNames(value(after: "%%DocumentSuppliedFonts:"), embedded: true)
            } else if line.hasPrefix("%%DocumentNeededResources:") {
                current = .resources(embedded: false)
                handleResources(value(after: "%%DocumentNeededResources:"), embedded: false, continuation: false)
            } else if line.hasPrefix("%%DocumentSuppliedResources:") {
                current = .resources(embedded: true)
                handleResources(value(after: "%%DocumentSuppliedResources:"), embedded: true, continuation: false)
            } else if line.hasPrefix("%%BeginResource: font") || line.hasPrefix("%%BeginFont:") {
                let v = line.hasPrefix("%%BeginFont:") ? value(after: "%%BeginFont:") : value(after: "%%BeginResource: font")
                addNames(Array(v.prefix(1)), embedded: true)
            } else if line.hasPrefix("%%IncludeResource: font") {
                addNames(Array(value(after: "%%IncludeResource: font").prefix(1)), embedded: false)
            } else if line.hasPrefix("%%IncludeFont:") {
                addNames(Array(value(after: "%%IncludeFont:").prefix(1)), embedded: false)
            }
        }
        // Wenn eine Schrift sowohl „needed“ als auch „supplied“ ist → eingebettet
        return merge(fonts)
    }

    // MARK: - IDML

    static func idmlFonts(_ url: URL) throws -> [UsedFont] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", url.path, "Resources/Fonts.xml"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw DocumentFontError.unreadable(url.lastPathComponent) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard !data.isEmpty else { throw DocumentFontError.idmlWithoutFonts }
        let fonts = parseIDMLFontsXML(data)
        if fonts.isEmpty { throw DocumentFontError.idmlWithoutFonts }
        return fonts
    }

    static func parseIDMLFontsXML(_ data: Data) -> [UsedFont] {
        final class Delegate: NSObject, XMLParserDelegate {
            var fonts: [UsedFont] = []
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
                guard name == "Font", let ps = a["PostScriptName"], !ps.isEmpty, ps != "$ID/" else { return }
                fonts.append(UsedFont(postScriptName: DocumentFontReader.stripSubsetPrefix(ps), family: a["FontFamily"], style: a["FontStyleName"],
                                      embedded: nil, fontType: a["FontType"].map(readableIDMLType), documentStatus: a["Status"]))
            }
            func readableIDMLType(_ t: String) -> String {
                switch t {
                case "OpenTypeCFF": "OpenType PS"
                case "OpenTypeTT": "OpenType TT"
                case "TrueType": "TrueType"
                case "Type1": "Type 1"
                case "OpenTypeCID": "OpenType CID"
                default: t
                }
            }
        }
        let d = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = d
        parser.parse()
        return d.fonts
    }

    // MARK: - INDD (binär, über XMP)

    /// Kennung am Dateianfang von InDesign-Dokumenten (GUID 0606EDF5-D81D-46e5-BD31-EFE7FE74B71D).
    static let inddMagic: [UInt8] = [0x06, 0x06, 0xED, 0xF5, 0xD8, 0x1D, 0x46, 0xE5, 0xBD, 0x31, 0xEF, 0xE7, 0xFE, 0x74, 0xB7, 0x1D]

    static func inddFonts(_ url: URL) throws -> [UsedFont] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { throw DocumentFontError.unreadable(url.lastPathComponent) }
        let fonts = xmpFonts(in: data)
        if fonts.isEmpty { throw DocumentFontError.inddWithoutFontList }
        return fonts
    }

    /// Sucht alle XMP-Pakete in beliebigen Binärdaten und liest `xmpTPg:Fonts`.
    static func xmpFonts(in data: Data) -> [UsedFont] {
        let open = Data("<x:xmpmeta".utf8), close = Data("</x:xmpmeta>".utf8)
        var fonts: [UsedFont] = []
        var pos = data.startIndex
        var guardCount = 0
        while pos < data.endIndex, guardCount < 10_000,
              let s = data.range(of: open, in: pos..<data.endIndex) {
            guardCount += 1
            guard let e = data.range(of: close, in: s.upperBound..<data.endIndex) else { break }
            let packet = data[s.lowerBound..<e.upperBound]
            if packet.range(of: Data("Fonts".utf8)) != nil {
                fonts += parseXMPFonts(Data(packet))
            }
            pos = e.upperBound
        }
        return merge(fonts)
    }

    static func parseXMPFonts(_ packet: Data) -> [UsedFont] {
        final class Delegate: NSObject, XMLParserDelegate {
            var fonts: [UsedFont] = []
            var fontsDepth = 0          // > 0: innerhalb von xmpTPg:Fonts
            var current: [String: String]?
            var currentLiDepth = 0
            var depth = 0
            var field: String?
            var text = ""

            func local(_ n: String) -> String { n.split(separator: ":").last.map(String.init) ?? n }

            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
                depth += 1
                let l = local(name)
                if l == "Fonts", name.hasPrefix("xmpTPg") || !name.contains(":") { fontsDepth = depth; return }
                guard fontsDepth > 0 else { return }
                var attrs: [String: String] = [:]
                for (k, v) in a { attrs[local(k)] = v }
                if l == "li" {
                    current = attrs.filter { $0.key.hasPrefix("font") || $0.key == "versionString" }
                    currentLiDepth = depth
                } else if ["fontName", "fontFamily", "fontFace", "fontType", "fontFileName", "versionString", "childFontFiles"].contains(l) {
                    field = l; text = ""
                } else if l == "Description" {
                    for (k, v) in attrs where k.hasPrefix("font") { current?[k] = v }
                }
            }
            func parser(_ parser: XMLParser, foundCharacters string: String) { if field != nil { text += string } }
            func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
                defer { depth -= 1 }
                let l = local(name)
                if let f = field, l == f {
                    current?[f] = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    field = nil
                } else if l == "li", depth == currentLiDepth, let c = current {
                    if let n = c["fontName"], !n.isEmpty {
                        fonts.append(UsedFont(postScriptName: DocumentFontReader.stripSubsetPrefix(n), family: c["fontFamily"], style: c["fontFace"],
                                              embedded: nil, fontType: c["fontType"]))
                    }
                    current = nil
                } else if depth == fontsDepth {
                    fontsDepth = 0
                }
            }
        }
        let d = Delegate()
        let parser = XMLParser(data: packet)
        parser.delegate = d
        parser.parse()
        if !d.fonts.isEmpty { return d.fonts }
        return regexXMPFonts(String(decoding: packet, as: UTF8.self))   // Rückfallebene bei kaputtem XML
    }

    /// Notlösung: Attribut- oder Element-Form per Muster suchen.
    static func regexXMPFonts(_ s: String) -> [UsedFont] {
        func all(_ pattern: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
            return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
                Range($0.range(at: 1), in: s).map { String(s[$0]) }
            }
        }
        let names = all(#"stFnt:fontName(?:=\"|>)([^\"<]+)"#)
        let fams = all(#"stFnt:fontFamily(?:=\"|>)([^\"<]+)"#)
        let faces = all(#"stFnt:fontFace(?:=\"|>)([^\"<]+)"#)
        return names.enumerated().map { i, n in
            UsedFont(postScriptName: n, family: fams.count == names.count ? fams[i] : nil,
                     style: faces.count == names.count ? faces[i] : nil, embedded: nil)
        }
    }
}

// MARK: - PDF-Ressourcen durchlaufen

private final class PDFFontWalker {
    var fonts: [UsedFont] = []
    private var visited = Set<OpaquePointer>()
    private var seenFontDicts = Set<OpaquePointer>()

    func walkResources(_ res: CGPDFDictionaryRef, depth: Int) {
        guard depth < 40, visited.insert(res.rawValue).inserted else { return }

        var fontDict: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(res, "Font", &fontDict), let fontDict {
            forEachDictionary(in: fontDict) { font in self.readFont(font, depth: depth) }
        }
        var xobj: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(res, "XObject", &xobj), let xobj {
            forEachStream(in: xobj) { stream in
                guard let sd = CGPDFStreamGetDictionary(stream) else { return }
                if Self.name(sd, "Subtype") == "Form" { self.walkStreamResources(sd, depth: depth) }
            }
        }
        var pattern: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(res, "Pattern", &pattern), let pattern {
            forEachStream(in: pattern) { stream in
                if let sd = CGPDFStreamGetDictionary(stream) { self.walkStreamResources(sd, depth: depth) }
            }
        }
    }

    private func walkStreamResources(_ sd: CGPDFDictionaryRef, depth: Int) {
        var r: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(sd, "Resources", &r), let r { walkResources(r, depth: depth + 1) }
    }

    /// Erscheinungsbilder von Anmerkungen/Formularfeldern (/Annots → /AP).
    func walkAnnotations(of page: CGPDFDictionaryRef) {
        var annots: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(page, "Annots", &annots), let annots else { return }
        for i in 0..<CGPDFArrayGetCount(annots) {
            var a: CGPDFDictionaryRef?, ap: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annots, i, &a), let a,
                  CGPDFDictionaryGetDictionary(a, "AP", &ap), let ap else { continue }
            for key in ["N", "R", "D"] {
                var s: CGPDFStreamRef?, d: CGPDFDictionaryRef?
                if CGPDFDictionaryGetStream(ap, key, &s), let s, let sd = CGPDFStreamGetDictionary(s) {
                    walkStreamResources(sd, depth: 0)
                } else if CGPDFDictionaryGetDictionary(ap, key, &d), let d {
                    forEachStream(in: d) { st in if let sd = CGPDFStreamGetDictionary(st) { self.walkStreamResources(sd, depth: 0) } }
                }
            }
        }
    }

    private func readFont(_ font: CGPDFDictionaryRef, depth: Int) {
        guard seenFontDicts.insert(font.rawValue).inserted else { return }
        let subtype = Self.name(font, "Subtype") ?? ""
        if subtype == "Type3" {
            // Type-3-Schriften sind immer im PDF definiert und nicht aktivierbar – nur deren Ressourcen prüfen
            var r: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(font, "Resources", &r), let r { walkResources(r, depth: depth + 1) }
            return
        }
        guard let base = Self.name(font, "BaseFont"), !base.isEmpty else { return }

        var descriptor: CGPDFDictionaryRef?
        var descendantSubtype: String?
        if subtype == "Type0" {
            var arr: CGPDFArrayRef?, desc: CGPDFDictionaryRef?
            if CGPDFDictionaryGetArray(font, "DescendantFonts", &arr), let arr,
               CGPDFArrayGetDictionary(arr, 0, &desc), let desc {
                descendantSubtype = Self.name(desc, "Subtype")
                var fd: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(desc, "FontDescriptor", &fd) { descriptor = fd }
            }
        } else {
            var fd: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(font, "FontDescriptor", &fd) { descriptor = fd }
        }

        var embedded = false
        var fileType: String?
        var family: String?
        if let d = descriptor {
            var s: CGPDFStreamRef?
            if CGPDFDictionaryGetStream(d, "FontFile", &s) { embedded = true; fileType = "Type 1" }
            else if CGPDFDictionaryGetStream(d, "FontFile2", &s) { embedded = true; fileType = "TrueType" }
            else if CGPDFDictionaryGetStream(d, "FontFile3", &s), let s {
                embedded = true
                let st = CGPDFStreamGetDictionary(s).flatMap { Self.name($0, "Subtype") }
                fileType = st == "OpenType" ? "OpenType" : "CFF"
            }
            var str: CGPDFStringRef?
            if CGPDFDictionaryGetString(d, "FontFamily", &str), let str, let t = CGPDFStringCopyTextString(str) { family = t as String }
        }

        var ps = DocumentFontReader.stripSubsetPrefix(Self.decodeName(base))
        var style: String?
        // Nicht eingebettete TrueType-Schriften heißen oft „Arial,Bold“
        if let comma = ps.firstIndex(of: ",") {
            family = family ?? String(ps[..<comma])
            style = String(ps[ps.index(after: comma)...])
        }
        // Type0 mit Encoding-Anhang „Name-Identity-H“
        for suffix in ["-Identity-H", "-Identity-V"] where subtype == "Type0" && ps.hasSuffix(suffix) {
            ps = String(ps.dropLast(suffix.count))
        }
        let type: String
        switch descendantSubtype ?? subtype {
        case "Type1", "MMType1": type = fileType == "CFF" ? "Type 1 (CFF)" : (fileType == "OpenType" ? "OpenType" : "Type 1")
        case "TrueType", "CIDFontType2": type = fileType == "OpenType" ? "OpenType" : "TrueType"
        case "CIDFontType0": type = fileType == "OpenType" ? "OpenType" : "CID (CFF)"
        default: type = fileType ?? subtype
        }
        fonts.append(UsedFont(postScriptName: ps, family: family, style: style, embedded: embedded, fontType: type))
    }

    // MARK: Helfer

    static func name(_ d: CGPDFDictionaryRef, _ key: String) -> String? {
        var p: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(d, key, &p), let p else { return nil }
        return String(cString: p)
    }

    /// PDF-Namen können „#20“-Escapes enthalten.
    static func decodeName(_ s: String) -> String {
        guard s.contains("#") else { return s }
        var bytes: [UInt8] = []
        var it = Array(s.utf8)[...]
        while let c = it.popFirst() {
            if c == UInt8(ascii: "#"), it.count >= 2, let v = UInt8(String(decoding: it.prefix(2), as: UTF8.self), radix: 16) {
                bytes.append(v); it = it.dropFirst(2)
            } else { bytes.append(c) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func forEachDictionary(in dict: CGPDFDictionaryRef, _ body: @escaping (CGPDFDictionaryRef) -> Void) {
        CGPDFDictionaryApplyBlock(dict, { _, obj, _ in
            var d: CGPDFDictionaryRef?
            if CGPDFObjectGetValue(obj, .dictionary, &d), let d { body(d) }
            return true
        }, nil)
    }

    private func forEachStream(in dict: CGPDFDictionaryRef, _ body: @escaping (CGPDFStreamRef) -> Void) {
        CGPDFDictionaryApplyBlock(dict, { _, obj, _ in
            var s: CGPDFStreamRef?
            if CGPDFObjectGetValue(obj, .stream, &s), let s { body(s) }
            return true
        }, nil)
    }
}
