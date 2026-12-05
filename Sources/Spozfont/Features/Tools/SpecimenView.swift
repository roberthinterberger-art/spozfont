import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Schriftmuster als PDF erzeugen, sichern oder drucken.
struct SpecimenView: View {
    let faces: [FontFace]
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @ViewState private var layout: SpecimenLayout = .catalog
    @ViewState private var sampleText = ""
    @ViewState private var size: Double = 24
    @ViewState private var title = "Schriftmuster"
    @ViewState private var preview: NSImage?
    @ViewState private var rendering = false
    @ViewState private var busy = false
    @ViewState private var previewTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 0) {
            Form {
                Section("Layout") {
                    Picker("Layout", selection: $layout) {
                        ForEach(SpecimenLayout.allCases) { l in Label(l.rawValue, systemImage: l.icon).tag(l) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Text(layout.explanation).font(.caption).foregroundStyle(.secondary)
                }
                Section("Inhalt") {
                    TextField("Titel", text: $title)
                    TextField("Mustertext", text: $sampleText, prompt: Text("leer = Schriftname"), axis: .vertical)
                        .lineLimit(2...4)
                    Menu("Beispieltexte") {
                        ForEach(PreviewTextField.samples, id: \.self) { s in Button(s) { sampleText = s } }
                        Divider()
                        Button("Schriftname") { sampleText = "" }
                    }
                    if layout != .charset {
                        LabeledContent("Schriftgröße") {
                            HStack {
                                Slider(value: $size, in: 8...72, step: 1)
                                Text("\(Int(size)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                }
                Section {
                    LabeledContent("Schnitte", value: "\(faces.count)")
                    LabeledContent("Familien", value: "\(Set(faces.map(\.family)).count)")
                    LabeledContent("Papier", value: "A4 hoch")
                }
            }
            .formStyle(.grouped)
            .frame(width: 330)

            Divider()

            VStack(spacing: 10) {
                Text("Vorschau Seite 1").font(.caption).foregroundStyle(.secondary)
                ZStack {
                    if let preview {
                        Image(nsImage: preview)
                            .resizable().interpolation(.high)
                            .aspectRatio(SpecimenGenerator.pageSize.width / SpecimenGenerator.pageSize.height, contentMode: .fit)
                            .background(Color.white)
                            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    } else {
                        Rectangle().fill(Color.white)
                            .aspectRatio(SpecimenGenerator.pageSize.width / SpecimenGenerator.pageSize.height, contentMode: .fit)
                            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    }
                    if rendering { ProgressView().controlSize(.small) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(20)
            .frame(minWidth: 380)
            .background(Color(nsColor: .underPageBackgroundColor))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    if busy { ProgressView().controlSize(.small); Text("PDF wird erzeugt …").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button { printPDF() } label: { Label("Drucken …", systemImage: "printer") }
                        .disabled(faces.isEmpty || busy)
                    Button { savePDF() } label: { Label("Als PDF sichern …", systemImage: "square.and.arrow.down") }
                        .keyboardShortcut(.defaultAction)
                        .disabled(faces.isEmpty || busy)
                }
                .padding(12)
            }
            .background(.bar)
        }
        .frame(minWidth: 780, idealWidth: 820, minHeight: 600, idealHeight: 640)
        .onAppear {
            if sampleText.isEmpty { sampleText = store.previewText }
            schedulePreview(delay: false)
        }
        .onChange(of: layout) { schedulePreview() }
        .onChange(of: sampleText) { schedulePreview() }
        .onChange(of: size) { schedulePreview() }
        .onChange(of: title) { schedulePreview() }
    }

    private var options: SpecimenOptions {
        SpecimenOptions(layout: layout, sampleText: sampleText, size: CGFloat(size),
                        title: title.trimmingCharacters(in: .whitespaces).isEmpty ? "Schriftmuster" : title)
    }

    // MARK: Vorschau

    private func schedulePreview(delay: Bool = true) {
        previewTask?.cancel()
        var opts = options
        opts.maxPages = 1
        let faces = self.faces
        rendering = true
        previewTask = Task {
            if delay { try? await Task.sleep(for: .milliseconds(250)) }
            if Task.isCancelled { return }
            let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                let data = SpecimenGenerator.makePDF(faces: faces, options: opts)
                guard let page = PDFDocument(data: data)?.page(at: 0) else { return nil }
                return page.thumbnail(of: CGSize(width: 900, height: 1273), for: .mediaBox)
            }.value
            if Task.isCancelled { return }
            preview = image
            rendering = false
        }
    }

    // MARK: Sichern & Drucken

    private func makeDocument() async -> Data {
        let faces = self.faces, opts = options
        busy = true
        defer { busy = false }
        return await Task.detached(priority: .userInitiated) { SpecimenGenerator.makePDF(faces: faces, options: opts) }.value
    }

    private func savePDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let base = faces.count == 1 || Set(faces.map(\.family)).count == 1 ? (faces.first?.family ?? "Schriftmuster") : options.title
        panel.nameFieldStringValue = "\(base) – \(layout.rawValue).pdf"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let data = await makeDocument()
            do {
                try data.write(to: url, options: .atomic)
                store.statusMessage = "Schriftmuster gesichert: \(url.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                let a = NSAlert(error: error)
                a.runModal()
            }
        }
    }

    private func printPDF() {
        Task {
            let data = await makeDocument()
            guard let doc = PDFDocument(data: data) else { return }
            let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
            info.paperSize = SpecimenGenerator.pageSize
            info.orientation = .portrait
            info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
            guard let op = doc.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else { return }
            op.jobTitle = options.title
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            if let window = NSApp.keyWindow {
                op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            } else {
                op.run()
            }
        }
    }
}
