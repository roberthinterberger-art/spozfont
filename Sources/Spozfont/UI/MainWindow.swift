import SwiftUI
import UniformTypeIdentifiers

struct MainWindow: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @ViewState private var dropTargeted = false
    @ViewState private var classifyProgress: (done: Int, total: Int)?

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 340)
        } content: {
            VStack(spacing: 0) {
                if store.source == .legacy && store.visibleFaceCount > 0 { legacyBanner }
                if store.source == .duplicates && store.visibleFaceCount > 0 { duplicatesBanner }
                if store.source == .classification(.unknown) && (store.visibleFaceCount > 0 || classifyProgress != nil) { classifyBanner }
                FontOutlineView()
                Divider()
                statusBar
            }
            .navigationSplitViewColumnWidth(min: 480, ideal: 820)
        } detail: {
            FontDetailView(faces: store.selectedFaces)
                .navigationSplitViewColumnWidth(min: 320, ideal: 460)
        }
        .searchable(text: $store.searchText, placement: .toolbar, prompt: "Familie, Hersteller, PostScript …")
        // Einmal am Tag bei GitHub nach einer neuen Version fragen (abschaltbar, siehe Updater)
        .task { await store.checkForUpdatesIfDue() }
        .onAppear {
            let open = openWindow
            AppDelegate.reopenMainWindow = { open(id: "main") }
        }
        .toolbar { toolbar }
        .sheet(item: $store.sheet) { sheet in
            switch sheet {
            case .documentFonts(let url): DocumentFontsView(initialURL: url)
            case .duplicates: DuplicatesView()
            case .validation(let faces): ValidationView(faces: faces)
            case .specimen(let faces): SpecimenView(faces: faces)
            case .smartSet(let s): SmartSetEditor(smartSet: s)
            case .cacheCleanup: CacheCleanupView()
            case .fontExplorerSets: FontExplorerSetsView()
            case .convert(let faces): ConvertView(faces: faces)
            case .similar(let face): SimilarFontsView(startFace: face)
            case .update: UpdateSheet()
            }
        }
        .alert("Hinweis", isPresented: Binding(get: { store.alertMessage != nil }, set: { if !$0 { store.alertMessage = nil } })) {
            Button("OK") { store.alertMessage = nil }
        } message: { Text(store.alertMessage ?? "") }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in handleDrop(providers) }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3).padding(4).allowsHitTesting(false)
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { store.setActive(store.selectedFaces, true) } label: { Label("Aktivieren", systemImage: "checkmark.circle") }
                .help("Auswahl aktivieren (Leertaste schaltet um)")
                .disabled(store.selectedFaces.isEmpty)
            Button { store.setActive(store.selectedFaces, false) } label: { Label("Deaktivieren", systemImage: "circle.slash") }
                .help("Auswahl deaktivieren")
                .disabled(store.selectedFaces.isEmpty)
        }
        ToolbarItem(placement: .principal) {
            PreviewTextField()
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { store.sheet = .documentFonts(nil) } label: { Label("Dokument prüfen", systemImage: "doc.text.magnifyingglass") }
                .help("Schriften aus InDesign-, Illustrator- oder PDF-Datei finden und aktivieren")
            Button { store.chooseFolders() } label: { Label("Hinzufügen", systemImage: "plus") }
                .help("Ordner oder Schriften zur Bibliothek hinzufügen")
        }
    }

    /// Hinweis über der Liste bei „Nicht klassifiziert“: automatisch einordnen.
    private var classifyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars").foregroundStyle(.tint).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                if let p = classifyProgress {
                    Text("Ordne ein: \(p.done) von \(p.total) Familien …").font(.callout.weight(.semibold)).monospacedDigit()
                    ProgressView(value: Double(p.done), total: Double(max(1, p.total))).frame(maxWidth: 260)
                } else {
                    Text("\(store.visibleFamilies.count) Famili\(store.visibleFamilies.count == 1 ? "e" : "en") ohne Klassifikation").font(.callout.weight(.semibold))
                    Text("Spozfont erkennt Serif, Serifenlos, Egyptienne, Schreibschrift … am Schriftbild. Fehler korrigierst du per Rechtsklick → Klassifikation (von Hand Gesetztes ist mit ✎ markiert).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer()
            Button("Automatisch klassifizieren") { runAutoClassify() }
                .buttonStyle(.borderedProminent)
                .disabled(classifyProgress != nil)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func runAutoClassify() {
        classifyProgress = (0, 0)
        Task {
            let n = await store.autoClassify { done, total in
                Task { @MainActor in classifyProgress = (done, total) }
            }
            classifyProgress = nil
            let left = store.unclassifiedFamilies.filter { store.classAuto[$0] == nil }.count
            store.statusMessage = "\(n) Familien automatisch eingeordnet" + (left > 0 ? ", \(left) nicht erkennbar." : ".")
        }
    }

    /// Hinweis über der Liste bei „Doppelte Schriften“: zum Aufräum-Fenster.
    private var duplicatesBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.2").foregroundStyle(.orange).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(store.visibleFaceCount) Schnitte gibt es mehrfach").font(.callout.weight(.semibold))
                Text("Aufräumen: identische Kopien, ersetzbare Type 1, Konflikte, empfohlene Kopie.").font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer()
            Button("Doppelte aufräumen …") { store.sheet = .duplicates }
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Hinweis über der Liste bei „Veraltete Formate“: direkt umwandeln.
    private var legacyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(store.visibleFaceCount) Schnitte im alten Type-1-Format").font(.callout.weight(.semibold))
                Text("Adobe-Programme unterstützen sie seit 2023 nicht mehr.").font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer()
            if !store.selectedFaces.isEmpty {
                Button("Auswahl umwandeln …") { store.sheet = .convert(store.selectedFaces) }
            }
            Button("Alle in OpenType umwandeln …") {
                store.sheet = .convert(store.visibleFamilies.flatMap(\.faces))
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            let fams = store.visibleFamilies.count
            let faces = store.visibleFaceCount
            Text("\(fams) Famili\(fams == 1 ? "e" : "en") · \(faces) Schnitt\(faces == 1 ? "" : "e")").monospacedDigit()
            if !store.selection.isEmpty { Text("· \(store.selectedFaces.count) gewählt").monospacedDigit() }
            if !store.statusMessage.isEmpty {
                Text(store.statusMessage).lineLimit(1).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
            Slider(value: Binding(get: { store.listPreviewSize }, set: { store.listPreviewSize = $0.rounded() }), in: 12...72)
                .frame(width: 120).controlSize(.small)
            Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let docExtensions: Set<String> = ["pdf", "ai", "idml", "indd", "eps"]
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if docExtensions.contains(url.pathExtension.lowercased()) {
                        store.sheet = .documentFonts(url)
                    } else if store.folders.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) {
                        // z. B. versehentlich eine Schrift aus der Liste ins Fenster gezogen
                        store.statusMessage = "„\(url.lastPathComponent)“ ist schon in der Bibliothek."
                    } else {
                        store.addFolders([url])
                    }
                }
            }
        }
        return true
    }
}

/// Eingabefeld für den Vorschautext in der Werkzeugleiste.
struct PreviewTextField: View {
    @Environment(LibraryStore.self) private var store
    var body: some View {
        @Bindable var store = store
        HStack(spacing: 6) {
            Image(systemName: "character.cursor.ibeam").foregroundStyle(.secondary)
            TextField("Vorschautext (leer = Schriftname)", text: $store.previewText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 220, idealWidth: 320, maxWidth: 420)
            Menu {
                ForEach(PreviewTextField.samples, id: \.self) { s in Button(s) { store.previewText = s } }
                Divider()
                Button("Schriftname") { store.previewText = "" }
            } label: { Image(systemName: "text.badge.star") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Beispieltexte")
        }
    }

    static let samples = [
        "Franz jagt im komplett verwahrlosten Taxi quer durch Bayern",
        "The quick brown fox jumps over the lazy dog",
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ",
        "abcdefghijklmnopqrstuvwxyz",
        "0123456789 € $ % & @ ? !",
        "Äpfel, Öl, Übermut – „Größe“ & ß",
        "Hamburgefonstiv",
    ]
}
