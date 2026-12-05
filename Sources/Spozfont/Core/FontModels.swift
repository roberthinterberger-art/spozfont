import Foundation

/// Die Command Line Tools enthalten kein SwiftUIMacros-Plugin → `@ViewState` statt `@State`.
import SwiftUI
typealias ViewState = SwiftUI.State

/// Dateiformat einer Schrift (für Anzeige & Filter).
enum FontFormat: String, Codable, CaseIterable, Sendable {
    case openTypePS = "OpenType PS"
    case openTypeTT = "OpenType TT"
    case trueType = "TrueType"
    case collection = "Sammlung (TTC/OTC)"
    case type1 = "PostScript Type 1"
    case woff = "WOFF"
    case woff2 = "WOFF2"
    case dfont = "Mac-Koffer (dfont)"
    case bitmap = "Bitmap"
    case unknown = "Unbekannt"

    /// Wird von Adobe-Programmen seit 2023 nicht mehr unterstützt.
    var isLegacy: Bool { self == .type1 || self == .bitmap }
}

/// Grobe Klassifikation (aus OS/2 sFamilyClass + Merkmalen).
enum FontClass: String, Codable, CaseIterable, Sendable {
    case serif = "Serif"
    // Untergruppen der Serif/Antiqua nach DIN 16518 (erscheinen in der Seitenleiste unter „Serif“)
    case serifRenaissance = "Renaissance-Antiqua"
    case serifBaroque = "Barock-Antiqua"
    case serifClassicist = "Klassizistische Antiqua"
    case sans = "Serifenlos"
    case slab = "Egyptienne"
    case script = "Schreibschrift"
    case blackletter = "Fraktur"
    case display = "Dekorativ"
    case mono = "Monospace"
    case symbol = "Symbol"
    case unknown = "Nicht klassifiziert"

    /// Übergeordnete Klasse (Antiqua-Untergruppen gehören zu „Serif“).
    var parent: FontClass? {
        switch self {
        case .serifRenaissance, .serifBaroque, .serifClassicist: .serif
        default: nil
        }
    }
    var children: [FontClass] { Self.allCases.filter { $0.parent == self } }
    static var topLevel: [FontClass] { allCases.filter { $0.parent == nil } }
    /// Gehört zu `c` – direkt oder als Untergruppe.
    func belongs(to c: FontClass) -> Bool { self == c || parent == c }

    var icon: String {
        switch self {
        case .serif: "textformat"
        case .serifRenaissance: "leaf"
        case .serifBaroque: "crown"
        case .serifClassicist: "building.columns"
        case .sans: "textformat.alt"
        case .slab: "character"
        case .script: "signature"
        case .blackletter: "scroll"
        case .display: "sparkles"
        case .mono: "chevron.left.forwardslash.chevron.right"
        case .symbol: "star.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

/// Wo eine Schrift liegt.
enum FontLocation: String, Sendable {
    case system      // /System/Library/Fonts … (immer aktiv, schreibgeschützt)
    case installed   // /Library/Fonts, ~/Library/Fonts (klassisch installiert, immer aktiv)
    case library     // Ordner der Spozfont-Bibliothek (an-/abschaltbar)

    static func of(path: String) -> FontLocation {
        if path.hasPrefix("/System/") { return .system }
        let home = NSHomeDirectory()
        if path.hasPrefix("/Library/Fonts/") || path.hasPrefix(home + "/Library/Fonts/") { return .installed }
        return .library
    }
}

/// Ein einzelner Schriftschnitt (eine Datei kann mehrere enthalten: TTC/OTC/dfont).
struct FontFace: Codable, Hashable, Identifiable, Sendable {
    let path: String
    let index: Int              // Position innerhalb der Datei
    let postScriptName: String
    let family: String
    let style: String
    let fullName: String
    let version: String
    let foundry: String
    let designer: String
    let copyright: String
    let license: String
    let glyphCount: Int
    let weightClass: Int        // 100…900
    let widthClass: Int         // 1…9 (5 = normal)
    let italic: Bool
    let monospaced: Bool
    let variableAxes: [String]  // Achsen-Tags, z. B. ["wght", "wdth"]
    let format: FontFormat
    var classification: FontClass
    let embedding: Int          // OS/2 fsType
    let fileSize: Int64
    let modified: Double

    var id: String { "\(path)#\(index)" }
    var url: URL { URL(fileURLWithPath: path) }
    var location: FontLocation { FontLocation.of(path: path) }
    var isVariable: Bool { !variableAxes.isEmpty }
    var fileName: String { (path as NSString).lastPathComponent }
    /// Windows-Type-1 (PFB/PFA): macOS kann sie nicht mehr laden, nur noch umwandeln.
    var isWindowsType1: Bool { format == .type1 && ["pfb", "pfa"].contains(url.pathExtension.lowercased()) }
    /// Type 1, die macOS nicht laden kann (Windows-PFB/PFA oder Mac-Druckerdatei ohne Koffer) – nur umwandeln.
    var needsConversionForPreview: Bool { isWindowsType1 || (format == .type1 && glyphCount == 0) }
    /// Hinweis, wenn keine Vorschau möglich ist.
    var unreadableHint: String {
        needsConversionForPreview ? "Type 1 ohne Bildschirmschrift – macOS kann sie nicht mehr anzeigen. Nach dem Umwandeln in OpenType gibt es eine Vorschau."
                       : "Schrift konnte nicht geladen werden"
    }

    /// Lesbare Einbettungsrechte (OS/2 fsType).
    var embeddingDescription: String {
        if embedding == 0 { return "Installierbar (keine Einschränkung)" }
        if embedding & 0x0002 != 0 { return "Eingeschränkt – keine Einbettung" }
        if embedding & 0x0008 != 0 { return "Bearbeitbar einbettbar" }
        if embedding & 0x0004 != 0 { return "Nur Vorschau & Druck" }
        return "Code \(embedding)"
    }

    /// Sortierschlüssel innerhalb einer Familie: Breite, Gewicht, kursiv.
    var styleSortKey: (Int, Int, Int) { (widthClass, weightClass, italic ? 1 : 0) }
}

/// Eine Schriftfamilie mit ihren Schnitten.
struct FontFamily: Identifiable, Hashable, Sendable {
    let name: String
    let faces: [FontFace]
    var id: String { name }

    /// Schnitt für die Vorschau-Zeile: möglichst Regular/Normal.
    var representative: FontFace {
        faces.min { a, b in
            func score(_ f: FontFace) -> Int { abs(f.weightClass - 400) + (f.italic ? 1000 : 0) + abs(f.widthClass - 5) * 50 }
            return score(a) < score(b)
        } ?? faces[0]
    }
    var foundry: String { faces.first { !$0.foundry.isEmpty }?.foundry ?? "" }
    var classification: FontClass { representative.classification }
    var formats: Set<FontFormat> { Set(faces.map(\.format)) }
    var formatLabel: String { formats.count == 1 ? formats.first!.rawValue : "Gemischt" }
    var version: String { representative.version }
    var location: FontLocation { representative.location }
}

/// Manuelles Set (Sammlung) von Schnitten.
struct FontSet: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var faceIDs: [String]
    /// PostScript-Namen als Rückfallebene, falls Dateien verschoben wurden.
    var postScriptNames: [String] = []
    /// Ordner, in dem das Set liegt (nil = oberste Ebene).
    var parentID: UUID? = nil
    enum CodingKeys: String, CodingKey { case id, name, faceIDs, postScriptNames, parentID }
}

/// Ordner für Sets (wie die Gruppen in FontExplorer), beliebig verschachtelbar.
struct SetFolder: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var parentID: UUID? = nil
    enum CodingKeys: String, CodingKey { case id, name, parentID }
}

/// Intelligentes Set: gespeicherte Suche.
struct SmartSet: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var text: String = ""
    var classification: FontClass?
    var format: FontFormat?
    var foundry: String = ""
    var onlyActive: Bool = false
    var onlyVariable: Bool = false
    enum CodingKeys: String, CodingKey { case id, name, text, classification, format, foundry, onlyActive, onlyVariable }

    func matches(_ f: FontFace, isActive: Bool) -> Bool {
        if onlyActive && !isActive { return false }
        if onlyVariable && !f.isVariable { return false }
        if let c = classification, !f.classification.belongs(to: c) { return false }
        if let fm = format, f.format != fm { return false }
        if !foundry.isEmpty && !f.foundry.localizedCaseInsensitiveContains(foundry) { return false }
        if !text.isEmpty && !(f.family.localizedCaseInsensitiveContains(text) || f.postScriptName.localizedCaseInsensitiveContains(text)) { return false }
        return true
    }
}

// MARK: - Tolerantes Lesen gespeicherter Daten
// Fehlende Felder bekommen ihre Standardwerte, unbekannte Klassen/Formate werden zu „keine Angabe“ –
// so macht eine kleine Unstimmigkeit nie ein ganzes Set unlesbar.

extension FontSet {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Set"
        faceIDs = (try? c.decodeIfPresent([String].self, forKey: .faceIDs)) ?? []
        postScriptNames = (try? c.decodeIfPresent([String].self, forKey: .postScriptNames)) ?? []
        parentID = try? c.decodeIfPresent(UUID.self, forKey: .parentID)
    }
}

extension SetFolder {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Ordner"
        parentID = try? c.decodeIfPresent(UUID.self, forKey: .parentID)
    }
}

extension SmartSet {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Intelligentes Set"
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        classification = (try? c.decodeIfPresent(String.self, forKey: .classification)).flatMap { $0 }.flatMap(FontClass.init(rawValue:))
        format = (try? c.decodeIfPresent(String.self, forKey: .format)).flatMap { $0 }.flatMap(FontFormat.init(rawValue:))
        foundry = (try? c.decodeIfPresent(String.self, forKey: .foundry)) ?? ""
        onlyActive = (try? c.decodeIfPresent(Bool.self, forKey: .onlyActive)) ?? false
        onlyVariable = (try? c.decodeIfPresent(Bool.self, forKey: .onlyVariable)) ?? false
    }
}
