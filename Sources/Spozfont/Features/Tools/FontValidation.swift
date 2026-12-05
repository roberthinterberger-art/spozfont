import Foundation
import CoreText

/// Ergebnis der Prüfung eines Schnitts.
struct ValidationResult: Identifiable, Hashable, Sendable {
    enum Level: Int, Comparable, Sendable {
        case ok = 0, warning = 1, error = 2
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        var label: String {
            switch self {
            case .ok: "OK"
            case .warning: "Warnung"
            case .error: "Fehler"
            }
        }
    }

    let face: FontFace
    var level: Level
    var messages: [String]
    var id: String { face.id }
    var name: String { face.fullName.isEmpty ? face.postScriptName : face.fullName }
    var message: String { messages.isEmpty ? "Keine Probleme gefunden" : messages.joined(separator: " · ") }
}

/// Schriftprüfung: Apples FontValidator (falls vorhanden) plus eigene CoreText-Prüfungen.
/// Läuft ohne Aktivierung, direkt aus den Dateien. Nicht auf dem Hauptthread aufrufen.
enum FontValidation {
    static let validatorPath = "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/ATS.framework/Support/FontValidator"
    static var hasValidator: Bool { FileManager.default.isExecutableFile(atPath: validatorPath) }

    /// Ergebnis des FontValidator für eine Datei.
    struct FileReport: Sendable {
        var passed: Bool
        var maxCode: Int
        var installable: Bool
        /// PostScript-Name (bzw. "" für Datei-weit) → Meldungen mit Code
        var issues: [(font: String, code: Int, text: String)]
    }

    // MARK: FontValidator

    /// Prüft mehrere Dateien in einem Aufruf. Schlüssel: aufgelöster Pfad.
    static func runValidator(paths: [String]) -> [String: FileReport] {
        guard hasValidator, !paths.isEmpty else { return [:] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: validatorPath)
        p.arguments = ["-quiet", "-onlyFonts", "-reportType", "detailed"] + paths
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [:] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseReport(data)
    }

    static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func parseReport(_ data: Data) -> [String: FileReport] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let details = root["Details"] as? [[String: Any]] else { return [:] }
        var result: [String: FileReport] = [:]
        for d in details {
            guard let path = d["path"] as? String else { continue }
            var rep = FileReport(passed: d["result"] as? Bool ?? true,
                                 maxCode: (d["max_code"] as? NSNumber)?.intValue ?? 0,
                                 installable: d["os_installable"] as? Bool ?? true,
                                 issues: [])
            for f in d["fonts"] as? [[String: Any]] ?? [] {
                let name = f["fontname"] as? String ?? ""
                for key in ["issues", "warnings"] {
                    for item in f[key] as? [Any] ?? [] {
                        if let s = item as? String {
                            rep.issues.append((name, key == "warnings" ? -301 : rep.maxCode, s))
                        } else if let i = item as? [String: Any] {
                            let code = (i["code"] as? NSNumber)?.intValue ?? (key == "warnings" ? -301 : rep.maxCode)
                            let title = i["issue"] as? String ?? ""
                            let msgs = (i["messages"] as? [String] ?? []).joined(separator: "; ")
                            let text = [title, msgs].filter { !$0.isEmpty }.joined(separator: ": ")
                            rep.issues.append((name, code, text.isEmpty ? "Code \(code)" : text))
                        }
                    }
                }
            }
            result[resolved(path)] = rep
        }
        return result
    }

    // MARK: Prüfung pro Datei

    /// Prüft alle Schnitte einer Datei (eigene Prüfungen + optional FontValidator-Bericht).
    static func check(faces: [FontFace], report: FileReport?) -> [ValidationResult] {
        guard let first = faces.first else { return [] }
        let descriptors = FontScanner.descriptors(for: first.url)
        return faces.map { face in
            var r = ValidationResult(face: face, level: .ok, messages: [])
            func add(_ l: ValidationResult.Level, _ m: String) {
                r.level = max(r.level, l)
                if !r.messages.contains(m) { r.messages.append(m) }
            }

            // FontValidator
            if let rep = report {
                if rep.maxCode == -100 {
                    add(.error, "Keine gültige Schriftdatei (FontValidator)")
                } else if rep.maxCode != -99 {
                    // Bei Sammlungen nur die Meldungen zum eigenen Schnitt (plus Datei-weite / unlesbare)
                    let relevant = faces.count == 1 ? rep.issues : rep.issues.filter {
                        $0.font.isEmpty || $0.font == face.postScriptName || $0.font.hasPrefix("<")
                    }
                    for i in relevant {
                        if i.code <= -101 && i.code > -200 {
                            add(i.code == -102 ? .warning : .error,
                                (i.code == -102 ? "Nicht installierbar: " : "Strukturfehler: ") + i.text)
                        } else if i.code <= -201 && i.code >= -202 {
                            add(.warning, "Spezifikation verletzt: " + i.text)
                        } else if i.code == -301 {
                            add(.warning, i.text)
                        }
                    }
                    if !rep.passed && r.level < .error && rep.maxCode <= -101 && rep.maxCode != -102 {
                        add(.error, "FontValidator meldet Fehler (Code \(rep.maxCode))")
                    }
                    if !rep.installable && rep.maxCode != -100 {
                        add(.warning, "macOS würde diese Schrift nicht installieren")
                    }
                }
            }

            // Eigene Prüfungen
            if descriptors.isEmpty {
                add(.error, "CoreText kann die Datei nicht laden")
                return r
            }
            let d = face.index < descriptors.count ? descriptors[face.index] : descriptors[0]
            let font = CTFontCreateWithFontDescriptor(d, 12, nil)
            if CTFontGetGlyphCount(font) <= 0 { add(.error, "Enthält keine Glyphen") }
            let isLegacy = face.format.isLegacy
            if !isLegacy {
                let tags = tableTags(font)
                if !tags.isEmpty {
                    if !tags.contains("name") { add(.error, "Tabelle 'name' fehlt") }
                    if !tags.contains("cmap") { add(.error, "Tabelle 'cmap' fehlt – keine Zeichenzuordnung") }
                    let outlines: Set<String> = ["glyf", "CFF ", "CFF2", "sbix", "CBDT", "SVG ", "EBDT", "bdat"]
                    if tags.isDisjoint(with: outlines) { add(.warning, "Keine Umriss-Tabelle (glyf/CFF) gefunden") }
                } else {
                    add(.warning, "Tabellen nicht lesbar")
                }
            }
            if (CTFontCopyPostScriptName(font) as String).isEmpty { add(.error, "Kein PostScript-Name") }
            if isLegacy {
                add(.warning, "\(face.format.rawValue): Von Adobe-Programmen seit 2023 nicht mehr unterstützt")
            }
            if face.embedding & 0x0002 != 0 {
                add(.warning, "Einbettung eingeschränkt – PDF-Export kann scheitern")
            } else if face.embedding & 0x0200 != 0 {
                add(.warning, "Nur Bitmap-Einbettung erlaubt")
            }
            return r
        }
    }

    /// Tabellen-Tags einer Schrift. Das CFArray enthält rohe Zahlen statt Objekten.
    static func tableTags(_ font: CTFont) -> Set<String> {
        guard let arr = CTFontCopyAvailableTables(font, []) else { return [] }
        var result = Set<String>()
        for i in 0..<CFArrayGetCount(arr) {
            let raw = UInt(bitPattern: CFArrayGetValueAtIndex(arr, i))
            result.insert(FontScanner.fourCC(UInt32(truncatingIfNeeded: raw)))
        }
        return result
    }
}
