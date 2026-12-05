import SwiftUI
import UniformTypeIdentifiers

/// Ein gelesenes Dokument.
struct ScannedDocument: Identifiable, Sendable {
    let url: URL
    var fonts: [UsedFont] = []
    var error: String?
    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

/// Zustand des Dokument-Dialogs: welche Dateien, welche Schriften.
@MainActor @Observable
final class DocumentFontsModel {
    var documents: [ScannedDocument] = []
    var isScanning = false

    /// Alle Schriften aller Dokumente, zusammengefasst.
    var fonts: [UsedFont] { DocumentFontReader.merge(documents.flatMap(\.fonts)) }

    func add(_ urls: [URL]) {
        let known = Set(documents.map(\.id))
        let new = DocumentFontReader.collectDocuments(from: urls).filter { !known.contains($0.path) }
        guard !new.isEmpty else { return }
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let scanned: [ScannedDocument] = new.map { url in
                do { return ScannedDocument(url: url, fonts: try DocumentFontReader.fonts(in: url)) }
                catch { return ScannedDocument(url: url, error: error.localizedDescription) }
            }
            await MainActor.run {
                self.documents += scanned
                self.isScanning = false
            }
        }
    }

    func remove(_ doc: ScannedDocument) { documents.removeAll { $0.id == doc.id } }
}

/// Eine Tabellenzeile: Dokumentschrift + passender Schnitt in der Bibliothek.
struct DocumentFontRow: Identifiable {
    let used: UsedFont
    let face: FontFace?
    let status: DocumentFontStatus
    var id: String { used.id }
}

/// Ersatz für die Auto-Aktivierung: Dokument ablegen → Schriften finden → aktivieren.
struct DocumentFontsView: View {
    let initialURL: URL?
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var model = DocumentFontsModel()
    @ViewState private var dropTargeted = false
    @ViewState private var activated = false
    @ViewState private var message = ""
    @ViewState private var didStart = false
    @ViewState private var selection = Set<String>()

    var body: some View {
        let rows = makeRows()
        VStack(alignment: .leading, spacing: 10) {
            header
            if model.documents.isEmpty {
                dropZone
            } else {
                documentList
                table(rows)
                summary(rows)
            }
            if activated {
                Label("Adobe-Programme erkennen neue Schriften manchmal erst nach einem Neustart.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
            Divider()
            buttons(rows)
        }
        .padding(16)
        .frame(minWidth: 640, idealWidth: 700, minHeight: 520, idealHeight: 560)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { handleDrop($0) }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(3).allowsHitTesting(false)
            }
        }
        .onAppear {
            guard !didStart else { return }
            didStart = true
            if let initialURL { model.add([initialURL]) }
        }
    }

    // MARK: Teile

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Schriften aus Dokumenten").font(.title2.bold())
                Text("InDesign (IDML, INDD), Illustrator (AI), PDF und EPS – auch mehrere Dateien oder ganze Ordner.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isScanning { ProgressView().controlSize(.small) }
            Button("Datei wählen …") { choose() }
        }
    }

    private var dropZone: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .foregroundStyle(.tertiary)
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass").font(.system(size: 44)).foregroundStyle(.secondary)
                    Text("Dokument hierher ziehen").font(.title3)
                    Text("oder „Datei wählen …“ klicken").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { choose() }
    }

    private var documentList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.documents) { doc in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: doc.error == nil ? "doc" : "exclamationmark.triangle").foregroundStyle(doc.error == nil ? Color.secondary : Color.orange)
                        Text(doc.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        if let e = doc.error {
                            Text(e).foregroundStyle(.secondary).lineLimit(2).font(.caption)
                        } else {
                            Text("\(doc.fonts.count) Schrift\(doc.fonts.count == 1 ? "" : "en")").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        Button { model.remove(doc) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.tertiary).help("Aus der Liste entfernen")
                    }
                    .font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: model.documents.count > 3 ? 84 : CGFloat(model.documents.count) * 22 + 4)
    }

    private func table(_ rows: [DocumentFontRow]) -> some View {
        Table(rows, selection: $selection) {
            TableColumn("") { r in
                Image(systemName: r.status.icon)
                    .foregroundStyle(color(r.status))
                    .help(r.status.label)
            }
            .width(22)
            TableColumn("PostScript-Name") { r in
                Text(r.used.postScriptName).lineLimit(1).truncationMode(.middle)
                    .help(r.used.sources.joined(separator: ", "))
            }
            .width(min: 160, ideal: 220)
            TableColumn("Familie / Stil") { r in
                let name = r.face.map { $0.family + " " + $0.style } ?? r.used.displayFamilyStyle
                Text(name.isEmpty ? "–" : name).lineLimit(1).foregroundStyle(r.face == nil ? .secondary : .primary)
            }
            .width(min: 120, ideal: 180)
            TableColumn("Status") { r in
                HStack(spacing: 4) {
                    Text(r.status.label).foregroundStyle(.secondary)
                    if r.used.embedded == true { badge("eingebettet", .green) }
                    if let s = r.used.documentStatus, s != "Installed" { badge(idmlStatus(s), .orange) }
                }
                .lineLimit(1)
            }
            .width(min: 120, ideal: 170)
        }
        .tableStyle(.bordered(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: DocumentFontRow.ID.self) { ids in
            let picked = rows.filter { ids.contains($0.id) }
            Button("PostScript-Namen kopieren") { copy(picked.map(\.used.postScriptName)) }
            let found = picked.compactMap(\.face)
            if !found.isEmpty {
                Button("Aktivieren") { store.setActive(found, true); activated = true }
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting(found.map(\.url)) }
            }
        }
    }

    private func summary(_ rows: [DocumentFontRow]) -> some View {
        let total = rows.count
        let missing = rows.filter { $0.status == .missing }.count
        let inactive = rows.filter { $0.status == .inactive }.count
        var text = "\(total) Schrift\(total == 1 ? "" : "en"): \(total - missing) vorhanden, \(missing) fehl\(missing == 1 ? "t" : "en")"
        if inactive > 0 { text += " · \(inactive) noch nicht aktiv" }
        return HStack {
            Text(text).monospacedDigit()
            Spacer()
            if rows.contains(where: { $0.used.embedded == true && $0.status == .missing }) {
                Text("Eingebettete Schriften reichen zum Drucken, nicht zum Bearbeiten.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private func buttons(_ rows: [DocumentFontRow]) -> some View {
        let found = uniqueFaces(rows)
        let toActivate = found.filter { $0.location == .library && !store.isActive($0) }
        let missing = rows.filter { $0.status == .missing }.map(\.used.postScriptName)
        return HStack {
            Button("Alle vorhandenen aktivieren") {
                store.setActive(found, true)
                activated = true
                message = ""
            }
            .keyboardShortcut(.defaultAction)
            .disabled(toActivate.isEmpty)
            .help(toActivate.isEmpty ? "Alle gefundenen Schriften sind schon aktiv." : "\(toActivate.count) Schnitte aktivieren")
            Button("Als Set speichern …") { saveSet(found) }.disabled(found.isEmpty)
            Button("Fehlende kopieren") {
                copy(missing)
                message = "\(missing.count) fehlende Schrift\(missing.count == 1 ? "" : "en") in die Zwischenablage kopiert."
            }
            .disabled(missing.isEmpty)
            Button("Sammeln …") { collect(found) }
                .disabled(found.allSatisfy { $0.location == .system })
                .help("Schriftdateien in einen Ordner kopieren (wie „Verpacken“ in InDesign)")
            Spacer()
            Button("Schließen") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Logik

    private func makeRows() -> [DocumentFontRow] {
        let lookup = store.documentFontLookup()
        return model.fonts.map { used in
            let face = lookup.face(for: used)
            return DocumentFontRow(used: used, face: face, status: store.documentFontStatus(face))
        }
        .sorted { $0.status != $1.status ? $0.status < $1.status
            : $0.used.postScriptName.localizedStandardCompare($1.used.postScriptName) == .orderedAscending }
    }

    private func uniqueFaces(_ rows: [DocumentFontRow]) -> [FontFace] {
        var seen = Set<String>()
        return rows.compactMap(\.face).filter { seen.insert($0.id).inserted }
    }

    private func saveSet(_ faces: [FontFace]) {
        let initial: String
        if model.documents.count == 1, let d = model.documents.first {
            initial = d.url.deletingPathExtension().lastPathComponent
        } else {
            initial = model.documents.first.map { $0.url.deletingPathExtension().lastPathComponent + " u. a." } ?? "Dokument"
        }
        guard let name = askName("Set aus Dokument speichern", "Name des Sets", initial: initial) else { return }
        store.createSet(name: name, faces: faces)
        message = "Set „\(name)“ mit \(faces.count) Schnitt\(faces.count == 1 ? "" : "en") gespeichert."
    }

    private func collect(_ faces: [FontFace]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Hierher sammeln"
        panel.message = "Ordner wählen – die Schriftdateien werden dorthin kopiert (Systemschriften nicht)."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let r = store.collectFontFiles(faces, to: folder)
        var text = "\(r.copied) Datei\(r.copied == 1 ? "" : "en") kopiert"
        if r.skipped > 0 { text += ", \(r.skipped) übersprungen (schon vorhanden oder System)" }
        text += "."
        if !r.errors.isEmpty { text += " Fehler: " + r.errors.prefix(3).joined(separator: "; ") }
        message = text
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = DocumentFontReader.supportedExtensions.compactMap { UTType(filenameExtension: $0) } + [.folder]
        panel.prompt = "Prüfen"
        panel.message = "Dokumente oder Ordner wählen"
        if panel.runModal() == .OK { model.add(panel.urls) }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.add([url]) }
            }
        }
        return true
    }

    private func copy(_ lines: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    private func color(_ s: DocumentFontStatus) -> Color {
        switch s {
        case .missing: .orange
        case .inactive: .secondary
        case .active: .green
        case .system: .secondary
        }
    }

    private func idmlStatus(_ s: String) -> String {
        switch s {
        case "NotAvailable": "fehlte beim Export"
        case "Substituted": "ersetzt"
        case "Fauxed": "simuliert"
        default: s
        }
    }

    private func badge(_ text: String, _ tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(tint.opacity(0.15), in: Capsule())
            .foregroundStyle(tint)
    }
}
