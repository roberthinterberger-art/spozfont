import AppKit

/// Wandelt PostScript-Type-1-Schriften mit FontForge in OpenType (.otf) um.
/// Die eigentliche Arbeit macht Resources/Spozfont/convert_type1.py (Umrisse 1:1, Kerning aus dem Koffer).
enum FontConverter {
    struct Job: Codable, Sendable {
        let ps: String
        /// Die Schrift selbst, ihre Begleitdateien, danach weitere Koffer im Ordner (nur für das Kerning).
        let files: [String]
        let out: String
        /// Wie viele der `files` zur Schrift selbst gehören.
        var own: Int = 1
    }

    struct Result: Sendable {
        let job: Job
        let ok: Bool
        let error: String?
        let kernPairs: Int
        /// Fehlerart: „no_outlines“ (nur Bildschirmschrift), „crash“ (FontForge abgestürzt), „exists“, „error“, „timeout“.
        var code: String? = nil

        /// Wirklich nicht umwandelbar (nicht: schon umgewandelt o. Ä.)
        var isUnconvertible: Bool { !ok && (code == "no_outlines" || code == "crash") }
    }

    /// FontForge: zuerst in der App (falls eingebaut), dann Homebrew.
    static var fontForgeURL: URL? {
        var candidates: [String] = []
        if let res = Bundle.main.resourcePath { candidates.append(res + "/fontforge/bin/fontforge") }
        candidates += ["/opt/homebrew/bin/fontforge", "/usr/local/bin/fontforge"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }

    /// Mac-Schriftkoffer in einem Ordner (Dateityp „FFIL“ oder Endung .suit).
    static func suitcases(in dir: String) -> [String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).compactMap { name -> String? in
            let p = (dir as NSString).appendingPathComponent(name)
            if name.lowercased().hasSuffix(".suit") { return p }
            guard let code = (try? fm.attributesOfItem(atPath: p))?[.hfsTypeCode] as? NSNumber,
                  code.uint32Value == 0x4646_494C else { return nil }
            return p
        }
    }

    static var scriptURL: URL? { Bundle.main.url(forResource: "convert_type1", withExtension: "py") }

    static var isAvailable: Bool { fontForgeURL != nil && scriptURL != nil }

    /// Ordnername für die umgewandelten Schriften (innerhalb des Bibliotheksordners).
    static let targetFolderName = "Umgewandelt (OpenType)"

    /// Führt die Aufträge aus. `progress` wird nach jedem Auftrag aufgerufen (im Hintergrund).
    /// Stürzt FontForge an einer Schrift ab (z. B. alte Multiple-Master-Schriften), wird sie als Fehler vermerkt
    /// und FontForge mit den restlichen Aufträgen neu gestartet – ein Absturz reißt nicht mehr alles mit.
    static func run(_ jobs: [Job], progress: @escaping @Sendable (Int) -> Void) async throws -> [Result] {
        guard let ff = fontForgeURL, let script = scriptURL else {
            throw FontExplorerImport.ImportError.message("FontForge wurde nicht gefunden. Im Fenster „In OpenType umwandeln“ steht, wie du es installierst.")
        }
        return try await Task.detached(priority: .userInitiated) {
            var results = [Result?](repeating: nil, count: jobs.count)
            var done = 0
            var start = 0
            var anySuccess = false, silentStarts = 0
            while start < jobs.count {
                let batch = Array(jobs[start...])
                let answers = try runBatch(batch, ff: ff, script: script) { i, r in
                    results[start + i] = r
                    if r.ok { anySuccess = true }
                    done += 1
                    progress(done)
                }
                // FontForge liefert gar nichts (startet nicht richtig)? Dann abbrechen, statt jede Schrift als kaputt zu melden.
                silentStarts = answers == 0 ? silentStarts + 1 : 0
                if !anySuccess && silentStarts >= 2 {
                    throw FontExplorerImport.ImportError.message("FontForge startet nicht richtig – es wurde nichts umgewandelt und nichts verändert.")
                }
                // Erste Lücke = die Schrift, an der FontForge abgestürzt ist (Antworten kommen der Reihe nach)
                guard answers < batch.count else { break }
                let crashed = start + answers
                try? FileManager.default.removeItem(atPath: jobs[crashed].out)   // halbfertige Datei weg
                results[crashed] = Result(job: jobs[crashed], ok: false,
                                          error: "FontForge ist an dieser Schrift abgestürzt oder hängen geblieben (beschädigt oder exotisches Format, z. B. Multiple Master)",
                                          kernPairs: 0, code: "crash")
                done += 1
                progress(done)
                start = crashed + 1
            }
            return results.enumerated().map { i, r in
                r ?? Result(job: jobs[i], ok: false, error: "Keine Antwort von FontForge", kernPairs: 0)
            }
        }.value
    }

    /// Zeitstempel, den mehrere Threads lesen/schreiben.
    private final class Stamp: @unchecked Sendable {
        private var value: Date
        private let lock = NSLock()
        init(_ d: Date) { value = d }
        func get() -> Date { lock.lock(); defer { lock.unlock() }; return value }
        func set(_ d: Date) { lock.lock(); value = d; lock.unlock() }
    }

    /// Ein FontForge-Durchlauf. Gibt zurück, wie viele Aufträge der Reihe nach beantwortet wurden.
    private static func runBatch(_ jobs: [Job], ff: URL, script: URL, onResult: (Int, Result) -> Void) throws -> Int {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("spozfont-convert-\(UUID().uuidString).json")
        try JSONEncoder().encode(jobs).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let p = Process()
        p.executableURL = ff
        p.arguments = ["-quiet", "-lang=py", "-script", script.path, tmp.path]
        var env = ProcessInfo.processInfo.environment
        // Per Doppelklick gestartete Apps haben keine Spracheinstellung – ohne UTF-8 scheitert FontForge
        // an Pfaden mit Umlauten oder Sonderzeichen („SCRIPT SCHÖN“, „ƒ“).
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        // Eingebautes FontForge: Python-Grundbibliothek aus der App, nichts vom System mischen
        let home = ff.deletingLastPathComponent().deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: home.appendingPathComponent("python-version").path) {
            env["PYTHONHOME"] = home.path
            env["PYTHONNOUSERSITE"] = "1"
            env.removeValue(forKey: "PYTHONPATH")
        }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()

        // Wachhund: kommt 2 Minuten lang keine Antwort, hängt FontForge an einer Schrift → beenden (gilt dann als Absturz)
        let lastLine = Stamp(Date())
        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watchdog.schedule(deadline: .now() + 10, repeating: 10)
        watchdog.setEventHandler { if p.isRunning && Date().timeIntervalSince(lastLine.get()) > 120 { p.terminate() } }
        watchdog.resume()
        defer { watchdog.cancel() }

        struct Line: Decodable { let i: Int; let ok: Bool; let error: String?; let kern: Int?; let code: String? }
        var answered = 0
        var buffer = Data()
        let handle = out.fileHandleForReading
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                guard let line = try? JSONDecoder().decode(Line.self, from: lineData), line.i < jobs.count else { continue }
                onResult(line.i, Result(job: jobs[line.i], ok: line.ok, error: line.error, kernPairs: line.kern ?? 0, code: line.code))
                answered = max(answered, line.i + 1)
                lastLine.set(Date())
            }
        }
        p.waitUntilExit()
        return answered
    }
}

extension LibraryStore {
    /// Type-1-Schnitte aus einer Auswahl.
    func convertibleFaces(_ faces: [FontFace]) -> [FontFace] {
        faces.filter { $0.format == .type1 && $0.location == .library }
    }

    /// Bibliotheksordner, in dem eine Datei liegt.
    private func libraryRoot(of path: String) -> String? {
        folders.filter { path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    /// Aufträge bauen: Zielordner spiegelt die Ordnerstruktur unter „Umgewandelt (OpenType)“.
    func conversionJobs(for faces: [FontFace]) -> [FontConverter.Job] {
        var seenOut = Set<String>()
        var suitcasesByDir: [String: [String]] = [:]
        return faces.compactMap { f in
            guard let root = libraryRoot(of: f.path) else { return nil }
            let target = (root as NSString).appendingPathComponent(FontConverter.targetFolderName)
            guard !f.path.hasPrefix(target + "/") else { return nil }
            let relDir = (f.path as NSString).deletingLastPathComponent.dropFirst(root.count)
            let safePS = f.postScriptName.replacingOccurrences(of: "/", with: "-")
            let out = target + relDir + "/" + safePS + ".otf"
            guard seenOut.insert(out).inserted else { return nil }
            // Alle Koffer im selben Ordner mitgeben: das Kerning steckt im Koffer und wird über den PostScript-Namen gefunden,
            // auch wenn die Zuordnung Koffer ↔ Druckerdatei beim Einlesen nicht geklappt hat.
            let dir = (f.path as NSString).deletingLastPathComponent
            if suitcasesByDir[dir] == nil { suitcasesByDir[dir] = FontConverter.suitcases(in: dir) }
            var files = [f.path] + (companions[f.path] ?? [])
            let own = files.count
            files += (suitcasesByDir[dir] ?? []).filter { !files.contains($0) }
            return FontConverter.Job(ps: f.postScriptName, files: files, out: out, own: own)
        }
    }

    struct ConversionSummary {
        var converted = 0
        var failed: [(name: String, error: String)] = []
        var trashedFiles = 0
        var kernMissing = 0
        /// Schnitte, die sich nicht umwandeln ließen (zum Wegräumen).
        var failedFaces: [FontFace] = []
    }

    /// Umwandeln → alte deaktivieren und (optional) in den Papierkorb → neu einlesen → neue aktivieren, wo die alten aktiv waren.
    func convert(_ faces: [FontFace], trashOld: Bool, progress: @escaping @Sendable (Int) -> Void) async -> ConversionSummary {
        var summary = ConversionSummary()
        let jobs = conversionJobs(for: faces)
        let results: [FontConverter.Result]
        do { results = try await FontConverter.run(jobs, progress: progress) } catch {
            summary.failed = [("FontForge", error.localizedDescription)]
            return summary
        }
        let okPS = Set(results.filter(\.ok).map(\.job.ps))
        // Erfolg zählt pro DATEI + Name – eine geglückte Kopie woanders macht eine fehlgeschlagene nicht „erledigt“
        let okKeys = Set(results.filter(\.ok).map { ($0.job.files.first ?? "") + "|" + $0.job.ps })
        var okNamesByDir: [String: Set<String>] = [:]
        for r in results where r.ok { okNamesByDir[((r.job.files.first ?? "") as NSString).deletingLastPathComponent, default: []].insert(r.job.ps) }
        summary.converted = results.filter(\.ok).count
        summary.kernMissing = results.filter { $0.ok && $0.kernPairs == 0 }.count
        summary.failed = results.filter { !$0.ok }.map { ($0.job.ps, $0.error ?? "Unbekannter Fehler") }
        let failedKeys = Set(results.filter(\.isUnconvertible).map { ($0.job.files.first ?? "") + "|" + $0.job.ps })
        summary.failedFaces = faces.filter { failedKeys.contains($0.path + "|" + $0.postScriptName) }

        // Welche alten waren aktiv? → nach dem Umwandeln die neuen aktivieren
        let wasActive = Set(faces.filter { isActive($0) && okPS.contains($0.postScriptName) }.map(\.postScriptName))
        let newOutByPS = Dictionary(results.filter(\.ok).map { ($0.job.ps, $0.job.out) }, uniquingKeysWith: { a, _ in a })

        if trashOld {
            // Nur Dateien wegräumen, deren Schnitte ALLE erfolgreich umgewandelt wurden (Koffer enthalten oft mehrere).
            let byPath = Dictionary(grouping: self.faces.filter { $0.location == .library }, by: \.path)
            var trashPaths: [String] = []
            for path in Set(faces.map(\.path)) {
                let all = byPath[path] ?? []
                guard !all.isEmpty, all.allSatisfy({ okKeys.contains($0.path + "|" + $0.postScriptName) && $0.format == .type1 }) else { continue }
                trashPaths.append(path)
                trashPaths += companions[path] ?? []
                // Windows-Type 1: Metrik-/Infodateien mit gleichem Namen gehören dazu
                if ["pfb", "pfa"].contains((path as NSString).pathExtension.lowercased()) {
                    let stem = (path as NSString).deletingPathExtension
                    for ext in ["afm", "AFM", "pfm", "PFM", "inf", "INF"] where FileManager.default.fileExists(atPath: stem + "." + ext) {
                        trashPaths.append(stem + "." + ext)
                    }
                }
            }
            // Koffer, die dadurch verwaisen (alle ihre Schriften sind umgewandelt), mit wegräumen –
            // ohne Druckerdateien kann macOS sie ohnehin nicht mehr laden.
            let modern: Set<FontFormat> = [.openTypePS, .openTypeTT, .trueType, .collection]
            for dir in Set(trashPaths.map { ($0 as NSString).deletingLastPathComponent }) {
                let okHere = okNamesByDir[dir] ?? []
                for suitcase in FontConverter.suitcases(in: dir) where !trashPaths.contains(suitcase) {
                    let fs = byPath[suitcase] ?? []
                    guard !fs.isEmpty, fs.allSatisfy({ okHere.contains($0.postScriptName) && !modern.contains($0.format) }) else { continue }
                    trashPaths.append(suitcase)
                }
            }
            // Vor dem Wegräumen abmelden (Fehler bei ohnehin inaktiven Dateien sind egal)
            if !trashPaths.isEmpty { _ = await FontActivation.deactivate(paths: trashPaths) }
            let trashed = await Task.detached(priority: .utility) {
                trashPaths.reduce(0) { n, p in ((try? FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)) != nil) ? n + 1 : n }
            }.value
            summary.trashedFiles = trashed
        }

        await rescanAndWait()
        let toActivate = wasActive.compactMap { ps in newOutByPS[ps].flatMap { facesByID[$0 + "#0"] } }
        if !toActivate.isEmpty { setActive(toActivate, true) }
        // Alte behalten: die alte Type-1-Kopie abschalten, sonst wären zwei Schriften mit gleichem Namen aktiv
        if !trashOld {
            let oldActive = faces.filter { isActive($0) && okKeys.contains($0.path + "|" + $0.postScriptName) }
            if !oldActive.isEmpty { setActive(oldActive, false) }
        }
        checkActiveStates()
        return summary
    }
}
