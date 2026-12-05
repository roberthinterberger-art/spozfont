import AppKit
import CoreText
import Vision

/// Ähnliche Schriften finden – durch direkten Formvergleich:
/// Der gesuchte Text wird in jeder Familie gesetzt, auf dieselbe Höhe gebracht und Pixel für Pixel
/// mit der Vorlage verglichen (Überdeckung der Buchstabenflächen + Unterschied in der Laufweite).
/// Alles läuft lokal.
enum FontSimilarity {
    static let sampleText = "Hamburgefonstiv"
    /// Vergleichshöhe in Pixeln.
    static let maskHeight = 44

    struct Match: Identifiable, Sendable {
        let face: FontFace
        let distance: Float
        var id: String { face.id }
        /// 0…100 % – grobe Anzeige, je höher desto ähnlicher.
        var score: Int { max(0, min(100, Int((1 - distance) * 100))) }
    }

    /// Graustufen-Maske: 1 = Schrift, 0 = Hintergrund.
    struct Mask: Sendable {
        let width: Int
        let height: Int
        let px: [Float]
        var aspect: Float { Float(width) / Float(height) }
    }

    // MARK: Rendern

    static func render(_ descriptor: CTFontDescriptor, text: String, size: CGFloat = 64) -> CGImage? {
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let bounds = CTLineGetImageBounds(line, nil)
        guard bounds.width > 1, bounds.height > 1, bounds.width < 20_000 else { return nil }
        let pad: CGFloat = 4
        let w = Int(ceil(bounds.width + 2 * pad)), h = Int(ceil(bounds.height + 2 * pad))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.textPosition = CGPoint(x: pad - bounds.minX, y: pad - bounds.minY)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }

    // MARK: Masken

    /// Bild (dunkle Schrift auf hell) → auf die Schrift zugeschnitten, auf Vergleichshöhe gebracht.
    /// `width`: auf diese Breite ziehen (für den Vergleich mit der Vorlage), sonst Seitenverhältnis behalten.
    static func mask(_ img: CGImage, width: Int? = nil) -> Mask? {
        guard let gray = grayPixels(img) else { return nil }
        let (w, h, px) = gray
        // Kontrast strecken und Schriftfläche finden
        var lo: UInt8 = 255, hi: UInt8 = 0
        for v in px { lo = min(lo, v); hi = max(hi, v) }
        guard hi > lo &+ 30 else { return nil }
        let threshold = UInt8((Int(lo) + Int(hi)) / 2)
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h { for x in 0..<w where px[y * w + x] < threshold {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX > minX, maxY > minY else { return nil }
        let crop = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let cropped = img.cropping(to: crop) else { return nil }
        let H = maskHeight
        let W = width ?? max(4, Int((CGFloat(H) * crop.width / crop.height).rounded()))
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: W, height: H))
        guard let data = ctx.data else { return nil }
        let p = data.bindMemory(to: UInt8.self, capacity: W * H)
        let range = Float(hi - lo)
        var out = [Float](repeating: 0, count: W * H)
        for i in 0..<(W * H) { out[i] = max(0, min(1, (Float(hi) - Float(p[i])) / range)) }
        return Mask(width: W, height: H, px: blur(out, W, H))
    }

    private static func grayPixels(_ img: CGImage) -> (Int, Int, [UInt8])? {
        let w = img.width, h = img.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        return (w, h, Array(UnsafeBufferPointer(start: data.bindMemory(to: UInt8.self, capacity: w * h), count: w * h)))
    }

    /// Leichte Weichzeichnung (3×3), damit kleine Verschiebungen nicht zu stark zählen.
    private static func blur(_ a: [Float], _ w: Int, _ h: Int) -> [Float] {
        var out = a
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            var s: Float = 0
            for dy in -1...1 { for dx in -1...1 { s += a[(y + dy) * w + x + dx] } }
            out[y * w + x] = s / 9
        } }
        return out
    }

    /// 0 = gleich, größer = unähnlicher. Weiche Überdeckung der Schriftflächen + Laufweiten-Unterschied.
    static func distance(_ q: Mask, _ c: Mask, candidateAspect: Float) -> Float {
        var inter: Float = 0, union: Float = 0
        for i in 0..<min(q.px.count, c.px.count) {
            inter += min(q.px[i], c.px[i]); union += max(q.px[i], c.px[i])
        }
        let iou = union > 0 ? inter / union : 0
        let widthDiff = abs(log(candidateAspect / q.aspect))
        return (1 - iou) + 0.35 * widthDiff
    }

    // MARK: Bild vorbereiten

    struct PreparedImage: Sendable {
        let image: CGImage      // zugeschnitten, dunkle Schrift auf hell
        let text: String        // erkannter Text (leer = nichts erkannt)
    }

    /// Größte Textzeile erkennen und darauf zuschneiden; helle Schrift auf dunklem Grund wird umgedreht.
    static func prepare(_ cg: CGImage) -> PreparedImage {
        // „.fast“: die genaue Erkennung hängt auf manchen Systemen (fehlendes Sprachmodell).
        // Zusätzlich eine Zeitgrenze, damit die Suche nie stehen bleibt.
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .fast
        req.usesLanguageCorrection = false
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
            finished.signal()
        }
        let ok = finished.wait(timeout: .now() + 8) == .success
        let obs = ok ? (req.results ?? []).filter { $0.confidence > 0.3 } : []
        guard let line = obs.max(by: { $0.boundingBox.height < $1.boundingBox.height }),
              let text = line.topCandidates(1).first?.string else {
            return PreparedImage(image: normalize(cg), text: "")
        }
        let W = CGFloat(cg.width), H = CGFloat(cg.height), b = line.boundingBox
        let pad = b.height * H * 0.12
        let crop = CGRect(x: b.minX * W - pad, y: (1 - b.maxY) * H - pad, width: b.width * W + 2 * pad, height: b.height * H + 2 * pad)
            .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        return PreparedImage(image: normalize(cg.cropping(to: crop) ?? cg), text: String(text.prefix(40)))
    }

    /// Graustufen; helle Schrift auf dunklem Grund wird umgedreht.
    static func normalize(_ img: CGImage) -> CGImage {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return img }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return img }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h)
        var edge = 0, n = 0
        for x in 0..<w { edge += Int(px[x]) + Int(px[(h - 1) * w + x]); n += 2 }
        for y in 0..<h { edge += Int(px[y * w]) + Int(px[y * w + w - 1]); n += 2 }
        if edge / max(1, n) < 128 { for i in 0..<(w * h) { px[i] = 255 - px[i] } }
        return ctx.makeImage() ?? img
    }
}

// MARK: - Kandidaten (ein typischer Schnitt je Familie)

@MainActor @Observable
final class SimilarityIndex {
    static let shared = SimilarityIndex()

    /// Je Familie ein Schnitt samt geladener Schriftbeschreibung (bleibt für die Sitzung im Speicher).
    private(set) var candidates: [(face: FontFace, descriptor: CTFontDescriptor)] = []
    private var loadedIDs: Set<String> = []
    private(set) var building = false
    private(set) var progress: (done: Int, total: Int) = (0, 0)

    /// Je Familie ein typischer Schnitt: Regular (Gewicht nahe 400, nicht kursiv), den macOS lesen kann.
    static func representatives(_ faces: [FontFace]) -> [FontFace] {
        Dictionary(grouping: faces.filter { !$0.needsConversionForPreview && $0.format != .bitmap }, by: \.family).compactMap { _, fs in
            fs.min { a, b in
                let ka = (a.italic ? 1000 : 0) + abs(a.weightClass - 400) + abs(a.widthClass - 5) * 50
                let kb = (b.italic ? 1000 : 0) + abs(b.weightClass - 400) + abs(b.widthClass - 5) * 50
                return ka == kb ? ToolsSupport.isPreferred(a, over: b) : ka < kb
            }
        }
    }

    /// Schriftbeschreibungen laden (beim ersten Mal ein paar Sekunden).
    func update(faces: [FontFace]) async {
        guard !building else { return }
        let reps = Self.representatives(faces)
        let wanted = Set(reps.map(\.id))
        guard wanted != loadedIDs else { return }
        building = true
        defer { building = false }
        let todo = reps
        progress = (0, todo.count)
        let loaded = await Task.detached(priority: .userInitiated) { [weak self] () -> [(FontFace, CTFontDescriptor)] in
            var out: [(FontFace, CTFontDescriptor)] = []
            out.reserveCapacity(todo.count)
            for (i, f) in todo.enumerated() {
                if let ds = CTFontManagerCreateFontDescriptorsFromURL(f.url as CFURL) as? [CTFontDescriptor], f.index < ds.count {
                    out.append((f, ds[f.index]))
                }
                if i % 100 == 0 { let d = i; await MainActor.run { self?.progress = (d, todo.count) } }
            }
            return out
        }.value
        candidates = loaded.map { (face: $0.0, descriptor: $0.1) }
        loadedIDs = wanted
    }

    // MARK: Suchen

    /// Vorlage (Bild oder gesetzte Schrift) mit allen Familien vergleichen.
    func search(query: CGImage, text: String, excludeFamily: String? = nil, limit: Int = 40) async -> [FontSimilarity.Match] {
        let cands = candidates.filter { $0.face.family != excludeFamily }
        return await Task.detached(priority: .userInitiated) { () -> [FontSimilarity.Match] in
            guard let q = FontSimilarity.mask(query) else { return [] }
            let workers = 8
            let chunk = (cands.count + workers - 1) / workers
            var all: [FontSimilarity.Match] = []
            await withTaskGroup(of: [FontSimilarity.Match].self) { group in
                for wi in 0..<workers {
                    let slice = Array(cands[min(cands.count, wi * chunk)..<min(cands.count, (wi + 1) * chunk)])
                    group.addTask {
                        slice.compactMap { c -> FontSimilarity.Match? in
                            guard let img = FontSimilarity.render(c.descriptor, text: text),
                                  let natural = FontSimilarity.mask(img),
                                  let fitted = FontSimilarity.mask(img, width: q.width) else { return nil }
                            return FontSimilarity.Match(face: c.face, distance: FontSimilarity.distance(q, fitted, candidateAspect: natural.aspect))
                        }
                    }
                }
                for await part in group { all += part }
            }
            return Array(all.sorted { $0.distance < $1.distance }.prefix(limit))
        }.value
    }

    /// Ähnliche zu einer vorhandenen Schrift (andere Familien).
    func similar(to face: FontFace, limit: Int = 40) async -> [FontSimilarity.Match] {
        guard let ds = CTFontManagerCreateFontDescriptorsFromURL(face.url as CFURL) as? [CTFontDescriptor], face.index < ds.count,
              let img = FontSimilarity.render(ds[face.index], text: FontSimilarity.sampleText) else { return [] }
        return await search(query: img, text: FontSimilarity.sampleText, excludeFamily: face.family, limit: limit)
    }
}
