import AppKit
import SQLite3

/// Übernimmt die in FontExplorer X Pro aktivierten Schriften.
/// FontExplorers Datenbank wird nur gelesen (als Kopie), nie verändert.
/// Aktiviert wird immer die Kopie aus der Spozfont-Bibliothek (~/Schriften);
/// Schriften, die es dort nicht gibt, werden nach ~/Schriften/Aus FontExplorer kopiert.
enum FontExplorerImport {
    struct Entry: Sendable {
        let postScriptName: String
        let path: String   // Datei in FontExplorers eigener Bibliothek
    }

    struct Report {
        var activated = 0
        var copiedFolders = 0
        var notFound: [String] = []
    }

    static var databaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Linotype/FontExplorer X/FontExplorer X.fexdb")
    }

    static var fontExplorerLibrary: String { NSHomeDirectory() + "/FontExplorer X" }

    static var isAvailable: Bool { FileManager.default.fileExists(atPath: databaseURL.path) }

    /// Liest alle aktivierten Schnitte aus FontExplorers Datenbank.
    static func readActive() throws -> [Entry] {
        try withDatabase { db in
            try query(db, "SELECT f.psName, c.path FROM fonts f JOIN containers c ON c.containerID = f.containerID WHERE c.activate = 1") { stmt in
                guard let ps = text(stmt, 0), let path = text(stmt, 1) else { return nil }
                return Entry(postScriptName: ps, path: path)
            }
        }
    }

    // MARK: Gruppen & Sets

    /// Ein Eintrag aus FontExplorers Seitenleiste: Gruppe (Ordner) oder Set.
    struct Node: Identifiable, Sendable {
        let id: Int64
        let title: String
        let parent: Int64
        var children: [Node] = []
        var entries: [Entry] = []          // Schriften direkt in diesem Set
        /// Alle Schriften im Teilbaum.
        var allEntries: [Entry] { entries + children.flatMap(\.allEntries) }
        var fontCount: Int { Set(allEntries.map(\.postScriptName)).count }
        /// Ohne leere Sets/Ordner.
        func pruned() -> Node? {
            var n = self
            n.children = children.compactMap { $0.pruned() }
            return n.entries.isEmpty && n.children.isEmpty ? nil : n
        }
    }

    /// Oberste Gruppen und Sets aus FontExplorer (leere weggelassen), alphabetisch.
    static func readGroups() throws -> [Node] {
        try withDatabase { db in
            // Typ 7 = Set, 8 = Gruppe (andere Typen sind feste Einträge wie „Aktivierte Fonts“)
            let items = try query(db, "SELECT serialID, title, parentSerialID FROM sourceItems WHERE type IN (7, 8)") { stmt in
                Node(id: sqlite3_column_int64(stmt, 0), title: text(stmt, 1) ?? "Ohne Namen", parent: sqlite3_column_int64(stmt, 2))
            }
            let members = try query(db, """
                SELECT sc.serialID, f.psName, c.path FROM setContainers sc
                JOIN containers c ON c.containerID = sc.containerID
                JOIN fonts f ON f.containerID = c.containerID
                """) { stmt -> (Int64, Entry)? in
                guard let ps = text(stmt, 1), let path = text(stmt, 2) else { return nil }
                return (sqlite3_column_int64(stmt, 0), Entry(postScriptName: ps, path: path))
            }
            var entries: [Int64: [Entry]] = [:]
            for (id, e) in members { entries[id, default: []].append(e) }
            var byParent: [Int64: [Node]] = [:]
            for var n in items {
                n.entries = entries[n.id] ?? []
                byParent[n.parent, default: []].append(n)
            }
            func build(_ n: Node, depth: Int) -> Node {
                var n = n
                if depth < 20 {
                    n.children = (byParent[n.id] ?? []).map { build($0, depth: depth + 1) }
                        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                }
                return n
            }
            return (byParent[0] ?? []).map { build($0, depth: 0) }.compactMap { $0.pruned() }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    // MARK: SQLite

    private static func text(_ stmt: OpaquePointer?, _ col: Int32) -> String? {
        sqlite3_column_text(stmt, col).map { String(cString: $0) }
    }

    private static func query<T>(_ db: OpaquePointer?, _ sql: String, _ row: (OpaquePointer?) -> T?) throws -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw ImportError.message("Unbekanntes Format der FontExplorer-Datenbank.")
        }
        defer { sqlite3_finalize(stmt) }
        var result: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW { if let v = row(stmt) { result.append(v) } }
        return result
    }

    /// Öffnet eine Kopie der Datenbank nur zum Lesen (FontExplorer hält das Original offen).
    private static func withDatabase<T>(_ body: (OpaquePointer?) throws -> T) throws -> T {
        let fm = FileManager.default
        // Kopie lesen: FontExplorer hält die Datenbank offen.
        let tmp = fm.temporaryDirectory.appendingPathComponent("spozfont-fex-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let copy = tmp.appendingPathComponent("db.fexdb")
        try fm.copyItem(at: databaseURL, to: copy)
        for ext in ["-wal", "-shm"] {
            let side = URL(fileURLWithPath: databaseURL.path + ext)
            if fm.fileExists(atPath: side.path) { try? fm.copyItem(at: side, to: URL(fileURLWithPath: copy.path + ext)) }
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw ImportError.message("Die FontExplorer-Datenbank lässt sich nicht öffnen.")
        }
        defer { sqlite3_close(db) }
        return try body(db)
    }

    enum ImportError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { m } else { nil } }
    }
}

extension LibraryStore {
    /// Fragt nach und übernimmt dann die in FontExplorer aktiven Schriften.
    func importActiveFromFontExplorer() {
        guard FontExplorerImport.isAvailable else {
            alertMessage = "Keine FontExplorer-Datenbank gefunden."
            return
        }
        guard let target = folders.first(where: { !$0.hasPrefix(FontExplorerImport.fontExplorerLibrary) }) else {
            alertMessage = "Bitte zuerst einen Bibliotheksordner (z. B. ~/Schriften) hinzufügen."
            return
        }
        let entries: [FontExplorerImport.Entry]
        do { entries = try FontExplorerImport.readActive() } catch {
            alertMessage = error.localizedDescription
            return
        }
        guard !entries.isEmpty else {
            alertMessage = "In FontExplorer sind keine Schriften aktiviert."
            return
        }

        let alert = NSAlert()
        alert.messageText = "Aktive Schriften aus FontExplorer übernehmen?"
        alert.informativeText = """
        In FontExplorer sind \(Set(entries.map(\.postScriptName)).count) Schnitte aktiviert. \
        Spozfont aktiviert dieselben Schriften aus „\((target as NSString).lastPathComponent)“. \
        Gibt es dort mehrere Kopien, wird die empfohlene genommen.

        Fehlende Schriften werden aus FontExplorers Bibliothek nach „\((target as NSString).lastPathComponent)/Aus FontExplorer“ kopiert. \
        FontExplorer selbst wird nicht verändert.
        """
        alert.addButton(withTitle: "Übernehmen")
        alert.addButton(withTitle: "Abbrechen")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task { await runFontExplorerImport(entries, target: target) }
    }

    private func runFontExplorerImport(_ entries: [FontExplorerImport.Entry], target: String) async {
        statusMessage = "Übernehme Schriften aus FontExplorer …"
        var report = FontExplorerImport.Report()
        let wanted = Set(entries.map(\.postScriptName))

        // 1. Was fehlt in der Bibliothek? → Ordner aus FontExplorers Bibliothek kopieren.
        let missing = wanted.subtracting(libraryMatches(for: wanted).keys)
        if !missing.isEmpty {
            let sourceFolders = Set(entries.filter { missing.contains($0.postScriptName) && Self.isInFontExplorerLibrary($0.path) }
                .map { ($0.path as NSString).deletingLastPathComponent })
            let dest = (target as NSString).appendingPathComponent("Aus FontExplorer")
            let copied = await Task.detached(priority: .userInitiated) {
                Self.copyFolders(Array(sourceFolders), into: dest)
            }.value
            report.copiedFolders = copied.count
            if !copied.errors.isEmpty {
                alertMessage = "Einige Schriften konnten nicht kopiert werden:\n\n" + copied.errors.prefix(10).joined(separator: "\n")
            }
            if copied.count > 0 { await rescanAndWait() }
        }

        // 2. Je PostScript-Name die empfohlene Kopie aus der Bibliothek aktivieren.
        let matches = libraryMatches(for: wanted)
        report.notFound = wanted.subtracting(matches.keys).sorted()
        let toActivate = matches.values.filter { !isActive($0) }
        report.activated = matches.count
        if !toActivate.isEmpty { setActive(toActivate, true) }

        var text = "\(report.activated) Schnitte aus FontExplorer sind jetzt in Spozfont aktiv."
        if report.copiedFolders > 0 { text += "\n\(report.copiedFolders) Schriftordner wurden nach „Aus FontExplorer“ kopiert." }
        if !report.notFound.isEmpty {
            text += "\n\nNicht gefunden (\(report.notFound.count)):\n" + report.notFound.prefix(20).joined(separator: ", ")
        }
        text += "\n\nWichtig: In FontExplorer sind diese Schriften noch zusätzlich aktiv. Bitte dort deaktivieren oder FontExplorer beenden, damit es keine Konflikte gibt."
        statusMessage = "\(report.activated) Schnitte aus FontExplorer übernommen."
        alertMessage = text
    }

    /// PostScript-Name → empfohlene Kopie in der Spozfont-Bibliothek (ohne FontExplorers Ordner).
    func libraryMatches(for names: Set<String>) -> [String: FontFace] {
        let fex = FontExplorerImport.fontExplorerLibrary
        var byPS: [String: [FontFace]] = [:]
        // Auch System-/installierte Schriften zählen als vorhanden – sonst würden Systemordner „nachkopiert“
        for f in faces where names.contains(f.postScriptName) && !f.path.hasPrefix(fex + "/") {
            byPS[f.postScriptName, default: []].append(f)
        }
        return byPS.compactMapValues { $0.sorted { ToolsSupport.isPreferred($0, over: $1) }.first }
    }

    /// Kopiert ganze Schriftordner (mit Resource Forks und Begleitdateien). Vorhandene werden nicht überschrieben.
    /// Liegt die Datei in FontExplorers eigener Bibliothek (~/FontExplorer X/…)? Nur von dort wird kopiert.
    nonisolated static func isInFontExplorerLibrary(_ path: String) -> Bool {
        path.hasPrefix(NSHomeDirectory() + "/FontExplorer X/")
    }

    nonisolated static func copyFolders(_ folders: [String], into dest: String) -> (count: Int, errors: [String]) {
        let fm = FileManager.default
        var count = 0, errors: [String] = []
        do { try fm.createDirectory(atPath: dest, withIntermediateDirectories: true) } catch {
            return (0, [error.localizedDescription])
        }
        for src in folders.sorted() {
            let target = (dest as NSString).appendingPathComponent((src as NSString).lastPathComponent)
            if fm.fileExists(atPath: target) { continue }
            do { try fm.copyItem(atPath: src, toPath: target); count += 1 } catch {
                errors.append("\((src as NSString).lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (count, errors)
    }
}

extension LibraryStore {
    /// Übernimmt FontExplorer-Gruppen als Set-Ordner. Fehlende Schriften werden in die Bibliothek kopiert,
    /// aktiviert wird nichts. Gleichnamige, früher übernommene Ordner werden ersetzt.
    func importFontExplorerGroups(_ roots: [FontExplorerImport.Node], target: String) async {
        statusMessage = "Übernehme Sets aus FontExplorer …"
        let all = roots.flatMap(\.allEntries)
        let wanted = Set(all.map(\.postScriptName))

        var copiedFolders = 0
        let missing = wanted.subtracting(libraryMatches(for: wanted).keys)
        if !missing.isEmpty {
            // Nur aus FontExplorers eigener Bibliothek kopieren – nie System-, Adobe- oder eigene Bibliotheksordner
            let sourceFolders = Set(all.filter { missing.contains($0.postScriptName) && Self.isInFontExplorerLibrary($0.path) }
                .map { ($0.path as NSString).deletingLastPathComponent })
            let dest = (target as NSString).appendingPathComponent("Aus FontExplorer")
            let copied = await Task.detached(priority: .userInitiated) { Self.copyFolders(Array(sourceFolders), into: dest) }.value
            copiedFolders = copied.count
            if !copied.errors.isEmpty {
                alertMessage = "Einige Schriften konnten nicht kopiert werden:\n\n" + copied.errors.prefix(10).joined(separator: "\n")
            }
            if copied.count > 0 { await rescanAndWait() }
        }

        let matches = libraryMatches(for: wanted)
        var newFolders: [SetFolder] = [], newSets: [FontSet] = []
        func makeSet(_ name: String, _ entries: [FontExplorerImport.Entry], parent: UUID?) {
            var seen = Set<String>()
            let faces = entries.compactMap { matches[$0.postScriptName] }.filter { seen.insert($0.id).inserted }
            guard !faces.isEmpty else { return }
            newSets.append(FontSet(name: name, faceIDs: faces.map(\.id), postScriptNames: faces.map(\.postScriptName), parentID: parent))
        }
        func add(_ node: FontExplorerImport.Node, parent: UUID?) {
            if node.children.isEmpty {
                makeSet(node.title, node.entries, parent: parent)
            } else {
                let folder = SetFolder(name: node.title, parentID: parent)
                newFolders.append(folder)
                if !node.entries.isEmpty { makeSet(node.title, node.entries, parent: folder.id) }
                for c in node.children { add(c, parent: folder.id) }
            }
        }
        // Gleichnamiges ersetzen – aber nur nach Rückfrage, es könnte auch ein eigener Ordner/ein eigenes Set sein
        for root in roots {
            let sameFolders = setFolders.filter { $0.parentID == nil && $0.name == root.title }
            let sameSets = root.children.isEmpty ? sets.filter { $0.parentID == nil && $0.name == root.title } : []
            if !sameFolders.isEmpty || !sameSets.isEmpty {
                let replace = ToolsSupport.confirm(
                    "„\(root.title)“ gibt es schon",
                    "In Spozfont gibt es bereits \(sameFolders.isEmpty ? "ein Set" : "einen Set-Ordner") mit diesem Namen – zum Beispiel von einer früheren Übernahme. Ersetzen? Sonst wird die Übernahme zusätzlich angelegt.",
                    ok: "Ersetzen", destructive: true)
                if replace {
                    for f in sameFolders { deleteSetFolder(f.id) }
                    let ids = Set(sameSets.map(\.id))
                    sets.removeAll { ids.contains($0.id) }
                }
            }
            add(root, parent: nil)
        }
        setFolders += newFolders
        sets += newSets

        let notFound = wanted.subtracting(matches.keys).sorted()
        var text = "\(roots.count == 1 ? "1 Ordner" : "\(roots.count) Ordner") mit \(newSets.count) Sets und \(matches.count) Schnitten übernommen. Aktiviert wurde nichts."
        if copiedFolders > 0 { text += "\n\(copiedFolders) fehlende Schriften wurden nach „Aus FontExplorer“ kopiert." }
        if !notFound.isEmpty { text += "\n\nNicht gefunden (\(notFound.count)):\n" + notFound.prefix(20).joined(separator: ", ") }
        statusMessage = "Sets aus FontExplorer übernommen."
        alertMessage = text
    }
}
