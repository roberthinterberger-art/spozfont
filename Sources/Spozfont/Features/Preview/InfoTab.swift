import SwiftUI
import AppKit

/// Reiter „Info“: alle Metadaten eines Schnitts, auswählbar/kopierbar.
struct InfoTab: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]

    var body: some View {
        if let f = model.focusedFace(in: faces) {
            VStack(spacing: 0) {
                if faces.count > 1 {
                    ControlPanel {
                        HStack { FacePicker(model: model, faces: faces); Spacer(minLength: 0) }
                    }
                    Divider()
                }
                Form {
                    Section("Namen") {
                        row("Familie", f.family)
                        row("Stil", f.style)
                        row("Vollständiger Name", f.fullName)
                        row("PostScript-Name", f.postScriptName, mono: true)
                    }
                    Section("Herkunft") {
                        row("Version", f.version)
                        row("Hersteller", f.foundry)
                        row("Designer", f.designer)
                        row("Copyright", f.copyright, long: true)
                        row("Lizenz", f.license, long: true)
                        row("Einbettung", f.embeddingDescription)
                    }
                    Section("Technik") {
                        row("Format", f.format.rawValue)
                        row("Klassifikation", f.classification.rawValue)
                        row("Glyphen", f.glyphCount.formatted())
                        row("Gewicht", "\(f.weightClass) · \(TypoNames.weight(f.weightClass))")
                        row("Breite", "\(f.widthClass) · \(TypoNames.width(f.widthClass))")
                        row("Kursiv", f.italic ? "Ja" : "Nein")
                        row("Monospace", f.monospaced ? "Ja" : "Nein")
                    }
                    if f.isVariable {
                        Section("Variable Achsen") {
                            ForEach(VariationReader.axes(for: f)) { a in
                                row("\(a.name) (\(a.tag))", "\(fmt(a.min)) – \(fmt(a.max)), Standard \(fmt(a.defaultValue))\(a.hidden ? ", verborgen" : "")")
                            }
                            let inst = VariationReader.instances(for: f)
                            if !inst.isEmpty { row("Benannte Instanzen", inst.map(\.name).joined(separator: ", "), long: true) }
                        }
                    }
                    let tags = OpenTypeFeatureReader.tags(for: f)
                    Section("OpenType-Features") {
                        if tags.isEmpty {
                            Text("Keine").foregroundStyle(.secondary)
                        } else {
                            Text(tags.joined(separator: " "))
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Section("Datei") {
                        row("Dateiname", f.fileName)
                        row("Pfad", f.path, long: true, mono: true)
                        if f.index > 0 { row("Index in Sammlung", "\(f.index)") }
                        row("Größe", ByteCountFormatter.string(fromByteCount: f.fileSize, countStyle: .file))
                        row("Geändert", Date(timeIntervalSince1970: f.modified).formatted(date: .abbreviated, time: .shortened))
                        row("Ort", location(f.location))
                        HStack {
                            Button { NSWorkspace.shared.activateFileViewerSelecting([f.url]) } label: {
                                Label("Im Finder zeigen", systemImage: "folder")
                            }
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(f.path, forType: .string)
                            } label: { Label("Pfad kopieren", systemImage: "doc.on.doc") }
                        }
                    }
                }
                .formStyle(.grouped)
                .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String, long: Bool = false, mono: Bool = false) -> some View {
        if long && !value.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                Text(value)
                    .font(mono ? .callout.monospaced() : .callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            LabeledContent(label) {
                Text(value.isEmpty ? "–" : value)
                    .font(mono ? .body.monospaced() : .body)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func fmt(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v) }

    private func location(_ l: FontLocation) -> String {
        switch l {
        case .system: "System (schreibgeschützt)"
        case .installed: "Klassisch installiert (immer aktiv)"
        case .library: "Spozfont-Bibliothek"
        }
    }
}
