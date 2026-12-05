import SwiftUI
import CoreText
import AppKit

// MARK: - Zeichenliste (im Hintergrund berechnet, pro Schnitt gecacht)

struct GlyphSection: Identifiable, Sendable {
    let id: Int          // Blockindex (-1 = Sonstige)
    let name: String
    let scalars: [UInt32]
}

enum GlyphIndex {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: [GlyphSection]] = [:]

    static func cached(_ face: FontFace) -> [GlyphSection]? {
        lock.lock(); defer { lock.unlock() }
        return cache[face.id]
    }

    /// Alle von der Schrift abgedeckten Unicode-Zeichen, nach Block gruppiert. Teuer → nicht auf dem Main-Thread.
    static func sections(for face: FontFace) -> [GlyphSection] {
        if let hit = cached(face) { return hit }
        var scalars: [UInt32] = []
        if let font = FontCache.shared.font(for: face, size: 12) {
            let cs = CTFontCopyCharacterSet(font) as CharacterSet
            let bitmap = cs.bitmapRepresentation
            bitmap.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let n = raw.count
                func scanPlane(_ offset: Int, _ plane: UInt32) {
                    guard offset + 8192 <= n else { return }
                    for byteIndex in 0..<8192 {
                        let b = raw[offset + byteIndex]
                        if b == 0 { continue }
                        for bit in 0..<8 where b & (1 << bit) != 0 {
                            scalars.append(plane << 16 | UInt32(byteIndex * 8 + bit))
                        }
                    }
                }
                scanPlane(0, 0)
                var o = 8192
                while o + 8193 <= n {
                    scanPlane(o + 1, UInt32(raw[o]))
                    o += 8193
                }
            }
        }
        // Steuer- und Leerzeichen ohne Bild weglassen
        scalars = scalars.filter { v in
            guard let s = Unicode.Scalar(v) else { return false }
            switch s.properties.generalCategory {
            case .control, .surrogate, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }
        var groups: [(Int, [UInt32])] = []
        for v in scalars {
            let b = UnicodeBlocks.index(of: v)
            if let last = groups.last, last.0 == b { groups[groups.count - 1].1.append(v) } else { groups.append((b, [v])) }
        }
        // gleiche Blöcke zusammenführen (Bitmap ist sortiert, „Sonstige“ kann mehrfach auftreten)
        var merged: [Int: [UInt32]] = [:]
        var order: [Int] = []
        for (b, list) in groups {
            if merged[b] == nil { order.append(b) }
            merged[b, default: []] += list
        }
        let result = order.map { b in
            GlyphSection(id: b, name: b >= 0 ? UnicodeBlocks.blocks[b].name : "Sonstige", scalars: merged[b] ?? [])
        }
        lock.lock(); cache[face.id] = result; lock.unlock()
        return result
    }

    static func filter(_ sections: [GlyphSection], query: String) -> [GlyphSection] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return sections }
        var exact = Set<UInt32>()
        if q.unicodeScalars.count <= 2, q.count == 1 { q.unicodeScalars.forEach { exact.insert($0.value) } }
        var hex = q.uppercased()
        for p in ["U+", "0X", "\\U"] where hex.hasPrefix(p) { hex = String(hex.dropFirst(p.count)) }
        if (1...6).contains(hex.count), hex.allSatisfy(\.isHexDigit), let v = UInt32(hex, radix: 16) { exact.insert(v) }
        let upper = q.uppercased()
        let nameSearch = q.count >= 2
        return sections.compactMap { sec in
            if nameSearch && sec.name.localizedCaseInsensitiveContains(q) { return sec }
            let hits = sec.scalars.filter { v in
                if exact.contains(v) { return true }
                guard nameSearch, let s = Unicode.Scalar(v) else { return false }
                return (s.properties.name ?? s.properties.nameAlias ?? "").contains(upper)
            }
            return hits.isEmpty ? nil : GlyphSection(id: sec.id, name: sec.name, scalars: hits)
        }
    }

    static func glyph(for v: UInt32, in font: CTFont) -> CGGlyph {
        guard let s = Unicode.Scalar(v) else { return 0 }
        var chars = Array(String(Character(s)).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count)
        return glyphs[0]
    }

    static func glyphName(_ g: CGGlyph, in font: CTFont) -> String? {
        let cg = CTFontCopyGraphicsFont(font, nil)
        return cg.name(for: g) as String?
    }

    static func unicodeName(_ v: UInt32) -> String {
        guard let s = Unicode.Scalar(v) else { return "" }
        return (s.properties.name ?? s.properties.nameAlias ?? "").capitalized
    }

    static func codePoint(_ v: UInt32) -> String { String(format: "U+%04X", v) }
}

// MARK: - Darstellung einer Glyphe als Pfad (zeigt exakt die Glyphe der Schrift, ohne Ersatzschrift)

struct GlyphCanvas: View {
    let font: CTFont
    let glyph: CGGlyph
    var fallbackText: String? = nil
    var showMetrics = false

    var body: some View {
        let path = CTFontCreatePathForGlyph(font, glyph, nil)
        if path?.isEmpty ?? true, let fallbackText, glyph != 0 {
            // Bitmap-/Farbschriften (z. B. Emoji) haben keine Umrisse
            Text(fallbackText).font(Font(font))
        } else {
            Canvas { ctx, size in
                let asc = CTFontGetAscent(font), desc = CTFontGetDescent(font)
                let baseline = (size.height + asc - desc) / 2
                if showMetrics {
                    let xh = CTFontGetXHeight(font), cap = CTFontGetCapHeight(font)
                    for (y, alpha) in [(baseline, 0.35), (baseline - asc, 0.15), (baseline + desc, 0.15),
                                       (baseline - xh, 0.15), (baseline - cap, 0.15)] {
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(line, with: .color(.accentColor.opacity(alpha)), lineWidth: 0.5)
                    }
                }
                guard let path else { return }
                var g = glyph
                var adv = CGSize.zero
                CTFontGetAdvancesForGlyphs(font, .horizontal, &g, &adv, 1)
                let box = path.boundingBox
                let x = adv.width > 0 ? (size.width - adv.width) / 2 : (size.width - box.width) / 2 - box.minX
                let t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: x, ty: baseline)
                ctx.fill(Path(path).applying(t), with: .foreground)
            }
            .clipped()
        }
    }
}

// MARK: - Reiter „Zeichen“

enum GlyphMode: String, CaseIterable, Identifiable {
    case unicode = "Unicode"
    case glyphs = "Alle Glyphen"
    var id: String { rawValue }
}

enum GlyphSelection: Hashable {
    case scalar(UInt32)
    case glyph(CGGlyph)
}

struct GlyphGridTab: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]

    @ViewState private var mode: GlyphMode = .unicode
    @ViewState private var search = ""
    @ViewState private var sections: [GlyphSection]? = nil
    @ViewState private var totalScalars = 0
    @ViewState private var glyphIDs: [Int] = []
    @ViewState private var limit = 2000
    @ViewState private var selection: GlyphSelection?
    @ViewState private var loadedFaceID = ""

    private static let pageSize = 2000

    var body: some View {
        if let face = model.focusedFace(in: faces) {
            VStack(spacing: 0) {
                ControlPanel {
                    HStack {
                        FacePicker(model: model, faces: faces)
                        Picker("Modus", selection: $mode) {
                            ForEach(GlyphMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField(mode == .unicode ? "Zeichen, U+00E4 oder Name" : "Glyphenname oder Nummer", text: $search)
                                .textFieldStyle(.plain)
                            if !search.isEmpty {
                                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                        Image(systemName: "square.grid.3x3").foregroundStyle(.secondary).font(.caption)
                        Slider(value: $model.glyphCellSize, in: 32...110).controlSize(.mini).frame(width: 70)
                    }
                    detailPanel(face)
                }
                Divider()
                grid(face)
            }
            .task(id: "\(face.id)|\(mode.rawValue)|\(search)") { await load(face) }
        }
    }

    // MARK: Laden

    private func load(_ face: FontFace) async {
        if loadedFaceID != face.id {
            selection = nil
            limit = Self.pageSize
            sections = GlyphIndex.cached(face)
            loadedFaceID = face.id
        }
        let query = search
        if !query.isEmpty { try? await Task.sleep(nanoseconds: 180_000_000) }
        if Task.isCancelled { return }
        switch mode {
        case .unicode:
            let result = await Task.detached(priority: .userInitiated) { () -> ([GlyphSection], Int) in
                let all = GlyphIndex.sections(for: face)
                return (GlyphIndex.filter(all, query: query), all.reduce(0) { $0 + $1.scalars.count })
            }.value
            if Task.isCancelled { return }
            sections = result.0
            totalScalars = result.1
        case .glyphs:
            let count = face.glyphCount
            let ids = await Task.detached(priority: .userInitiated) { () -> [Int] in
                let q = query.trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else { return Array(0..<count) }
                if let n = Int(q) { return n < count ? [n] : [] }
                guard let font = FontCache.shared.font(for: face, size: 12) else { return [] }
                let cg = CTFontCopyGraphicsFont(font, nil)
                return (0..<count).filter { i in
                    ((cg.name(for: CGGlyph(i)) as String?) ?? "").localizedCaseInsensitiveContains(q)
                }
            }.value
            if Task.isCancelled { return }
            glyphIDs = ids
        }
    }

    // MARK: Raster

    @ViewBuilder
    private func grid(_ face: FontFace) -> some View {
        let cell = model.glyphCellSize.rounded()
        let columns = [GridItem(.adaptive(minimum: cell, maximum: cell), spacing: 1)]
        let font = FontCache.shared.font(for: face, size: cell * 0.58)
        if let font {
            ScrollView {
                switch mode {
                case .unicode:
                    if let sections {
                        if sections.isEmpty {
                            emptyHint(search.isEmpty ? "Keine Unicode-Zeichen gefunden." : "Kein Treffer für „\(search)“.")
                        }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                            ForEach(limited(sections)) { sec in
                                Section {
                                    ForEach(sec.scalars, id: \.self) { v in
                                        scalarCell(v, font: font, cell: cell)
                                    }
                                } header: {
                                    sectionHeader(sec.name, count: sec.scalars.count)
                                }
                            }
                        }
                        .padding(.horizontal, 10).padding(.bottom, 10)
                        let shown = sections.reduce(0) { $0 + $1.scalars.count }
                        if shown > limit { moreButton(remaining: shown - limit) }
                    } else {
                        ProgressView().controlSize(.small).padding(30)
                    }
                case .glyphs:
                    if glyphIDs.isEmpty && !search.isEmpty { emptyHint("Kein Treffer für „\(search)“.") }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 1) {
                        ForEach(glyphIDs.prefix(limit), id: \.self) { i in
                            glyphCell(CGGlyph(i), font: font, cell: cell)
                        }
                    }
                    .padding(10)
                    if glyphIDs.count > limit { moreButton(remaining: glyphIDs.count - limit) }
                }
            }
        } else {
            emptyHint("Schrift konnte nicht geladen werden.")
            Spacer()
        }
    }

    private func limited(_ sections: [GlyphSection]) -> [GlyphSection] {
        var left = limit
        var out: [GlyphSection] = []
        for s in sections {
            guard left > 0 else { break }
            if s.scalars.count <= left { out.append(s); left -= s.scalars.count }
            else { out.append(GlyphSection(id: s.id, name: s.name, scalars: Array(s.scalars.prefix(left)))); left = 0 }
        }
        return out
    }

    private func scalarCell(_ v: UInt32, font: CTFont, cell: CGFloat) -> some View {
        let selected = selection == .scalar(v)
        let text = Unicode.Scalar(v).map { String(Character($0)) } ?? ""
        return GlyphCanvas(font: font, glyph: GlyphIndex.glyph(for: v, in: font), fallbackText: text)
            .frame(width: cell, height: cell)
            .background(selected ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .contentShape(Rectangle())
            .onTapGesture { selection = .scalar(v) }
            .help(GlyphIndex.codePoint(v))
            .contextMenu {
                Button("Zeichen kopieren") { copy(text) }
                Button("\(GlyphIndex.codePoint(v)) kopieren") { copy(GlyphIndex.codePoint(v)) }
            }
    }

    private func glyphCell(_ g: CGGlyph, font: CTFont, cell: CGFloat) -> some View {
        let selected = selection == .glyph(g)
        return GlyphCanvas(font: font, glyph: g)
            .frame(width: cell, height: cell)
            .background(selected ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .contentShape(Rectangle())
            .onTapGesture { selection = .glyph(g) }
            .help("Glyphe \(g)")
    }

    private func sectionHeader(_ name: String, count: Int) -> some View {
        HStack {
            Text(name).font(.caption.weight(.semibold))
            Spacer()
            Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4).padding(.vertical, 5)
        .background(.bar)
    }

    private func moreButton(remaining: Int) -> some View {
        Button("Weitere \(min(remaining, Self.pageSize)) von \(remaining) anzeigen") { limit += Self.pageSize }
            .padding(.bottom, 16)
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(30)
    }

    // MARK: Detailanzeige

    @ViewBuilder
    private func detailPanel(_ face: FontFace) -> some View {
        if let selection, let big = FontCache.shared.font(for: face, size: 72) {
            let info = describe(selection, font: big)
            HStack(alignment: .top, spacing: 12) {
                GlyphCanvas(font: big, glyph: info.glyph, fallbackText: info.text, showMetrics: true)
                    .frame(width: 110, height: 110)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title).font(.title3.monospaced().weight(.semibold))
                    if !info.subtitle.isEmpty { Text(info.subtitle).font(.callout).lineLimit(2) }
                    ForEach(info.lines, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    Spacer(minLength: 2)
                    HStack {
                        if let t = info.text {
                            Button { copy(t) } label: { Label("Kopieren", systemImage: "doc.on.doc") }
                            Button(info.title) { copy(info.title) }.help("Code kopieren")
                        }
                        Spacer(minLength: 0)
                        Button { self.selection = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).help("Schließen")
                    }
                    .controlSize(.small)
                }
                .textSelection(.enabled)
            }
            .frame(height: 110)
        } else {
            HStack {
                Text(mode == .unicode
                     ? "\(totalScalars) Zeichen · \(face.glyphCount) Glyphen – klick auf ein Zeichen für Details."
                     : "\(face.glyphCount) Glyphen (auch Alternativen ohne Unicode).")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private struct GlyphInfo {
        var glyph: CGGlyph
        var title: String
        var subtitle: String
        var lines: [String]
        var text: String?
    }

    private func describe(_ sel: GlyphSelection, font: CTFont) -> GlyphInfo {
        switch sel {
        case .scalar(let v):
            let g = GlyphIndex.glyph(for: v, in: font)
            var lines = ["Dezimal \(v) · \(UnicodeBlocks.name(of: v))"]
            if let n = GlyphIndex.glyphName(g, in: font) { lines.append("Glyphe \(g) „\(n)“") }
            return GlyphInfo(glyph: g, title: GlyphIndex.codePoint(v), subtitle: GlyphIndex.unicodeName(v), lines: lines,
                             text: Unicode.Scalar(v).map { String(Character($0)) })
        case .glyph(let g):
            let name = GlyphIndex.glyphName(g, in: font) ?? ""
            var adv = CGSize.zero
            var gg = g
            CTFontGetAdvancesForGlyphs(font, .horizontal, &gg, &adv, 1)
            let upm = CGFloat(CTFontGetUnitsPerEm(font))
            let lines = ["Dickte \(Int((adv.width / CTFontGetSize(font) * upm).rounded())) Einheiten (von \(Int(upm)))"]
            return GlyphInfo(glyph: g, title: "#\(g)", subtitle: name, lines: lines, text: nil)
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
