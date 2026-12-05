import SwiftUI
import CoreText

/// Reiter des Inspektors.
enum PreviewTab: String, CaseIterable, Identifiable {
    case text = "Text"
    case waterfall = "Wasserfall"
    case glyphs = "Zeichen"
    case info = "Info"
    case compare = "Vergleich"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .text: "textformat"
        case .waterfall: "text.line.first.and.arrowtriangle.forward"
        case .glyphs: "square.grid.3x3"
        case .info: "info.circle"
        case .compare: "rectangle.split.1x2"
        }
    }
}

enum PreviewAlignment: String, CaseIterable, Identifiable {
    case leading, center, trailing
    var id: String { rawValue }
    var textAlignment: TextAlignment {
        switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }
    var frameAlignment: Alignment {
        switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }
    var icon: String {
        switch self { case .leading: "text.alignleft"; case .center: "text.aligncenter"; case .trailing: "text.alignright" }
    }
}

/// Mustertexte für die Vorschau.
enum SampleTexts {
    static let pangram = "Franz jagt im komplett verwahrlosten Taxi quer durch Bayern."
    static let all: [(String, String)] = [
        ("Pangramm", pangram),
        ("Pangramm 2", "Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich."),
        ("Hamburgefonstiv", "Hamburgefonstiv"),
        ("Alphabet", "ABCDEFGHIJKLMNOPQRSTUVWXYZ\nabcdefghijklmnopqrstuvwxyz\n0123456789 ÄÖÜäöüß"),
        ("Ziffern & Brüche", "0123456789 · 1/2 3/4 7/8 · 1st 2nd 3rd · H2O x2 · 1.234,56 € $ £ ¥ %"),
        ("Ligaturen & Satzzeichen", "fi fl ff ffi ffl Th st ct · „Anführung“ ‚einfach‘ »Guillemets« – (Klammer) [Ecke] {Geschweift} @ & ?!"),
        ("Absatz", "Typografie ist die Kunst, Text lesbar und schön zu gestalten. Gute Schrift fällt nicht auf – sie trägt den Inhalt, setzt Akzente und gibt jedem Dokument seine Stimme. Ob Plakat, Buch oder Bildschirm: Die Wahl der richtigen Schrift entscheidet über Wirkung und Lesbarkeit."),
    ]
}

/// Zustand des Vorschau-Inspektors (lebt in FontDetailView, wird an die Reiter gereicht).
@Observable
final class PreviewModel {
    var tab: PreviewTab = .text
    var text: String = SampleTexts.pangram {
        didSet { UserDefaults.standard.set(text, forKey: "detailPreviewText") }
    }
    var lineHeight: Double = 1.2           // Vielfaches der Schriftgröße
    var tracking: Double = 0               // Tausendstel Geviert
    var alignment: PreviewAlignment = .leading
    var inverted = false
    var compareSize: Double = 36
    var compareSingleLine = true

    /// Variable Achsen (Tag → Wert), gelten für alle variablen Schnitte mit dieser Achse.
    var variations: [String: Double] = [:]
    /// Abweichungen von den Standard-Einstellungen der OpenType-Features (Tag → 0/1).
    var features: [String: Int] = [:]

    /// Schnitt für Wasserfall/Zeichen/Info, wenn mehrere gewählt sind.
    var focusedFaceID: String?
    var glyphCellSize: Double = 52
    var lastFamilies: [String] = []

    init() {
        if let saved = UserDefaults.standard.string(forKey: "detailPreviewText"), !saved.isEmpty { text = saved }
    }

    func focusedFace(in faces: [FontFace]) -> FontFace? {
        faces.first { $0.id == focusedFaceID } ?? faces.first
    }

    // MARK: Features

    func isFeatureOn(_ tag: String) -> Bool {
        if let v = features[tag] { return v != 0 }
        return OpenTypeFeatureCatalog.defaultOn.contains(tag)
    }

    func setFeature(_ tag: String, _ on: Bool) {
        if on == OpenTypeFeatureCatalog.defaultOn.contains(tag) { features[tag] = nil } else { features[tag] = on ? 1 : 0 }
    }

    // MARK: Schriften

    func variations(for face: FontFace) -> [String: Double] {
        guard face.isVariable, !variations.isEmpty else { return [:] }
        return variations.filter { face.variableAxes.contains($0.key) }
    }

    func font(for face: FontFace, size: CGFloat) -> CTFont? {
        PreviewFonts.font(for: face, size: size, variations: variations(for: face), features: features)
    }

    /// Text- und Hintergrundfarbe (umkehrbar, passt sich dem Dunkelmodus an).
    var foreground: Color { inverted ? Color(nsColor: .textBackgroundColor) : Color(nsColor: .textColor) }
    var background: Color { inverted ? Color(nsColor: .textColor) : Color(nsColor: .textBackgroundColor) }
}

/// Zwischenspeicher für Vorschau-Schriften mit Variationen/Features.
enum PreviewFonts {
    private static let cache: NSCache<NSString, AnyObject> = {
        let c = NSCache<NSString, AnyObject>()
        c.countLimit = 600
        return c
    }()

    static func font(for face: FontFace, size: CGFloat, variations: [String: Double], features: [String: Int]) -> CTFont? {
        if variations.isEmpty && features.isEmpty { return FontCache.shared.font(for: face, size: size) }
        let v = variations.sorted { $0.key < $1.key }.map { "\($0.key)=\(($0.value * 100).rounded() / 100)" }.joined(separator: ",")
        let f = features.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        let key = "\(face.id)@\(size)|\(v)|\(f)" as NSString
        if let hit = cache.object(forKey: key) { return (hit as! CTFont) }
        guard let font = FontCache.shared.font(for: face, size: size, variations: variations, features: features) else { return nil }
        cache.setObject(font, forKey: key)
        return font
    }
}

/// Kleine Hilfen für Achsen-/Gewichtsnamen.
enum TypoNames {
    static func weight(_ w: Int) -> String {
        switch w {
        case ..<150: "Thin"
        case ..<250: "ExtraLight"
        case ..<350: "Light"
        case ..<450: "Regular"
        case ..<550: "Medium"
        case ..<650: "SemiBold"
        case ..<750: "Bold"
        case ..<850: "ExtraBold"
        default: "Black"
        }
    }

    static func width(_ w: Int) -> String {
        ["Ultra Condensed", "Extra Condensed", "Condensed", "Semi Condensed", "Normal",
         "Semi Expanded", "Expanded", "Extra Expanded", "Ultra Expanded"][max(1, min(9, w)) - 1]
    }

    static func axis(_ tag: String) -> String {
        switch tag {
        case "wght": "Strichstärke"
        case "wdth": "Breite"
        case "slnt": "Neigung"
        case "ital": "Kursiv"
        case "opsz": "Optische Größe"
        case "GRAD": "Grad"
        case "XHGT": "x-Höhe"
        default: tag
        }
    }
}
