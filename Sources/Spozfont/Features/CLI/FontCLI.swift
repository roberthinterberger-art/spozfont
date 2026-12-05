import AppKit
import CoreText

/// Kommandozeile `Spozfont --fonts …`: Schriften abfragen und (mit Bestätigung) aktivieren – für Claude (Bertfinity).
///
/// Sicherheitsregeln:
/// - Liest `index-v3.json` und `library.json` nur, schreibt sie nie. Die laufende App gleicht sich über
///   die CoreText-Benachrichtigung selbst ab.
/// - Aktivieren und Deaktivieren nur nach Bestätigung durch den Nutzer in einem Fenster.
/// - Keine Dateien verschieben, kopieren oder löschen.
enum FontCLI {
    static let usage = """
    Schriften aus Spozfont abfragen und aktivieren:

      Spozfont --fonts list [Suchtext] [--aktiv | --inaktiv] [--bibliothek] [--klasse <Klasse>] [--json]
          Schriftfamilien auflisten (Suchtext in Familien- oder PostScript-Namen;
          --bibliothek: nur eigene Schriften, ohne System- und installierte Schriften)
      Spozfont --fonts info "<Familie>" [--json]
          Alle Schnitte einer Familie mit Status und Datei
      Spozfont --fonts sets [Suchtext]
          Sets mit Ordnerpfad und Anzahl der Schnitte
      Spozfont --fonts doc <Datei> … [--json]
          Welche Schriften ein Dokument braucht (PDF, AI, EPS, PS, IDML, INDD) und ob sie da und aktiv sind
      Spozfont --fonts activate|deactivate [--familie "<Name>"]… [--set "<Name>"]… [--doc <Datei>]…
          Aktivieren oder deaktivieren – der Nutzer bestätigt in einem Fenster

    Klassen: \(FontClass.allCases.map(\.rawValue).joined(separator: ", "))
    Status: aktiv, inaktiv, System (immer aktiv), installiert (liegt in einem Fonts-Ordner, immer aktiv), fehlt
    """

    static func runFromCommandLine() -> Never {
        let args = Array(CommandLine.arguments.drop { $0 != "--fonts" }.dropFirst())
        do {
            try run(args)
            exit(0)
        } catch let e as CLIError {
            FileHandle.standardError.write(Data((e.message + "\n").utf8))
            exit(e.code)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    struct CLIError: Error {
        let message: String
        var code: Int32 = 1
    }

    // MARK: Befehle

    private static func run(_ args: [String]) throws {
        guard let cmd = args.first else { print(usage); return }
        var opts = Options(Array(args.dropFirst()))
        switch cmd {
        case "list": try list(&opts)
        case "info": try info(&opts)
        case "sets": try sets(&opts)
        case "doc": try doc(&opts)
        case "activate": try change(&opts, on: true)
        case "deactivate": try change(&opts, on: false)
        case "help", "-h", "--help": print(usage)
        default: throw CLIError(message: "Unbekannter Befehl „\(cmd)“.\n\n" + usage)
        }
    }

    private static func list(_ o: inout Options) throws {
        let lib = try Library.load()
        let onlyActive = o.flag("--aktiv"), onlyInactive = o.flag("--inaktiv"), json = o.flag("--json")
        let klasse = try o.value("--klasse").map { name -> FontClass in
            guard let c = FontClass.allCases.first(where: { $0.rawValue.localizedCaseInsensitiveCompare(name) == .orderedSame })
            else { throw CLIError(message: "Unbekannte Klasse „\(name)“. Möglich: \(FontClass.allCases.map(\.rawValue).joined(separator: ", "))") }
            return c
        }
        let onlyLibrary = o.flag("--bibliothek")
        let text = o.rest.joined(separator: " ")
        o.rest = []
        try o.finish()
        var rows: [[String: Any]] = []
        for fam in lib.families {
            if !text.isEmpty && !(fam.name.localizedCaseInsensitiveContains(text)
                                  || fam.faces.contains { $0.postScriptName.localizedCaseInsensitiveContains(text) }) { continue }
            if let k = klasse, !fam.classification.belongs(to: k) { continue }
            if onlyLibrary && !fam.faces.contains(where: { $0.location == .library }) { continue }
            let active = fam.faces.filter(lib.isActive).count
            if onlyActive && active == 0 { continue }
            if onlyInactive && active == fam.faces.count { continue }
            rows.append(["familie": fam.name, "klasse": fam.classification.rawValue, "schnitte": fam.faces.count,
                         "aktiv": active, "ort": label(fam.location), "hersteller": fam.foundry])
        }
        if json { printJSON(rows); return }
        for r in rows {
            print("\(r["familie"]!)\t\(r["klasse"]!)\t\(r["aktiv"]!)/\(r["schnitte"]!) aktiv\t\(r["ort"]!)")
        }
        print("— \(rows.count) Familien")
    }

    private static func info(_ o: inout Options) throws {
        let json = o.flag("--json")
        guard let name = o.rest.first else { throw CLIError(message: "Welche Familie? Beispiel: Spozfont --fonts info \"Helvetica Neue\"") }
        o.rest.removeFirst()
        try o.finish()
        let lib = try Library.load()
        let fam = try lib.family(named: name)
        let rows: [[String: Any]] = fam.faces.map { f in
            ["schnitt": f.style, "postscript": f.postScriptName, "format": f.format.rawValue, "status": lib.status(f),
             "gewicht": f.weightClass, "kursiv": f.italic, "variabel": f.variableAxes, "version": f.version,
             "klasse": f.classification.rawValue, "datei": f.path]
        }
        if json { printJSON(["familie": fam.name, "hersteller": fam.foundry, "schnitte": rows]); return }
        print("\(fam.name) – \(fam.classification.rawValue)\(fam.foundry.isEmpty ? "" : ", \(fam.foundry)")")
        for r in rows { print("  \(r["schnitt"]!)\t\(r["status"]!)\t\(r["format"]!)\t\(r["postscript"]!)\t\(r["datei"]!)") }
    }

    private static func sets(_ o: inout Options) throws {
        let text = o.rest.joined(separator: " ")
        o.rest = []
        try o.finish()
        let lib = try Library.load()
        var n = 0
        for s in lib.sets.sorted(by: { lib.setPath($0).localizedStandardCompare(lib.setPath($1)) == .orderedAscending }) {
            let path = lib.setPath(s)
            if !text.isEmpty && !path.localizedCaseInsensitiveContains(text) { continue }
            let m = lib.members(of: s)
            print("\(path)\t\(m.count) Schnitte, \(m.filter(lib.isActive).count) aktiv")
            n += 1
        }
        print("— \(n) Sets")
    }

    private static func doc(_ o: inout Options) throws {
        let json = o.flag("--json")
        let files = o.rest
        o.rest = []
        try o.finish()
        guard !files.isEmpty else { throw CLIError(message: "Welche Datei? Beispiel: Spozfont --fonts doc /pfad/datei.indd") }
        let lib = try Library.load()
        let lookup = DocumentFontLookup(faces: lib.faces, isActive: lib.isActive)
        var rows: [[String: Any]] = []
        for used in try documentFonts(files) {
            let face = lookup.face(for: used)
            var r: [String: Any] = ["schrift": used.displayFamilyStyle.isEmpty ? used.postScriptName : used.displayFamilyStyle,
                                    "postscript": used.postScriptName, "status": face.map(lib.status) ?? "fehlt"]
            if let e = used.embedded { r["eingebettet"] = e }
            if let f = face { r["familie"] = f.family; r["datei"] = f.path }
            rows.append(r)
        }
        if json { printJSON(rows); return }
        for r in rows {
            let emb = (r["eingebettet"] as? Bool) == true ? " (im Dokument eingebettet)" : ""
            print("\(r["schrift"]!)\t\(r["status"]!)\(emb)\t\(r["datei"] ?? "")")
        }
        let missing = rows.filter { ($0["status"] as? String) == "fehlt" }.count
        let inactive = rows.filter { ($0["status"] as? String) == "inaktiv" }.count
        print("— \(rows.count) Schriften, \(inactive) inaktiv, \(missing) fehlen")
    }

    private static func change(_ o: inout Options, on: Bool) throws {
        let fams = o.values("--familie"), setNames = o.values("--set"), docs = o.values("--doc")
        try o.finish()
        guard !(fams.isEmpty && setNames.isEmpty && docs.isEmpty) else {
            throw CLIError(message: "Was soll \(on ? "aktiviert" : "deaktiviert") werden? Mit --familie, --set oder --doc angeben.")
        }
        let lib = try Library.load()
        var faces: [FontFace] = []
        var what: [String] = []
        for name in fams { let f = try lib.family(named: name); faces += f.faces; what.append("Familie „\(f.name)“") }
        for name in setNames { let s = try lib.set(named: name); faces += lib.members(of: s); what.append("Set „\(lib.setPath(s))“") }
        if !docs.isEmpty {
            let lookup = DocumentFontLookup(faces: lib.faces, isActive: lib.isActive)
            faces += try documentFonts(docs).compactMap { lookup.face(for: $0) }
            what.append(docs.count == 1 ? "Schriften aus „\((docs[0] as NSString).lastPathComponent)“" : "Schriften aus \(docs.count) Dokumenten")
        }
        // Nur Bibliotheksschriften lassen sich schalten; nur die, deren Zustand sich wirklich ändert
        var seen = Set<String>()
        let todo = faces.filter { $0.location == .library && lib.isActive($0) != on && seen.insert($0.path).inserted }
        guard !todo.isEmpty else {
            print("Nichts zu tun: alle betroffenen Schriften sind schon \(on ? "aktiv" : "inaktiv") oder System-/installierte Schriften.")
            return
        }
        let famNames = Array(Set(todo.map(\.family))).sorted()
        guard confirm(on: on, what: what, faceCount: todo.count, families: famNames) else {
            throw CLIError(message: "Abgebrochen: Der Nutzer hat nicht bestätigt.", code: 2)
        }
        let paths = todo.map(\.path)
        let all = Array(Set(paths + paths.flatMap { lib.companions[$0] ?? [] }))
        let errors = wait { on ? await FontActivation.activate(paths: all) : await FontActivation.deactivate(paths: all) }
        let ok = paths.filter { FontActivation.isActive(path: $0) == on }.count
        print("\(ok) von \(paths.count) Schnitten aus \(famNames.count) Familien \(on ? "aktiviert" : "deaktiviert").")
        if !errors.isEmpty {
            throw CLIError(message: "Fehler:\n" + errors.prefix(20).joined(separator: "\n"))
        }
    }

    // MARK: Bestätigung

    private static func confirm(on: Bool, what: [String], faceCount: Int, families: [String]) -> Bool {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Claude möchte \(faceCount) Schnitt\(faceCount == 1 ? "" : "e") aus \(families.count) Famili\(families.count == 1 ? "e" : "en") \(on ? "aktivieren" : "deaktivieren")"
        let shown = families.prefix(15).joined(separator: ", ") + (families.count > 15 ? " … und \(families.count - 15) weitere" : "")
        alert.informativeText = "Auftrag: \(what.joined(separator: ", "))\n\nFamilien: \(shown)\n\nDie Dateien bleiben, wo sie sind. Du kannst das in Spozfont jederzeit rückgängig machen."
        alert.addButton(withTitle: on ? "Aktivieren" : "Deaktivieren")
        alert.addButton(withTitle: "Abbrechen")
        alert.window.level = .floating
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: Hilfen

    private static func documentFonts(_ files: [String]) throws -> [UsedFont] {
        var all: [UsedFont] = []
        for path in files {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { throw CLIError(message: "Datei nicht gefunden: \(path)") }
            guard DocumentFontReader.isSupported(url) else {
                throw CLIError(message: "Format nicht unterstützt: \(url.lastPathComponent). Möglich: \(DocumentFontReader.supportedExtensions.sorted().joined(separator: ", "))")
            }
            all += try DocumentFontReader.fonts(in: url)
        }
        // Aus INDD-Binärdaten kommen manchmal leere Namen oder Bruchstücke mit Steuerzeichen – die helfen niemandem
        return DocumentFontReader.merge(all).filter { f in
            let n = f.postScriptName
            return !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && n.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }
    }

    private static func label(_ l: FontLocation) -> String {
        switch l { case .system: "System"; case .installed: "installiert"; case .library: "Bibliothek" }
    }

    private static func printJSON(_ v: Any) {
        guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
        print(String(decoding: d, as: UTF8.self))
    }

    /// Async-Arbeit aus dem synchronen Kommandozeilen-Ablauf abwarten.
    private final class WaitBox<T>: @unchecked Sendable { var value: T? }

    private static func wait<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T {
        let box = WaitBox<T>(), done = DispatchSemaphore(value: 0)
        Task.detached { box.value = await work(); done.signal() }
        done.wait()
        return box.value!
    }

    /// Einfache Auswertung der Argumente: --schalter, --name wert (mehrfach möglich), Rest.
    struct Options {
        var rest: [String] = []
        private var pairs: [(String, String)] = []
        private var flags: Set<String> = []
        private var used: Set<String> = []
        private static let valued: Set<String> = ["--klasse", "--familie", "--set", "--doc"]

        init(_ args: [String]) {
            var i = 0
            while i < args.count {
                let a = args[i]
                if Self.valued.contains(a), i + 1 < args.count { pairs.append((a, args[i + 1])); i += 2; continue }
                if a.hasPrefix("--") { flags.insert(a) } else { rest.append(a) }
                i += 1
            }
        }
        mutating func flag(_ n: String) -> Bool { used.insert(n); return flags.contains(n) }
        mutating func value(_ n: String) -> String? { used.insert(n); return pairs.last { $0.0 == n }?.1 }
        mutating func values(_ n: String) -> [String] { used.insert(n); return pairs.filter { $0.0 == n }.map(\.1) }
        func finish() throws {
            if let bad = flags.subtracting(used).first { throw CLIError(message: "Unbekannte Option „\(bad)“.\n\n" + FontCLI.usage) }
            if !rest.isEmpty { throw CLIError(message: "Unerwartet: \(rest.joined(separator: " ")).\n\n" + FontCLI.usage) }
        }
    }
}

// MARK: - Bibliothek nur lesen

/// Liest die gespeicherte Bibliothek von Spozfont, ohne etwas zu verändern.
private struct Library {
    let faces: [FontFace]
    let families: [FontFamily]
    let companions: [String: [String]]
    let sets: [FontSet]
    let setFolders: [UUID: SetFolder]
    private let byID: [String: FontFace]
    private let byPS: [String: [FontFace]]

    private struct Saved: Decodable {
        var folders: [String]?
        var showSystemFonts: Bool?
        var sets: [FontSet]?
        var setFolders: [SetFolder]?
        var classManual: [String: String]?
        var classAuto: [String: String]?
    }

    /// Wie `LibraryStore.systemRoots` (dort an den MainActor gebunden).
    static let systemRoots = ["/System/Library/Fonts", "/Library/Fonts", NSHomeDirectory() + "/Library/Fonts"]

    static func load() throws -> Library {
        let libURL = FontScanner.supportDir.appendingPathComponent("library.json")
        let saved: Saved
        if let data = try? Data(contentsOf: libURL) {
            guard let s = try? JSONDecoder().decode(Saved.self, from: data) else {
                throw FontCLI.CLIError(message: "Die Spozfont-Bibliothek (library.json) ist nicht lesbar.")
            }
            saved = s
        } else {
            saved = Saved()
        }
        let roots = (saved.folders ?? []) + ((saved.showSystemFonts ?? true) ? systemRoots : [])
        let idx = FontScanner.loadIndex().filter { path, _ in roots.contains { path == $0 || path.hasPrefix($0 + "/") } }
        guard !idx.isEmpty else {
            throw FontCLI.CLIError(message: "Spozfont hat noch keine Schriften eingelesen. Bitte Spozfont einmal öffnen und Schriftordner hinzufügen.")
        }
        let c = FontScanner.consolidate(idx)
        // Klassen wie in der App: von Hand gesetzt vor automatisch
        let manual = (saved.classManual ?? [:]).compactMapValues(FontClass.init(rawValue:))
        let auto = (saved.classAuto ?? [:]).compactMapValues(FontClass.init(rawValue:))
        let all = c.faces.map { f -> FontFace in
            guard let k = manual[f.family] ?? auto[f.family] else { return f }
            var g = f; g.classification = k; return g
        }
        // versteckte Systemschriften („.SF NS“ …) wie in den Schriftmenüs von macOS weglassen
        let faces = all.filter { !$0.family.hasPrefix(".") }
        let fams = Dictionary(grouping: faces, by: \.family)
            .map { FontFamily(name: $0.key, faces: $0.value.sorted { $0.styleSortKey < $1.styleSortKey }) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Library(faces: faces, families: fams, companions: c.companions, sets: saved.sets ?? [],
                       setFolders: Dictionary((saved.setFolders ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }),
                       byID: Dictionary(faces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }),
                       byPS: Dictionary(grouping: faces, by: \.postScriptName))
    }

    /// Echter Zustand bei macOS (nicht der gespeicherte).
    func isActive(_ f: FontFace) -> Bool { f.location != .library || FontActivation.isActive(path: f.path) }

    func status(_ f: FontFace) -> String {
        switch f.location {
        case .system: "System"
        case .installed: "installiert"
        case .library: FontActivation.isActive(path: f.path) ? "aktiv" : "inaktiv"
        }
    }

    func family(named name: String) throws -> FontFamily {
        if let f = families.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return f }
        let similar = families.filter { $0.name.localizedCaseInsensitiveContains(name) }.prefix(10).map(\.name)
        throw FontCLI.CLIError(message: "Keine Familie „\(name)“." + (similar.isEmpty ? "" : " Meintest du: \(similar.joined(separator: ", "))?"))
    }

    func set(named name: String) throws -> FontSet {
        let hits = sets.filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame || setPath($0).localizedCaseInsensitiveCompare(name) == .orderedSame }
        if hits.count == 1 { return hits[0] }
        if hits.count > 1 {
            throw FontCLI.CLIError(message: "Mehrere Sets heißen „\(name)“. Bitte den ganzen Pfad angeben:\n" + hits.map(setPath).joined(separator: "\n"))
        }
        let similar = sets.map(setPath).filter { $0.localizedCaseInsensitiveContains(name) }.prefix(10)
        throw FontCLI.CLIError(message: "Kein Set „\(name)“." + (similar.isEmpty ? "" : " Meintest du:\n" + similar.joined(separator: "\n")))
    }

    /// „Ordner/Unterordner/Set“
    func setPath(_ s: FontSet) -> String {
        var parts = [s.name], parent = s.parentID, guardCount = 0
        while let p = parent, let folder = setFolders[p], guardCount < 50 {
            parts.insert(folder.name, at: 0); parent = folder.parentID; guardCount += 1
        }
        return parts.joined(separator: "/")
    }

    /// Wie `LibraryStore.members(of:)`: erst über die Kennung, sonst per PostScript-Name die beste Kopie.
    func members(of s: FontSet) -> [FontFace] {
        var result = s.faceIDs.compactMap { byID[$0] }
        if result.count < s.faceIDs.count {
            let found = Set(result.map(\.postScriptName))
            for name in Set(s.postScriptNames).subtracting(found) {
                if let best = byPS[name]?.sorted(by: { ToolsSupport.isPreferred($0, over: $1) }).first { result.append(best) }
            }
        }
        return result
    }
}
