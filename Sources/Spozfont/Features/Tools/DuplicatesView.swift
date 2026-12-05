import SwiftUI
import AppKit

/// Doppelte Schriften: gleicher PostScript-Name in mehreren Dateien.
struct DuplicatesView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// Zum Löschen markierte Dateipfade.
    @ViewState private var marked: Set<String> = []
    @ViewState private var working = false
    @ViewState private var filter: Filter = .all
    @ViewState private var hashProgress: (done: Int, total: Int)?

    enum Filter: Hashable { case all, conflicts, identical, type1 }

    var body: some View {
        let all = store.duplicateGroups
        let analysis = store.analyzeDuplicates(all)
        let groups = filtered(all, analysis)
        VStack(spacing: 0) {
            header(all)
            filterBar(all, analysis)
            Divider()
            if filter == .identical && !analysis.hashed {
                identicalIntro
            } else if groups.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "checkmark.seal", description: Text(emptyText))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(groups) { g in
                        Section {
                            ForEach(g.copies, id: \.path) { c in row(c, recommended: c.path == g.recommended.path, analysis: analysis) }
                        } header: {
                            groupHeader(g)
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
            }
            Divider()
            footer(groups, analysis)
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 520, idealHeight: 600)
        .onChange(of: filter) { marked.removeAll() }   // keine unsichtbaren Markierungen mitnehmen
    }

    // MARK: Filter

    private var emptyTitle: String {
        switch filter {
        case .all: "Keine doppelten Schriften"
        case .conflicts: "Keine Konflikte"
        case .identical: "Keine identischen Kopien"
        case .type1: "Keine ersetzbaren Type-1-Dateien"
        }
    }

    private var emptyText: String {
        switch filter {
        case .all: store.ignoredDuplicateCount > 0
            ? "Alle übrigen sind als „Ist in Ordnung“ markiert."
            : "Jeder PostScript-Name kommt nur in einer Datei vor."
        case .conflicts: "Von keiner doppelten Schrift ist mehr als eine Kopie aktiv."
        case .identical: "Die doppelten Dateien unterscheiden sich alle im Inhalt."
        case .type1: "Keine Type-1-Datei hat eine moderne Version als Ersatz."
        }
    }

    private func filtered(_ groups: [DuplicateGroup], _ a: DuplicateAnalysis) -> [DuplicateGroup] {
        switch filter {
        case .all: groups
        case .conflicts: groups.filter { a.conflicts.contains($0.postScriptName) }
        case .identical: groups.filter { a.identicalNames.contains($0.postScriptName) }
        case .type1: groups.filter { a.replaceableNames.contains($0.postScriptName) }
        }
    }

    private func filterBar(_ groups: [DuplicateGroup], _ a: DuplicateAnalysis) -> some View {
        HStack {
            Picker("Zeigen", selection: $filter) {
                Text("Alle (\(groups.count))").tag(Filter.all)
                Text("Nur Konflikte (\(a.conflicts.count))").tag(Filter.conflicts)
                Text(a.hashed ? "Identische (\(a.identicalNames.count))" : "Identische").tag(Filter.identical)
                Text("Type 1 ersetzbar (\(a.replaceableNames.count))").tag(Filter.type1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
        .help(filterHelp)
    }

    private var filterHelp: String {
        switch filter {
        case .all: "Alle Schriften, die es mehrfach gibt."
        case .conflicts: "Mehr als eine Kopie ist gleichzeitig aktiv – das sind die Fälle, die wirklich Probleme machen."
        case .identical: "Kopien, die Byte für Byte gleich sind – gefahrlos aufzuräumen, eine bleibt."
        case .type1: "Type-1-Kopien, die es auch als OpenType/TrueType gibt."
        }
    }

    private var identicalIntro: some View {
        VStack(spacing: 14) {
            Image(systemName: "equal.square").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Identische Kopien finden").font(.title3.bold())
            Text("Spozfont vergleicht den Inhalt aller doppelten Dateien (auch den versteckten Ressourcenteil alter Mac-Schriften). Dateien, die Byte für Byte gleich sind, lassen sich gefahrlos aufräumen – je Datei bleibt genau eine Kopie.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 480)
            if let p = hashProgress {
                ProgressView(value: Double(p.done), total: Double(max(1, p.total))).frame(maxWidth: 320)
                Text("Vergleiche \(p.done) von \(p.total) Dateien …").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Button("Inhalte vergleichen") { startHashing() }.buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func startHashing() {
        hashProgress = (0, 0)
        let groups = store.duplicateGroups
        Task {
            await store.computeContentHashes(groups) { done, total in
                Task { @MainActor in hashProgress = (done, total) }
            }
            hashProgress = nil
        }
    }

    // MARK: Teile

    private func header(_ groups: [DuplicateGroup]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "square.on.square.badge.person.crop")
                .font(.system(size: 28)).foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)
            VStack(alignment: .leading, spacing: 4) {
                Text("Doppelte Schriften").font(.title2.bold())
                Text("Liegt derselbe PostScript-Name in mehreren Dateien vor, entscheidet macOS bzw. das Programm zufällig, welche Kopie benutzt wird. Dann laufen Texte anders, Dokumente melden „geänderte Schrift“ oder PDFs enthalten die falsche Version. Am besten bleibt pro Schnitt nur eine Kopie aktiv – empfohlen wird das modernste Format (OpenType vor TrueType vor Type 1), bei gleichem Format die neueste Version, dann das jüngste Änderungsdatum.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !groups.isEmpty {
                    Text("\(groups.count) Schnitt\(groups.count == 1 ? "" : "e") mit \(groups.reduce(0) { $0 + $1.copies.count }) Dateien")
                        .font(.callout.weight(.medium)).monospacedDigit()
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func groupHeader(_ g: DuplicateGroup) -> some View {
        HStack {
            Image(systemName: "textformat")
            Text(g.postScriptName).font(.headline)
            Text(g.recommended.family + " " + g.recommended.style).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button("Nur empfohlene aktiv lassen") { store.keepOnlyRecommended([g]) }
                .controlSize(.small)
                .help("Alle anderen Kopien aus der Bibliothek deaktivieren")
            Button("Ist in Ordnung") { store.ignoredDuplicates.insert(g.postScriptName) }
                .controlSize(.small)
                .help("Bewusst behalten (z. B. Familie auf zwei Dateien verteilt) – zählt dann nicht mehr als doppelt")
        }
        .padding(.vertical, 2)
    }

    private func row(_ c: FontFace, recommended: Bool, analysis: DuplicateAnalysis) -> some View {
        let active = store.isActive(c)
        let canTrash = c.location != .system
        return HStack(alignment: .center, spacing: 10) {
            Toggle("", isOn: Binding(
                get: { marked.contains(c.path) },
                set: { if $0 { marked.insert(c.path) } else { marked.remove(c.path) } }))
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(!canTrash)
                .help(canTrash ? "Für „In den Papierkorb“ markieren" : "Systemschriften sind geschützt")
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(active ? .green : .secondary)
                .help(active ? "Aktiv" : "Inaktiv")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(c.fileName).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if recommended { ToolBadge(text: "Empfohlen", color: .green) }
                    ToolBadge(text: ToolsSupport.locationLabel(c.location),
                              color: c.location == .library ? .accentColor : .secondary)
                    if c.format.isLegacy { ToolBadge(text: "Veraltet", color: .orange) }
                    if analysis.identicalRedundant.contains(c.path) { ToolBadge(text: "Identische Kopie", color: .purple) }
                    if analysis.replaceableType1.contains(c.path) { ToolBadge(text: "Ersetzbar", color: .pink) }
                }
                Text((c.path as NSString).deletingLastPathComponent)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                HStack(spacing: 14) {
                    Label(c.version.isEmpty ? "–" : c.version, systemImage: "number")
                    Label(c.format.rawValue, systemImage: "doc")
                    Label(ToolsSupport.size(c.fileSize), systemImage: "externaldrive")
                    Label(ToolsSupport.date(c.modified), systemImage: "calendar")
                }
                .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { ToolsSupport.reveal([c.path]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Im Finder zeigen")
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button("Im Finder zeigen") { ToolsSupport.reveal([c.path]) }
            if c.location == .library {
                Button(active ? "Deaktivieren" : "Aktivieren") { store.setActive([c], !active) }
            }
        }
    }

    private func footer(_ groups: [DuplicateGroup], _ a: DuplicateAnalysis) -> some View {
        HStack {
            if filter == .all && !a.nonRecommended.isEmpty {
                Button(role: .destructive) { cleanAll(a, groups) } label: {
                    Label("Aufräumen: \(a.nonRecommended.count) Dateien …", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(working)
            } else if filter == .identical && !a.identicalRedundant.isEmpty {
                Button(role: .destructive) { cleanIdentical(a) } label: {
                    Label("\(a.identicalRedundant.count) identische Kopien in den Papierkorb …", systemImage: "trash")
                }
                .disabled(working)
            } else if filter == .type1 && !a.replaceableType1.isEmpty {
                Button(role: .destructive) { cleanType1(a) } label: {
                    Label("\(a.replaceableType1.count) Type-1-Dateien in den Papierkorb …", systemImage: "trash")
                }
                .disabled(working)
            }
            Button { store.keepOnlyRecommended(groups) } label: {
                Label("Nur Empfohlene aktiv", systemImage: "checkmark.seal")
            }
            .disabled(groups.isEmpty)
            .help("Überall nur die empfohlene Kopie aktiv lassen")
            Button("Im Finder zeigen") { ToolsSupport.reveal(Array(marked)) }
                .disabled(marked.isEmpty)
            Button(role: .destructive) { trashMarked() } label: {
                Label("In den Papierkorb …", systemImage: "trash")
            }
            .disabled(marked.isEmpty || working)
            if working { ProgressView().controlSize(.small) }
            if store.ignoredDuplicateCount > 0 {
                Button("\(store.ignoredDuplicateCount) bewusst behaltene wieder zeigen") { store.ignoredDuplicates = [] }
                    .controlSize(.small)
            }
            Spacer()
            if !store.statusMessage.isEmpty {
                Text(store.statusMessage).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    // MARK: Aufräumen

    private func cleanAll(_ a: DuplicateAnalysis, _ groups: [DuplicateGroup]) {
        guard ToolsSupport.confirm(
            "\(a.nonRecommended.count) doppelte Dateien in den Papierkorb legen?",
            "Von jeder Schrift bleibt die empfohlene Kopie (modernstes Format, dann neueste Version). Alle anderen Kopien kommen in den Papierkorb. Dateien mit Schriften, die es nur dort gibt, bleiben unangetastet.\n\nWar eine weggeräumte Kopie aktiv, wird die empfohlene aktiviert. Sets finden die bleibende Kopie automatisch.\n\nHinweis: Verschiedene Versionen können leicht andere Laufweiten haben – in alten Dokumenten kann sich der Umbruch verschieben. Du kannst alles aus dem Papierkorb zurückholen.",
            ok: "Aufräumen") else { return }
        runCleanup { await store.trashAllButRecommended(a, groups: groups) }
    }

    private func cleanIdentical(_ a: DuplicateAnalysis) {
        guard ToolsSupport.confirm(
            "\(a.identicalRedundant.count) identische Kopien in den Papierkorb legen?",
            "Diese Dateien sind Byte für Byte gleich mit einer anderen Kopie, die bleibt. War eine davon aktiv, wird stattdessen die bleibende Kopie aktiviert. Sets finden die bleibende Kopie automatisch.\n\nDu kannst die Dateien aus dem Papierkorb zurückholen.",
            ok: "In den Papierkorb") else { return }
        runCleanup { await store.trashIdenticalCopies(a) }
    }

    private func cleanType1(_ a: DuplicateAnalysis) {
        guard ToolsSupport.confirm(
            "\(a.replaceableType1.count) Type-1-Dateien in den Papierkorb legen?",
            "Alle Schnitte in diesen Dateien gibt es auch als OpenType oder TrueType. War eine Type-1-Kopie aktiv, wird stattdessen die moderne Version aktiviert.\n\nAchtung: Die moderne Version kann leicht andere Laufweiten haben – in alten Dokumenten kann sich der Umbruch verschieben. Du kannst die Dateien aus dem Papierkorb zurückholen.",
            ok: "In den Papierkorb") else { return }
        runCleanup { await store.trashReplaceableType1(a) }
    }

    private func runCleanup(_ action: @escaping () async -> (trashed: Int, errors: [String])) {
        working = true
        Task {
            let r = await action()
            working = false
            marked.removeAll()
            store.statusMessage = "\(r.trashed) Kopie\(r.trashed == 1 ? "" : "n") in den Papierkorb gelegt."
            if !r.errors.isEmpty {
                store.alertMessage = "Einige Dateien konnten nicht in den Papierkorb gelegt werden:\n\n" + r.errors.prefix(12).joined(separator: "\n")
            }
        }
    }

    // MARK: Papierkorb

    private func trashMarked() {
        let paths = marked.sorted()
        guard !paths.isEmpty else { return }
        let names = paths.prefix(8).map { "• " + ($0 as NSString).lastPathComponent }.joined(separator: "\n")
            + (paths.count > 8 ? "\n… und \(paths.count - 8) weitere" : "")
        guard ToolsSupport.confirm(
            "\(paths.count) Datei\(paths.count == 1 ? "" : "en") in den Papierkorb legen?",
            names + "\n\nAktive Kopien werden vorher deaktiviert. Du kannst die Dateien aus dem Papierkorb zurückholen.",
            ok: "In den Papierkorb") else { return }

        // Wie alle anderen Aufräum-Wege: Begleitdateien mit, vorher abmelden, Prüfsummen verwerfen
        let list = store.faces.filter { paths.contains($0.path) }
        marked.removeAll()
        runCleanup { await store.trashFaces(list) }
    }
}
