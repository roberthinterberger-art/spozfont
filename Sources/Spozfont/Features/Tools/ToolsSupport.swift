import SwiftUI
import AppKit

/// Gemeinsame Hilfen für die Werkzeuge (Doppelte, Prüfen, Muster, Caches).
enum ToolsSupport {
    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func date(_ t: Double) -> String {
        t > 0 ? dateFormatter.string(from: Date(timeIntervalSince1970: t)) : "–"
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func locationLabel(_ l: FontLocation) -> String {
        switch l {
        case .system: "System"
        case .installed: "Installiert"
        case .library: "Bibliothek"
        }
    }

    static func locationIcon(_ l: FontLocation) -> String {
        switch l {
        case .system: "lock.fill"
        case .installed: "internaldrive"
        case .library: "books.vertical"
        }
    }

    /// Dateien im Finder markieren.
    static func reveal(_ paths: [String]) {
        let urls = Array(Set(paths)).map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Einfache Rückfrage. Gibt `true` zurück, wenn bestätigt.
    @MainActor
    static func confirm(_ title: String, _ text: String, ok: String, destructive: Bool = true) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.alertStyle = destructive ? .warning : .informational
        let b = a.addButton(withTitle: ok)
        b.hasDestructiveAction = destructive
        a.addButton(withTitle: "Abbrechen")
        return a.runModal() == .alertFirstButtonReturn
    }

    /// Versionsvergleich für Schriftversionen („1.010“, „2.1;PS 2.000“, „Version 7.00“).
    /// Haupt- und Nebenversion werden wie Dezimalzahlen verglichen (1.1 = 1.100 > 1.010),
    /// weitere Stellen als ganze Zahlen. Gibt -1, 0 oder 1 zurück.
    static func compareVersions(_ a: String, _ b: String) -> Int {
        func parts(_ s: String) -> (Int, Double, [Int])? {
            guard let r = s.range(of: #"\d+(\.\d+)*"#, options: .regularExpression) else { return nil }
            let comps = s[r].split(separator: ".").map(String.init)
            let major = Int(comps[0].prefix(9)) ?? 0
            let minor = comps.count > 1 ? (Double("0." + comps[1]) ?? 0) : 0
            let rest = comps.dropFirst(2).map { Int($0.prefix(9)) ?? 0 }
            return (major, minor, Array(rest))
        }
        switch (parts(a), parts(b)) {
        case (nil, nil): return 0
        case (nil, _): return -1
        case (_, nil): return 1
        case let (x?, y?):
            if x.0 != y.0 { return x.0 < y.0 ? -1 : 1 }
            if x.1 != y.1 { return x.1 < y.1 ? -1 : 1 }
            for i in 0..<max(x.2.count, y.2.count) {
                let p = i < x.2.count ? x.2[i] : 0, q = i < y.2.count ? y.2[i] : 0
                if p != q { return p < q ? -1 : 1 }
            }
            return 0
        }
    }

    /// Rangfolge der Formate für „welche Kopie behalten?“: OpenType vor TrueType vor Type 1.
    static func formatRank(_ f: FontFormat) -> Int {
        switch f {
        case .openTypePS: 6
        case .openTypeTT: 5
        case .collection: 4
        case .trueType: 3
        case .woff2, .woff: 2
        case .dfont: 1
        case .type1, .bitmap, .unknown: 0
        }
    }

    /// Besser nach Format und Version – ohne Rücksicht darauf, wo die Datei liegt.
    static func isBetterFont(_ a: FontFace, than b: FontFace) -> Bool {
        let fa = formatRank(a.format), fb = formatRank(b.format)
        if fa != fb { return fa > fb }
        return compareVersions(a.version, b.version) > 0
    }

    /// `true`, wenn `a` gegenüber `b` die bessere Kopie ist.
    /// Erst das Format (modern vor alt), die Version zählt nur bei gleichem Format –
    /// alte Koffer tragen oft Texte wie „Macromedia Fontographer 4.1.5“ statt echter Versionsnummern.
    static func isPreferred(_ a: FontFace, over b: FontFace) -> Bool {
        // System-/installierte Schriften zuerst: sie sind immer aktiv und lassen sich nicht entfernen –
        // eine Bibliotheks-Kopie daneben wird von Programmen ohnehin nicht benutzt.
        let la = a.location != .library, lb = b.location != .library
        if la != lb { return la }
        let fa = formatRank(a.format), fb = formatRank(b.format)
        if fa != fb { return fa > fb }
        let v = compareVersions(a.version, b.version)
        if v != 0 { return v > 0 }
        if a.modified != b.modified { return a.modified > b.modified }
        return a.path < b.path
    }

    /// Externes Programm ausführen (blockierend – nur außerhalb des Hauptthreads aufrufen).
    static func run(_ tool: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

extension LibraryStore {
    /// Gruppen doppelter Schnitte (gleicher PostScript-Name, verschiedene Dateien).
    var duplicateGroups: [DuplicateGroup] {
        let dups = duplicatePostScriptNames
        guard !dups.isEmpty else { return [] }
        var byPS: [String: [FontFace]] = [:]
        for f in faces where dups.contains(f.postScriptName) { byPS[f.postScriptName, default: []].append(f) }
        return byPS.compactMap { ps, list in
            var seen = Set<String>()
            let copies = list.filter { seen.insert($0.path).inserted }
                .sorted { ToolsSupport.isPreferred($0, over: $1) }
            guard copies.count > 1 else { return nil }
            return DuplicateGroup(postScriptName: ps, copies: copies)
        }
        .sorted { $0.postScriptName.localizedStandardCompare($1.postScriptName) == .orderedAscending }
    }

    /// In einer Gruppe nur die empfohlene Kopie aktiv lassen. Gibt die Zahl nicht abschaltbarer Kopien zurück.
    @discardableResult
    func keepOnlyRecommended(_ groups: [DuplicateGroup]) -> Int {
        var off: [FontFace] = [], on: [FontFace] = []
        var locked = 0
        for g in groups {
            let rec = g.recommended
            let activeOthers = g.others.filter { isActive($0) }
            // Nur dort eingreifen, wo eine andere Kopie aktiv ist – sonst würde jede doppelte Schrift neu aktiviert.
            guard !activeOthers.isEmpty else { continue }
            for c in activeOthers {
                if c.location == .library { off.append(c) } else { locked += 1 }
            }
            if rec.location == .library && !isActive(rec) { on.append(rec) }
        }
        // Eine Datei kann mehrere Schnitte enthalten: nur abschalten, wenn JEDE Schrift darin anderswo aktiv bleibt
        // (sonst ginge z. B. eine Schrift verloren, die es nur in diesem Koffer gibt).
        let keepPaths = Set(on.map(\.path))
        let recByName = Dictionary(groups.map { ($0.postScriptName, $0.recommended) }, uniquingKeysWith: { a, _ in a })
        let facesByPath = Dictionary(grouping: faces, by: \.path)
        off.removeAll { f in
            if keepPaths.contains(f.path) { return true }
            return (facesByPath[f.path] ?? [f]).contains { g in
                guard let rec = recByName[g.postScriptName], rec.path != f.path else { return true }   // einmalig oder selbst empfohlen
                return !(isActive(rec) || keepPaths.contains(rec.path) || rec.location != .library)
            }
        }
        if !off.isEmpty { setActive(off, false) }
        if !on.isEmpty { setActive(on, true) }
        if off.isEmpty && on.isEmpty {
            statusMessage = locked > 0
                ? "\(locked) Kopie\(locked == 1 ? "" : "n") liegen im System-/Schriftenordner und lassen sich nicht abschalten."
                : "Nichts zu tun – es ist bereits nur die empfohlene Kopie aktiv."
        }
        return locked
    }
}

/// Mehrere Dateien mit gleichem PostScript-Namen.
struct DuplicateGroup: Identifiable, Hashable {
    let postScriptName: String
    /// Sortiert: empfohlene Kopie zuerst.
    let copies: [FontFace]
    var id: String { postScriptName }
    var recommended: FontFace { copies[0] }
    var others: [FontFace] { Array(copies.dropFirst()) }
}

/// Kleines farbiges Etikett.
struct ToolBadge: View {
    let text: String
    var color: Color = .accentColor
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
