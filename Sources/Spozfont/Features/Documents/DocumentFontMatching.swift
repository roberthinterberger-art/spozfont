import Foundation

/// Status einer Dokumentschrift in der eigenen Bibliothek.
enum DocumentFontStatus: Int, Comparable {
    case missing = 0, inactive, active, system
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .missing: "fehlt"
        case .inactive: "vorhanden, inaktiv"
        case .active: "aktiv"
        case .system: "System"
        }
    }
    var icon: String {
        switch self {
        case .missing: "exclamationmark.triangle.fill"
        case .inactive: "circle"
        case .active: "checkmark.circle.fill"
        case .system: "apple.logo"
        }
    }
}

/// Nachschlagetabelle für Dokumentschriften – einmal bauen, viele Abfragen.
struct DocumentFontLookup {
    private var byPS: [String: [FontFace]] = [:]
    private var byName: [String: [FontFace]] = [:]
    /// Variable Schriften nach Familie: benannte Schnitte („Black“, „Medium Italic“) stecken in einer Datei.
    private var variableByFamily: [String: [FontFace]] = [:]
    private let isActive: (FontFace) -> Bool

    init(faces: [FontFace], isActive: @escaping (FontFace) -> Bool) {
        self.isActive = isActive
        for f in faces {
            byPS[f.postScriptName.lowercased(), default: []].append(f)
            byName[Self.norm(f.family + " " + f.style), default: []].append(f)
            byName[Self.norm(f.fullName), default: []].append(f)
            if f.isVariable { variableByFamily[Self.norm(f.family), default: []].append(f) }
        }
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "," || $0 == "_" }).joined(separator: " ")
    }

    private static let regularNames = ["regular", "roman", "normal", "book", "plain", "medium"]

    func face(for font: UsedFont) -> FontFace? {
        var candidates: [String] = []
        if let fam = font.family, !fam.isEmpty {
            let style = font.style ?? ""
            candidates.append(fam + " " + style)
            if style.isEmpty || Self.regularNames.contains(style.lowercased()) {
                candidates += Self.regularNames.map { fam + " " + $0 } + [fam]
            }
        }
        candidates.append(font.postScriptName)   // INDD liefert teils den vollen Namen
        let hit = byPS[font.postScriptName.lowercased()]
            ?? candidates.lazy.compactMap { byName[Self.norm($0)] }.first
            ?? variableInstance(font)
        guard let hit, !hit.isEmpty else { return nil }
        // bei Doppelten: aktive bevorzugen, dann Bibliothek vor System
        return hit.first { isActive($0) && $0.location == .library } ?? hit.first { isActive($0) } ?? hit[0]
    }

    /// Benannter Schnitt einer variablen Schrift → die variable Datei der Familie (kursiv passend, wenn vorhanden).
    private func variableInstance(_ font: UsedFont) -> [FontFace]? {
        guard let fam = font.family, let list = variableByFamily[Self.norm(fam)], !list.isEmpty else { return nil }
        let italic = (font.style ?? "").localizedCaseInsensitiveContains("italic") || (font.style ?? "").localizedCaseInsensitiveContains("kursiv")
        let same = list.filter { $0.italic == italic }
        return same.isEmpty ? list : same
    }
}

extension LibraryStore {
    func documentFontLookup() -> DocumentFontLookup {
        DocumentFontLookup(faces: faces) { [activePaths] f in f.location != .library || activePaths.contains(f.path) }
    }

    func documentFontStatus(_ face: FontFace?) -> DocumentFontStatus {
        guard let face else { return .missing }
        if face.location == .system { return .system }
        return isActive(face) ? .active : .inactive
    }

    /// Kopiert die Schriftdateien in einen Ordner (wie „Verpacken“ in InDesign). Systemschriften werden übersprungen.
    /// Rückgabe: (kopiert, übersprungen, Fehler).
    func collectFontFiles(_ faces: [FontFace], to folder: URL) -> (copied: Int, skipped: Int, errors: [String]) {
        let fm = FileManager.default
        var copied = 0, skipped = 0
        var errors: [String] = []
        var seen = Set<String>()
        for f in faces where seen.insert(f.path).inserted {
            if f.location == .system { skipped += 1; continue }
            let dest = folder.appendingPathComponent(f.fileName)
            if fm.fileExists(atPath: dest.path) { skipped += 1; continue }
            do { try fm.copyItem(at: f.url, to: dest); copied += 1 }
            catch { errors.append("\(f.fileName): \(error.localizedDescription)") }
        }
        return (copied, skipped, errors)
    }
}
