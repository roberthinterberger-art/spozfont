import Foundation
import CryptoKit

/// Auswertung der Doppelten: Konflikte, identische Kopien, ersetzbare Type-1-Kopien.
struct DuplicateAnalysis {
    /// PostScript-Namen, bei denen mehr als eine Kopie aktiv ist.
    var conflicts: Set<String> = []
    /// Bibliotheksdateien, die Byte für Byte einer anderen Kopie gleichen (die andere bleibt).
    var identicalRedundant: Set<String> = []
    /// Überflüssige Kopie → die Kopie, die bleibt.
    var keeperOf: [String: String] = [:]
    /// PostScript-Namen mit identischen Kopien.
    var identicalNames: Set<String> = []
    /// Type-1-Bibliotheksdateien, deren Schnitte es alle auch in modernem Format gibt.
    var replaceableType1: Set<String> = []
    var replaceableNames: Set<String> = []
    /// Bibliotheksdateien, deren Schriften es alle anderswo als empfohlene Kopie gibt (für „Alle aufräumen“).
    var nonRecommended: Set<String> = []
    /// Dateien, die beim Aufräumen bleiben.
    var keepers: Set<String> = []
    /// Wurden die Dateiinhalte schon verglichen?
    var hashed = false
}

extension LibraryStore {
    /// Datei samt Begleitdateien (Druckerdateien bei Mac-Koffern) – so wird eine Kopie verglichen und weggeräumt.
    func unitPaths(_ path: String) -> [String] {
        var out = [path] + (companions[path] ?? [])
        // Windows-Type 1: Metrik-/Infodateien mit gleichem Namen gehören dazu
        if ["pfb", "pfa"].contains((path as NSString).pathExtension.lowercased()) {
            let stem = (path as NSString).deletingPathExtension
            for ext in ["afm", "AFM", "pfm", "PFM", "inf", "INF"] where FileManager.default.fileExists(atPath: stem + "." + ext) {
                out.append(stem + "." + ext)
            }
        }
        return out
    }

    // MARK: Auswerten

    func analyzeDuplicates(_ groups: [DuplicateGroup]) -> DuplicateAnalysis {
        var a = DuplicateAnalysis()
        a.hashed = !contentHashes.isEmpty

        // Konflikte: mehr als eine aktive Kopie
        for g in groups where g.copies.filter({ isActive($0) }).count > 1 { a.conflicts.insert(g.postScriptName) }

        let facesByPath = Dictionary(grouping: faces, by: \.path)
        let allPaths = Set(groups.flatMap { $0.copies.map(\.path) })

        // Identische Kopien: nach Prüfsumme bündeln, je Bündel genau EINE Datei behalten
        if a.hashed {
            var byHash: [String: [String]] = [:]
            for p in allPaths { if let h = contentHashes[p] { byHash[h, default: []].append(p) } }
            for (_, paths) in byHash where paths.count > 1 {
                let sorted = paths.sorted { x, y in
                    let fx = facesByPath[x]?.first, fy = facesByPath[y]?.first
                    guard let fx, let fy else { return x < y }
                    // System/installiert zuerst (lässt sich ohnehin nicht wegräumen), dann aktive, dann die bessere Kopie
                    let sx = fx.location != .library, sy = fy.location != .library
                    if sx != sy { return sx }
                    let ax = isActive(fx), ay = isActive(fy)
                    if ax != ay { return ax }
                    return ToolsSupport.isPreferred(fx, over: fy)
                }
                let keeper = sorted[0]
                for p in sorted.dropFirst() where facesByPath[p]?.first?.location == .library {
                    a.identicalRedundant.insert(p)
                    a.keeperOf[p] = keeper
                    for f in facesByPath[p] ?? [] { a.identicalNames.insert(f.postScriptName) }
                }
            }
        }

        // „Alle aufräumen“: pro DATEI entscheiden, welche bleiben.
        // Ist eine Datei schon gesetzt, deckt sie auch ihre anderen Schnitte ab (wenn das Format nicht schlechter ist) –
        // sonst blieben z. B. zwei gleiche Koffer stehen, weil jeder für einen anderen Schnitt „empfohlen“ war.
        let dupNames = Set(groups.map(\.postScriptName))
        // Dateien mit einer Schrift, die es nur dort gibt, bleiben ohnehin – sie zuerst setzen,
        // damit sie ihre doppelten Schnitte gleich mit abdecken.
        var keepers = Set(allPaths.filter { p in (facesByPath[p] ?? []).contains { !dupNames.contains($0.postScriptName) } })
        let ordered = groups.sorted { (facesByPath[$0.recommended.path]?.count ?? 1) > (facesByPath[$1.recommended.path]?.count ?? 1) }
        for g in ordered {
            let best = g.recommended
            if best.location != .library {
                keepers.insert(best.path)   // Systemkopie: immer da
                // Ist deine eigene Kopie besser (neueres Format/Version, z. B. eine gekaufte OpenType), bleibt sie trotzdem
                if let lib = g.copies.filter({ $0.location == .library }).sorted(by: { ToolsSupport.isBetterFont($0, than: $1) }).first,
                   ToolsSupport.isBetterFont(lib, than: best) { keepers.insert(lib.path) }
                continue
            }
            // Abgedeckt, wenn eine ohnehin bleibende Datei die Schrift schon enthält – gleich gut oder in einem
            // modernen Format (OpenType/TrueType). Dann ist eine einzelne Extra-Datei überflüssig.
            let modernRank = ToolsSupport.formatRank(.trueType)
            let covered = g.copies.contains { c in
                guard keepers.contains(c.path) else { return false }
                let r = ToolsSupport.formatRank(c.format)
                // gleich gutes Format (oder modern) UND keine ältere Version als die empfohlene
                return (r >= ToolsSupport.formatRank(best.format) || r >= modernRank)
                    && ToolsSupport.compareVersions(c.version, best.version) >= 0
            }
            if !covered { keepers.insert(best.path) }
        }
        // Wegräumen nur, wenn ALLE Schriften der Datei doppelt sind und jede eine bleibende Kopie in einer anderen Datei hat.
        var keptNames = Set<String>()
        for k in keepers { for f in facesByPath[k] ?? [] { keptNames.insert(f.postScriptName) } }
        for g in groups where g.copies.contains(where: { $0.location != .library }) { keptNames.insert(g.postScriptName) }
        for p in allPaths where !keepers.contains(p) {
            guard let fs = facesByPath[p], let first = fs.first, first.location == .library,
                  fs.allSatisfy({ keptNames.contains($0.postScriptName) }) else { continue }
            a.nonRecommended.insert(p)
        }
        a.keepers = keepers

        // Type 1, wo es eine moderne Version gibt (OpenType/TrueType …) – nur ganze Dateien
        let modern = Set(faces.filter { !$0.format.isLegacy }.map(\.postScriptName))
        for p in allPaths {
            guard let fs = facesByPath[p], let first = fs.first, first.location == .library,
                  fs.allSatisfy({ $0.format == .type1 && modern.contains($0.postScriptName) }) else { continue }
            a.replaceableType1.insert(p)
            for f in fs { a.replaceableNames.insert(f.postScriptName) }
        }
        return a
    }

    // MARK: Inhalte vergleichen

    /// Prüfsummen für alle Kopien berechnen. Gehasht wird nur, wo es eine andere Kopie gleicher Größe gibt.
    func computeContentHashes(_ groups: [DuplicateGroup], progress: @escaping @Sendable (Int, Int) -> Void) async {
        let paths = Array(Set(groups.flatMap { $0.copies.map(\.path) }))
        let units = paths.map { ($0, unitPaths($0)) }
        let result = await Task.detached(priority: .userInitiated) { () -> [String: String] in
            func size(_ p: String) -> Int64 {
                Int64((try? URL(fileURLWithPath: p).resourceValues(forKeys: [.totalFileSizeKey]).totalFileSize) ?? 0)
            }
            var bySize: [Int64: [(String, [String])]] = [:]
            for u in units { bySize[u.1.reduce(0) { $0 + size($1) }, default: []].append(u) }
            let todo = bySize.values.filter { $0.count > 1 }.flatMap { $0 }
            var hashes: [String: String] = [:]
            var done = 0
            progress(0, todo.count)
            await withTaskGroup(of: (String, String?).self) { group in
                var index = 0
                for _ in 0..<4 where index < todo.count {
                    let (path, files) = todo[index]; index += 1
                    group.addTask { (path, Self.unitHash(files)) }
                }
                for await (path, h) in group {
                    if let h { hashes[path] = h }
                    done += 1
                    if done % 50 == 0 || done == todo.count { progress(done, todo.count) }
                    if index < todo.count {
                        let (path, files) = todo[index]; index += 1
                        group.addTask { (path, Self.unitHash(files)) }
                    }
                }
            }
            return hashes
        }.value
        // Leeres Ergebnis trotzdem als „verglichen“ merken
        contentHashes = result.isEmpty ? ["": ""] : result
    }

    /// Prüfsumme über Daten- und Ressourcenteil aller Dateien einer Kopie (Dateinamen spielen keine Rolle).
    nonisolated static func unitHash(_ files: [String]) -> String? {
        var digests: [String] = []
        for f in files {
            var h = SHA256()
            var any = false
            for p in [f, f + "/..namedfork/rsrc"] {
                guard let fh = FileHandle(forReadingAtPath: p) else { continue }
                defer { try? fh.close() }
                while let chunk = try? fh.read(upToCount: 1 << 20), !chunk.isEmpty { h.update(data: chunk); any = true }
                h.update(data: Data([0xFF]))   // Trenner zwischen Daten- und Ressourcenteil
            }
            guard any else { return nil }
            digests.append(h.finalize().map { String(format: "%02x", $0) }.joined())
        }
        return digests.sorted().joined(separator: "|")
    }

    // MARK: Aufräumen

    /// Identische Kopien in den Papierkorb. War eine davon aktiv, wird stattdessen die bleibende aktiviert.
    func trashIdenticalCopies(_ a: DuplicateAnalysis) async -> (trashed: Int, errors: [String]) {
        let paths = Array(a.identicalRedundant)
        let keepers = Set(paths.filter { activePaths.contains($0) }.compactMap { a.keeperOf[$0] })
        return await replaceAndTrash(paths, activateInstead: Array(keepers))
    }

    /// Type-1-Kopien in den Papierkorb, wo es die Schrift modern gibt. War eine aktiv, wird die moderne aktiviert.
    func trashReplaceableType1(_ a: DuplicateAnalysis) async -> (trashed: Int, errors: [String]) {
        let paths = Array(a.replaceableType1)
        let activeNames = Set(faces.filter { a.replaceableType1.contains($0.path) && isActive($0) }.map(\.postScriptName))
        var activate: [String] = []
        for ps in activeNames {
            let modern = faces.filter { $0.postScriptName == ps && !$0.format.isLegacy }
            if modern.contains(where: { isActive($0) }) { continue }
            if let best = modern.filter({ $0.location == .library }).sorted(by: { ToolsSupport.isPreferred($0, over: $1) }).first {
                activate.append(best.path)
            }
        }
        return await replaceAndTrash(paths, activateInstead: Array(Set(activate)))
    }

    /// Alle nicht empfohlenen Kopien in den Papierkorb. War eine aktiv, wird die empfohlene aktiviert.
    func trashAllButRecommended(_ a: DuplicateAnalysis, groups: [DuplicateGroup]) async -> (trashed: Int, errors: [String]) {
        let paths = Array(a.nonRecommended)
        let activeNames = Set(faces.filter { a.nonRecommended.contains($0.path) && isActive($0) }.map(\.postScriptName))
        // Ersatz aktivieren: die bleibende Kopie (in einer behaltenen Datei) – Systemschriften sind ohnehin aktiv
        let activate = groups.filter { activeNames.contains($0.postScriptName) }.compactMap { g -> String? in
            if g.copies.contains(where: { $0.location != .library }) { return nil }
            let kept = g.copies.first { a.keepers.contains($0.path) } ?? g.recommended
            return isActive(kept) ? nil : kept.path
        }
        return await replaceAndTrash(paths, activateInstead: Array(Set(activate)))
    }

    /// Schriftdateien (samt Begleitdateien) in den Papierkorb – vorher abmelden, danach neu einlesen.
    func trashFaces(_ list: [FontFace]) async -> (trashed: Int, errors: [String]) {
        let paths = Array(Set(list.filter { $0.location == .library }.map(\.path)))
        return await replaceAndTrash(paths, activateInstead: [])
    }

    private func replaceAndTrash(_ paths: [String], activateInstead: [String]) async -> (trashed: Int, errors: [String]) {
        guard !paths.isEmpty else { return (0, []) }
        if !activateInstead.isEmpty {
            _ = await FontActivation.activate(paths: activateInstead.flatMap { unitPaths($0) })
        }
        let files = paths.flatMap { unitPaths($0) }
        _ = await FontActivation.deactivate(paths: files)   // Fehler bei ohnehin inaktiven Dateien sind egal
        let errors = await Task.detached(priority: .utility) { () -> [String] in
            var errors: [String] = []
            for p in files {
                do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) }
                catch { errors.append("\((p as NSString).lastPathComponent): \(error.localizedDescription)") }
            }
            return errors
        }.value
        contentHashes = [:]   // Bestand hat sich geändert
        await rescanAndWait()
        checkActiveStates()
        return (paths.count, errors)
    }
}
