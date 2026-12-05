import SwiftUI
import UniformTypeIdentifiers

/// „Ähnliche Schrift finden“: Bild hineinziehen (oder von einer gewählten Schrift ausgehen).
struct SimilarFontsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let startFace: FontFace?

    private let index = SimilarityIndex.shared
    @ViewState private var queryImage: NSImage?
    @ViewState private var queryText = ""
    @ViewState private var sourceFace: FontFace?
    @ViewState private var results: [FontSimilarity.Match] = []
    @ViewState private var searching = false
    @ViewState private var dropTargeted = false
    @ViewState private var noText = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "text.magnifyingglass").font(.system(size: 28)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ähnliche Schrift finden").font(.title2.bold())
                    Text("Zieh ein Bild mit Schrift hierher (Foto, Screenshot, PDF-Ausschnitt) – oder suche ähnliche zur gewählten Schrift. Alles bleibt auf deinem Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 14) {
                dropZone
                VStack(alignment: .leading, spacing: 8) {
                    Button { pasteImage() } label: { Label("Bild einfügen", systemImage: "doc.on.clipboard") }
                    Button { chooseImage() } label: { Label("Bild wählen …", systemImage: "photo") }
                    if let f = store.selectedFaces.first ?? startFace {
                        Button { searchSimilar(to: f) } label: { Label("Ähnlich wie „\(f.family)“", systemImage: "textformat") }
                            .lineLimit(1)
                    }
                    Spacer()
                    if !queryText.isEmpty {
                        Text("Erkannter Text:").font(.caption).foregroundStyle(.secondary)
                        Text("„\(queryText)“").font(.callout).lineLimit(2)
                    }
                }
                .frame(width: 210, alignment: .leading)
            }
            .frame(height: 150)

            Divider()
            resultArea
            HStack {
                Text("Die Treffer sind Vorschläge nach Aussehen – keine sichere Erkennung.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 640)
        .task {
            await index.update(faces: store.faces)
            if let f = startFace { searchSimilar(to: f) }
            // Testhilfe: SPOZFONT_TEST_IMAGE=/pfad/bild.png sucht gleich nach diesem Bild
            if let p = ProcessInfo.processInfo.environment["SPOZFONT_TEST_IMAGE"], let img = NSImage(contentsOfFile: p) { search(img) }
        }
    }

    // MARK: Teile

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
                .foregroundStyle(dropTargeted ? Color.accentColor : .secondary.opacity(0.5))
                .background(RoundedRectangle(cornerRadius: 10).fill(dropTargeted ? Color.accentColor.opacity(0.08) : .clear))
            if let img = queryImage {
                Image(nsImage: img).resizable().scaledToFit().padding(8)
            } else if let f = sourceFace {
                Text(f.family).font(Font(FontCache.shared.font(for: f, size: 36) ?? CTFontCreateWithName("Helvetica" as CFString, 36, nil)))
                    .lineLimit(1).minimumScaleFactor(0.3).padding()
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "photo.badge.plus").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text("Bild hierher ziehen").foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [.image, .fileURL], isTargeted: $dropTargeted) { providers in
            loadDropped(providers); return true
        }
    }

    @ViewBuilder private var resultArea: some View {
        if index.building {
            VStack(spacing: 8) {
                ProgressView(value: Double(index.progress.done), total: Double(max(1, index.progress.total))).frame(maxWidth: 360)
                Text("Lade Schriften für den Vergleich: \(index.progress.done) von \(index.progress.total) Familien …")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if searching {
            ProgressView("Suche ähnliche Schriften …").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if noText {
            ContentUnavailableView("Kein Text erkannt", systemImage: "text.badge.xmark",
                                   description: Text("Spozfont vergleicht über den Text im Bild. Am besten klappt es mit einer deutlichen Zeile Schrift, möglichst groß und gerade."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            ContentUnavailableView("Noch keine Suche", systemImage: "text.magnifyingglass",
                                   description: Text("Bild hineinziehen oder „Ähnlich wie …“ wählen."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(results) { m in resultRow(m) }
                .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    private func resultRow(_ m: FontSimilarity.Match) -> some View {
        let sample = queryText.isEmpty ? (sourceFace?.family ?? FontSimilarity.sampleText) : queryText
        let active = store.isActive(m.face)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(m.face.family).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(m.face.style).font(.caption).foregroundStyle(.secondary)
                    if m.face.format.isLegacy { ToolBadge(text: "Veraltet", color: .orange) }
                }
            }
            .frame(width: 180, alignment: .leading)
            Text(sample)
                .font(Font(FontCache.shared.font(for: m.face, size: 26) ?? CTFontCreateWithName("Helvetica" as CFString, 26, nil)))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(m.score) %").font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .trailing)
            Button("Zeigen") { show(m.face) }.controlSize(.small)
            if m.face.location == .library {
                Button(active ? "Aktiv" : "Aktivieren") { store.setActive([m.face], true) }
                    .controlSize(.small).disabled(active)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Aktionen

    private func show(_ face: FontFace) {
        store.source = .all
        store.searchText = ""
        store.selection = [LibraryStore.familyRowID(face.family)]
        store.revealSelection = true
        dismiss()
    }

    private func searchSimilar(to face: FontFace) {
        queryImage = nil
        queryText = ""
        sourceFace = face
        run { await index.similar(to: face) }
    }

    private func search(_ image: NSImage) {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        queryImage = image
        noText = false
        sourceFace = nil
        queryText = ""
        searching = true
        Task {
            let prepared = await Task.detached(priority: .userInitiated) { FontSimilarity.prepare(cg) }.value
            queryText = prepared.text
            queryImage = NSImage(cgImage: prepared.image, size: .zero)
            guard !prepared.text.isEmpty else {
                searching = false
                results = []
                noText = true
                return
            }
            run { await index.search(query: prepared.image, text: prepared.text) }
        }
    }

    private func run(_ work: @escaping () async -> [FontSimilarity.Match]) {
        searching = true
        Task {
            while index.building { try? await Task.sleep(for: .milliseconds(200)) }   // Vergleichsbasis fertig abwarten
            await index.update(faces: store.faces)
            results = await work()
            searching = false
        }
    }

    private func loadDropped(_ providers: [NSItemProvider]) {
        guard let p = providers.first else { return }
        if p.canLoadObject(ofClass: NSImage.self) {
            _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
                if let img = obj as? NSImage { Task { @MainActor in search(img) } }
            }
        } else {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, let img = NSImage(contentsOf: url) { Task { @MainActor in search(img) } }
            }
        }
    }

    private func pasteImage() {
        if let img = NSImage(pasteboard: NSPasteboard.general) { search(img) }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) { search(img) }
    }
}
