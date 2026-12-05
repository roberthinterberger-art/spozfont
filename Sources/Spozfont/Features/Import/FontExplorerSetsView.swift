import SwiftUI

/// Auswahl der FontExplorer-Gruppen/Sets, die als Set-Ordner übernommen werden.
struct FontExplorerSetsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var roots: [FontExplorerImport.Node] = []
    @ViewState private var chosen: Set<Int64> = []
    @ViewState private var error: String?
    @ViewState private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sets und Ordner aus FontExplorer übernehmen").font(.headline)
            Text("Die gewählten Ordner erscheinen in Spozfont unter „Sets“ – mit allen Unterordnern, wie in FontExplorer. Benutzt werden die Schriften aus deiner Bibliothek; fehlende werden nach „Aus FontExplorer“ kopiert. Aktiviert wird nichts, FontExplorer bleibt unverändert.")
                .font(.callout).foregroundStyle(.secondary)

            Group {
                if loading {
                    ProgressView("Lese FontExplorer …").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    Text(error).foregroundStyle(.red).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(roots) { node in
                        Toggle(isOn: Binding(
                            get: { chosen.contains(node.id) },
                            set: { if $0 { chosen.insert(node.id) } else { chosen.remove(node.id) } }
                        )) {
                            HStack {
                                Image(systemName: node.children.isEmpty ? "folder" : "folder.badge.gearshape")
                                    .foregroundStyle(.secondary)
                                Text(node.title)
                                Spacer()
                                Text("\(node.fontCount) Schnitte").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    .listStyle(.bordered)
                }
            }
            .frame(minHeight: 320)

            HStack {
                Text("\(chosen.count) gewählt").foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Übernehmen") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 520)
        .task {
            do {
                roots = try await Task.detached { try FontExplorerImport.readGroups() }.value
            } catch { self.error = error.localizedDescription }
            loading = false
        }
    }

    private func start() {
        guard let target = store.folders.first(where: { !$0.hasPrefix(FontExplorerImport.fontExplorerLibrary) }) else {
            error = "Bitte zuerst einen Bibliotheksordner (z. B. ~/Schriften) hinzufügen."
            return
        }
        let picked = roots.filter { chosen.contains($0.id) }
        dismiss()
        Task { await store.importFontExplorerGroups(picked, target: target) }
    }
}
