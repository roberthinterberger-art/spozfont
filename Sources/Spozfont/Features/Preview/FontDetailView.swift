import SwiftUI

/// Rechte Spalte: Vorschau & Informationen zu den gewählten Schnitten.
struct FontDetailView: View {
    let faces: [FontFace]
    @Environment(LibraryStore.self) private var store
    @ViewState private var model = PreviewModel()

    var body: some View {
        Group {
            if faces.isEmpty {
                EmptyDetailView()
            } else {
                VStack(spacing: 0) {
                    DetailHeader(faces: faces)
                    TabBar(model: model, faces: faces)
                    Divider()
                    tabContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            if UserDefaults.standard.string(forKey: "detailPreviewText") == nil, !store.previewText.isEmpty {
                model.text = store.previewText
            }
        }
        .onChange(of: faces.map(\.id), initial: true) { applySelectionDefaults() }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch model.tab {
        case .text: TextPreviewTab(model: model, faces: faces)
        case .waterfall: WaterfallTab(model: model, faces: faces)
        case .glyphs: GlyphGridTab(model: model, faces: faces)
        case .info: InfoTab(model: model, faces: faces)
        case .compare: CompareTab(model: model, faces: faces)
        }
    }

    /// Neue Auswahl: bei mehreren Familien automatisch „Vergleich“, Achsen zurücksetzen.
    private func applySelectionDefaults() {
        var families: [String] = []
        for f in faces where !families.contains(f.family) { families.append(f.family) }
        guard families != model.lastFamilies else { return }
        model.lastFamilies = families
        model.variations = [:]
        if !faces.contains(where: { $0.id == model.focusedFaceID }) { model.focusedFaceID = nil }
        if families.count > 1 {
            model.tab = .compare
        } else if model.tab == .compare {
            model.tab = .text
        }
    }
}

// MARK: - Kopfbereich

struct DetailHeader: View {
    let faces: [FontFace]
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let families = orderedFamilies
        let library = faces.filter { $0.location == .library }
        let activeCount = library.filter { store.isActive($0) }.count
        let isFavorite = Set(faces.map(\.id)).isSubset(of: store.favorites)

        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(families.count == 1 ? families[0] : "Vergleich · \(families.count) Familien")
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    Text(subtitle(families))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if faces.contains(where: \.isVariable) { Badge(text: "Variabel", color: .purple) }
                    if faces.contains(where: \.format.isLegacy) { Badge(text: "Veraltet", color: .orange) }
                }
                .font(.callout)
                statusRow(library: library, activeCount: activeCount)
            }
            Spacer(minLength: 4)
            Button { store.toggleFavorite(faces) } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(isFavorite ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func statusRow(library: [FontFace], activeCount: Int) -> some View {
        HStack(spacing: 8) {
            if library.isEmpty {
                StatusDot(color: .blue, text: faces.allSatisfy { $0.location == .system } ? "System" : "Installiert · immer aktiv")
                Spacer(minLength: 0)
                similarButton
            } else {
                let allActive = activeCount == library.count
                if allActive {
                    StatusDot(color: .green, text: "Aktiv")
                } else if activeCount == 0 {
                    StatusDot(color: .secondary, text: "Inaktiv")
                } else {
                    StatusDot(color: .orange, text: "Teilweise aktiv (\(activeCount)/\(library.count))")
                }
                Spacer(minLength: 0)
                similarButton
                Button(allActive ? "Deaktivieren" : "Aktivieren") { store.setActive(faces, !allActive) }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .tint(allActive ? nil : .accentColor)
            }
        }
        .padding(.top, 2)
    }

    /// „Ähnliche finden“: vergleicht mit dem normalen Schnitt der (ersten) gewählten Familie.
    private var similarButton: some View {
        let start = SimilarityIndex.representatives(faces).first { $0.family == faces.first?.family } ?? faces.first
        return Button { store.sheet = .similar(start) } label: {
            Label("Ähnliche finden", systemImage: "text.magnifyingglass")
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(start == nil || start?.needsConversionForPreview == true)
        .help("Schriften suchen, die dieser ähnlich sehen")
    }

    private var orderedFamilies: [String] {
        var out: [String] = []
        for f in faces where !out.contains(f.family) { out.append(f.family) }
        return out
    }

    private func subtitle(_ families: [String]) -> String {
        if faces.count == 1 { return faces[0].style + (faces[0].foundry.isEmpty ? "" : " · \(faces[0].foundry)") }
        let n = "\(faces.count) Schnitte"
        if families.count == 1, let foundry = faces.first(where: { !$0.foundry.isEmpty })?.foundry { return "\(n) · \(foundry)" }
        return n
    }
}

struct StatusDot: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}

// MARK: - Reiterleiste

struct TabBar: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented)
            HStack {
                picker.pickerStyle(.menu).fixedSize()
                Spacer()
            }
        }
        .labelsHidden()
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var picker: some View {
        Picker("Ansicht", selection: $model.tab) {
            ForEach(PreviewTab.allCases) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
    }
}

// MARK: - Leerer Zustand

struct EmptyDetailView: View {
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "textformat")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tertiary)
            VStack(spacing: 6) {
                Text("Keine Schrift gewählt").font(.title3.weight(.semibold))
                Text("Wähle links eine Schrift, um sie hier in Ruhe anzusehen.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 10) {
                tip("space", "Leertaste aktiviert bzw. deaktiviert die gewählte Schrift.")
                tip("command", "Mit ⌘ oder ⇧ mehrere Schriften wählen – sie erscheinen dann im Vergleich.")
                tip("doc.text.magnifyingglass", "Zieh ein Dokument (PDF, InDesign, Illustrator …) aufs Fenster, um seine Schriften zu finden.")
                tip("folder.badge.plus", "Zieh einen Schriftordner aufs Fenster, um ihn zur Bibliothek hinzuzufügen.")
            }
            .padding(14)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: 340)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(Color.accentColor)
            // Kein .fixedSize(vertical:) hier: Die Spalte meldet sonst eine von der Breite abhängige
            // Mindesthöhe (bei Breite 0 ein Zeichen pro Zeile → riesig). NavigationSplitView macht die
            // Spalten dann viel höher als das Fenster, und die Seitenleiste wird aus dem Bild geschoben.
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }
}
