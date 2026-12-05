import SwiftUI

struct SidebarView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List(selection: Binding(get: { store.source }, set: { if let s = $0 { store.source = s } })) {
            Section("Bibliothek") {
                row("Alle Schriften", "textformat", .all, count: store.faces.count)
                row("Aktiv", "checkmark.circle", .active, count: store.activeCount)
                row("Inaktiv", "circle", .inactive)
                row("Meine Bibliothek", "books.vertical", .library)
                row("System & installiert", "desktopcomputer", .system)
                row("Favoriten", "star", .favorites)
                row("Zuletzt aktiviert", "clock", .recent)
            }

            Section {
                ForEach(store.childFolders(of: nil)) { folder in
                    SetFolderRow(folder: folder)
                }
                ForEach(store.childSets(of: nil)) { set in
                    SetRow(set: set)
                }
                ForEach(store.smartSets) { s in
                    row(s.name, "gearshape.2", .smart(s.id))
                        .contextMenu {
                            Button("Bearbeiten …") { store.sheet = .smartSet(s) }
                            Button("Alle aktivieren") {
                                store.setActive(store.faces.filter { s.matches($0, isActive: store.isActive($0)) }, true)
                            }
                            Divider()
                            Button("Löschen", role: .destructive) {
                                guard ToolsSupport.confirm("Intelligentes Set „\(s.name)“ löschen?", "Die Schriften selbst bleiben unverändert.", ok: "Löschen") else { return }
                                store.smartSets.removeAll { $0.id == s.id }
                                if store.source == .smart(s.id) { store.source = .all }
                            }
                        }
                }
            } header: {
                HStack {
                    Text("Sets")
                    Spacer()
                    Menu {
                        Button("Neues Set …") {
                            if let n = askName("Neues Set", "Name") {
                                let set = store.createSet(name: n, faces: store.selectedFaces)
                                store.source = .set(set.id)
                            }
                        }
                        Button("Neues intelligentes Set …") { store.sheet = .smartSet(SmartSet(name: "Intelligentes Set")) }
                    } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Neues Set")
                }
            }

            Section {
                ForEach(store.folders, id: \.self) { path in
                    row((path as NSString).lastPathComponent, "folder.fill", .folder(path))
                        .help(path)
                        .contextMenu {
                            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                            Button("Aus Bibliothek entfernen") {
                                guard ToolsSupport.confirm("Ordner „\((path as NSString).lastPathComponent)“ aus der Bibliothek entfernen?",
                                    "Alle Schriften darin werden deaktiviert und verschwinden aus Spozfont. Die Dateien bleiben, wo sie sind.",
                                    ok: "Entfernen") else { return }
                                store.removeFolder(path)
                            }
                        }
                }
            } header: {
                HStack {
                    Text("Ordner")
                    Spacer()
                    Button { store.chooseFolders() } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless).help("Ordner hinzufügen")
                }
            }

            Section("Klassifikation") {
                ForEach(FontClass.topLevel, id: \.self) { c in
                    if c.children.isEmpty {
                        row(c.rawValue, c.icon, .classification(c))
                            .contextMenu { Button("Alle neu klassifizieren …") { store.reclassifyAllAsk() } }
                    } else {
                        // „Serif“ zum Aufklappen: Renaissance-, Barock-, Klassizistische Antiqua
                        DisclosureGroup {
                            ForEach(c.children, id: \.self) { sub in
                                row(sub.rawValue, sub.icon, .classification(sub))
                                    .contextMenu { Button("Alle neu klassifizieren …") { store.reclassifyAllAsk() } }
                            }
                        } label: {
                            row(c.rawValue, c.icon, .classification(c))
                                .contextMenu { Button("Alle neu klassifizieren …") { store.reclassifyAllAsk() } }
                        }
                    }
                }
            }

            Section("Prüfen") {
                row("Doppelte Schriften", "exclamationmark.2", .duplicates, count: store.duplicateCount)
                    .contextMenu { Button("Doppelte aufräumen …") { store.sheet = .duplicates } }
                row("Veraltete Formate (Type 1)", "clock.badge.exclamationmark", .legacy, count: store.legacyCount)
                    .contextMenu {
                        Button("Alle in OpenType umwandeln …") { store.sheet = .convert(store.faces.filter { $0.format == .type1 }) }
                    }
                row("Variable Schriften", "slider.horizontal.3", .variable)
                Button { store.sheet = .similar(nil) } label: {
                    Label("Ähnliche Schrift finden …", systemImage: "text.magnifyingglass")
                }
                .buttonStyle(.plain)
                .help("Bild mit Schrift hineinziehen – Spozfont sucht ähnliche Schriften")
            }

            Section("Formate") {
                ForEach(store.availableFormats, id: \.self) { f in
                    row(f.rawValue, "doc", .format(f))
                }
            }
        }
        .listStyle(.sidebar)
        // Eigene kleine View: nur sie zeichnet bei jedem Fortschrittsschritt neu, nicht die ganze Seitenleiste.
        .safeAreaInset(edge: .bottom) { ScanStatusView() }
    }

    private func row(_ title: String, _ icon: String, _ source: Source, count: Int? = nil) -> some View {
        sidebarRow(title, icon, source, count: count)
    }
}

/// Eine Zeile der Seitenleiste mit optionaler Anzahl.
func sidebarRow(_ title: String, _ icon: String, _ source: Source, count: Int? = nil) -> some View {
    Label {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if let count { Text("\(count)").foregroundStyle(.secondary).font(.caption).monospacedDigit() }
            }
        } icon: { Image(systemName: icon) }
        .tag(source)
}

/// Ein Set in der Seitenleiste (oberste Ebene oder in einem Ordner).
private struct SetRow: View {
    @Environment(LibraryStore.self) private var store
    let set: FontSet

    var body: some View {
        sidebarRow(set.name, "folder", .set(set.id), count: set.faceIDs.count)
            .contextMenu {
                Button("Set aktivieren") { store.setActive(store.members(of: set), true) }
                Button("Set deaktivieren") { store.setActive(store.members(of: set), false) }
                Divider()
                Button("Umbenennen …") {
                    if let n = askName("Set umbenennen", "Name", initial: set.name),
                       let i = store.sets.firstIndex(where: { $0.id == set.id }) { store.sets[i].name = n }
                }
                Button("Schriftmuster drucken / PDF …") { store.sheet = .specimen(store.members(of: set)) }
                Divider()
                Button("Set löschen", role: .destructive) {
                    guard ToolsSupport.confirm("Set „\(set.name)“ löschen?", "Die Schriften selbst bleiben unverändert.", ok: "Löschen") else { return }
                    store.sets.removeAll { $0.id == set.id }
                    if store.source == .set(set.id) { store.source = .all }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                // Gezogene Schriftdateien (aus der Liste oder dem Finder) ins Set – sonst die aktuelle Auswahl
                let paths = Set(urls.map(\.standardizedFileURL.path))
                let dropped = store.faces.filter { paths.contains($0.path) }
                store.add(dropped.isEmpty ? store.selectedFaces : dropped, toSet: set.id)
                store.statusMessage = "\((dropped.isEmpty ? store.selectedFaces : dropped).count) Schnitte zu „\(set.name)“ hinzugefügt."
                return true
            }
    }
}

/// Ein Set-Ordner (wie die Gruppen in FontExplorer): aufklappbar, verschachtelt.
private struct SetFolderRow: View {
    @Environment(LibraryStore.self) private var store
    let folder: SetFolder
    @ViewState private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            // Inhalt erst beim Aufklappen erzeugen – große Ordner bleiben so schnell.
            if expanded {
                ForEach(store.childFolders(of: folder.id)) { SetFolderRow(folder: $0) }
                ForEach(store.childSets(of: folder.id)) { SetRow(set: $0) }
            }
        } label: {
            sidebarRow(folder.name, "folder.badge.gearshape", .setFolder(folder.id))
                .contextMenu {
                    Button("Alle Schriften im Ordner aktivieren") { store.setActive(store.faces(inFolder: folder.id), true) }
                    Button("Alle Schriften im Ordner deaktivieren") { store.setActive(store.faces(inFolder: folder.id), false) }
                    Divider()
                    Button("Umbenennen …") {
                        if let n = askName("Ordner umbenennen", "Name", initial: folder.name),
                           let i = store.setFolders.firstIndex(where: { $0.id == folder.id }) { store.setFolders[i].name = n }
                    }
                    Divider()
                    Button("Ordner mit allen Sets löschen", role: .destructive) {
                        let n = store.sets(inFolder: folder.id).count
                        guard ToolsSupport.confirm("Ordner „\(folder.name)“ mit \(n) Set\(n == 1 ? "" : "s") löschen?",
                            "Alle Unterordner und Sets darin werden gelöscht. Die Schriften selbst bleiben unverändert.", ok: "Löschen") else { return }
                        store.deleteSetFolder(folder.id)
                    }
                }
        }
    }
}

/// Fortschritt des Einlesens unten in der Seitenleiste.
private struct ScanStatusView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        if store.isScanning {
            VStack(alignment: .leading, spacing: 4) {
                if store.scanProgress.total > 0 {
                    ProgressView(value: Double(store.scanProgress.done), total: Double(max(1, store.scanProgress.total)))
                    Text("Lese \(store.scanProgress.done) von \(store.scanProgress.total) Dateien …").font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                    Text("Suche Schriften …").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(10)
        }
    }
}
