import SwiftUI

/// Intelligentes Set anlegen oder bearbeiten.
struct SmartSetEditor: View {
    let smartSet: SmartSet
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var draft: SmartSet

    init(smartSet: SmartSet) {
        self.smartSet = smartSet
        _draft = ViewState(initialValue: smartSet)
    }

    private var isNew: Bool { !store.smartSets.contains { $0.id == smartSet.id } }

    var body: some View {
        let count = store.faces.filter { draft.matches($0, isActive: store.isActive($0)) }.count
        let families = Set(store.faces.filter { draft.matches($0, isActive: store.isActive($0)) }.map(\.family)).count
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("Intelligentes Set"))
                } header: {
                    Label(isNew ? "Neues intelligentes Set" : "Intelligentes Set bearbeiten", systemImage: "gearshape.2")
                }
                Section("Bedingungen") {
                    TextField("Name enthält", text: $draft.text, prompt: Text("Familie oder PostScript-Name"))
                    Picker("Klassifikation", selection: $draft.classification) {
                        Text("Alle").tag(FontClass?.none)
                        Divider()
                        ForEach(FontClass.allCases, id: \.self) { c in
                            Label(c.rawValue, systemImage: c.icon).tag(FontClass?.some(c))
                        }
                    }
                    Picker("Format", selection: $draft.format) {
                        Text("Alle").tag(FontFormat?.none)
                        Divider()
                        ForEach(FontFormat.allCases, id: \.self) { f in Text(f.rawValue).tag(FontFormat?.some(f)) }
                    }
                    LabeledContent("Hersteller") {
                        HStack(spacing: 4) {
                            TextField("Hersteller", text: $draft.foundry, prompt: Text("beliebig")).labelsHidden()
                            Menu {
                                ForEach(foundries, id: \.self) { f in Button(f) { draft.foundry = f } }
                                if !draft.foundry.isEmpty { Divider(); Button("Beliebig") { draft.foundry = "" } }
                            } label: { Image(systemName: "chevron.down") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .disabled(foundries.isEmpty)
                        }
                    }
                    Toggle("Nur aktive Schriften", isOn: $draft.onlyActive)
                    Toggle("Nur variable Schriften", isOn: $draft.onlyVariable)
                }
                Section {
                    LabeledContent("Treffer") {
                        Text("\(count) Schnitt\(count == 1 ? "" : "e") in \(families) Famili\(families == 1 ? "e" : "en")")
                            .monospacedDigit()
                            .foregroundStyle(count == 0 ? .orange : .primary)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Anlegen" : "Sichern") { save() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 460, height: 500)
    }

    /// Hersteller aus der Bibliothek (häufigste zuerst, max. 40).
    private var foundries: [String] {
        var count: [String: Int] = [:]
        for f in store.faces where !f.foundry.isEmpty { count[f.foundry, default: 0] += 1 }
        return count.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(40).map(\.key)
    }

    private func save() {
        var s = draft
        s.name = s.name.trimmingCharacters(in: .whitespaces)
        if s.name.isEmpty { s.name = "Intelligentes Set" }
        s.text = s.text.trimmingCharacters(in: .whitespaces)
        s.foundry = s.foundry.trimmingCharacters(in: .whitespaces)
        if let i = store.smartSets.firstIndex(where: { $0.id == s.id }) {
            store.smartSets[i] = s
        } else {
            store.smartSets.append(s)
        }
        store.source = .smart(s.id)
        store.refilter()
        dismiss()
    }
}
