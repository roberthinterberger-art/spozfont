import SwiftUI

/// Ablauf einer Schriftprüfung (im Hintergrund, mit Fortschritt).
@MainActor @Observable
final class ValidationRun {
    var results: [ValidationResult] = []
    var done = 0
    var total = 0
    var running = false
    var usedValidator = false
    private var task: Task<Void, Never>?

    func start(_ faces: [FontFace]) {
        task?.cancel()
        results = []
        let byPath = Dictionary(grouping: faces, by: \.path)
        let paths = byPath.keys.sorted()
        total = paths.count
        done = 0
        running = true
        usedValidator = FontValidation.hasValidator
        task = Task { [weak self] in
            let batchSize = 24
            for start in stride(from: 0, to: paths.count, by: batchSize) {
                if Task.isCancelled { break }
                let batch = Array(paths[start..<min(start + batchSize, paths.count)])
                let chunk = await Task.detached(priority: .userInitiated) { () -> [ValidationResult] in
                    let reports = FontValidation.runValidator(paths: batch)
                    var out: [ValidationResult] = []
                    for p in batch {
                        let faces = (byPath[p] ?? []).sorted { $0.index < $1.index }
                        out += FontValidation.check(faces: faces, report: reports[FontValidation.resolved(p)])
                    }
                    return out
                }.value
                guard let self, !Task.isCancelled else { return }
                self.results += chunk
                self.done += batch.count
            }
            self?.running = false
        }
    }

    func cancel() {
        task?.cancel()
        running = false
    }

    var errorCount: Int { results.filter { $0.level == .error }.count }
    var warningCount: Int { results.filter { $0.level == .warning }.count }
}

/// Schriften prüfen: FontValidator + eigene Prüfungen, Ergebnisliste mit Aktionen.
struct ValidationView: View {
    let faces: [FontFace]
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var run = ValidationRun()
    @ViewState private var onlyProblems = false
    @ViewState private var selection: Set<String> = []
    @ViewState private var sortOrder = [KeyPathComparator(\ValidationResult.sortLevel, order: .reverse)]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            table
            Divider()
            footer
        }
        .frame(minWidth: 820, idealWidth: 900, minHeight: 520, idealHeight: 620)
        .onAppear { if run.results.isEmpty && !run.running { run.start(faces) } }
        .onDisappear { run.cancel() }
    }

    private var rows: [ValidationResult] {
        let list = onlyProblems ? run.results.filter { $0.level != .ok } : run.results
        return list.sorted(using: sortOrder)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "stethoscope")
                    .font(.system(size: 28)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Schriften prüfen").font(.title2.bold())
                    Text(run.usedValidator
                         ? "Prüft \(faces.count) Schnitte mit Apples FontValidator und eigenen Tests (Ladbarkeit, Glyphen, Tabellen, veraltete Formate, Einbettungsrechte)."
                         : "Apples FontValidator wurde nicht gefunden – es laufen nur die eigenen Tests (Ladbarkeit, Glyphen, Tabellen, veraltete Formate, Einbettungsrechte).")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            HStack(spacing: 12) {
                if run.running {
                    ProgressView(value: Double(run.done), total: Double(max(run.total, 1)))
                    Text("\(run.done) / \(run.total) Dateien").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Button("Stopp") { run.cancel() }.controlSize(.small)
                } else {
                    let ok = run.results.count - run.errorCount - run.warningCount
                    summary("checkmark.circle.fill", .green, "\(ok) OK")
                    summary("exclamationmark.triangle.fill", .orange, "\(run.warningCount) Warnungen")
                    summary("xmark.octagon.fill", .red, "\(run.errorCount) Fehler")
                    Spacer()
                    Button { selection = []; run.start(faces) } label: { Label("Erneut prüfen", systemImage: "arrow.clockwise") }
                        .controlSize(.small)
                }
            }
        }
        .padding(16)
    }

    private func summary(_ icon: String, _ color: Color, _ text: String) -> some View {
        Label { Text(text).monospacedDigit() } icon: { Image(systemName: icon).foregroundStyle(color) }
            .font(.callout)
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Status", value: \.sortLevel) { r in
                Label(r.level.label, systemImage: Self.icon(r.level))
                    .foregroundStyle(Self.color(r.level))
            }
            .width(min: 80, ideal: 90, max: 110)
            TableColumn("Schrift", value: \.name) { r in
                Text(r.name).lineLimit(1).help(r.face.postScriptName)
            }
            .width(min: 140, ideal: 200)
            TableColumn("Datei", value: \.face.fileName) { r in
                Text(r.face.fileName).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(r.face.path)
            }
            .width(min: 100, ideal: 160)
            TableColumn("Format", value: \.face.format.rawValue) { r in
                Text(r.face.format.rawValue).foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 100, max: 140)
            TableColumn("Meldung", value: \.message) { r in
                Text(r.message).lineLimit(2).help(r.messages.joined(separator: "\n"))
                    .foregroundStyle(r.level == .ok ? .secondary : .primary)
            }
            .width(min: 200, ideal: 360)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            Button("Im Finder zeigen") { reveal(ids) }
            Button("Deaktivieren") { store.setActive(faces(for: ids), false) }
        }
        .overlay {
            if !run.running && rows.isEmpty {
                ContentUnavailableView(onlyProblems ? "Keine Probleme gefunden" : "Keine Ergebnisse",
                                       systemImage: "checkmark.seal")
            }
        }
    }

    private var footer: some View {
        HStack {
            Toggle("Nur Probleme", isOn: $onlyProblems).toggleStyle(.checkbox)
            Spacer()
            Button("Im Finder zeigen") { reveal(selection) }
                .disabled(selection.isEmpty)
            Button {
                let bad = run.results.filter { $0.level == .error }.map(\.face)
                store.setActive(bad, false)
            } label: { Label("Fehlerhafte deaktivieren", systemImage: "circle.slash") }
            .disabled(run.running || !run.results.contains { $0.level == .error && $0.face.location == .library && store.isActive($0.face) })
            .help("Alle Schnitte mit Fehlern deaktivieren (nur Bibliotheksschriften)")
            Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    private func faces(for ids: Set<String>) -> [FontFace] {
        run.results.filter { ids.contains($0.id) }.map(\.face)
    }

    private func reveal(_ ids: Set<String>) {
        ToolsSupport.reveal(faces(for: ids).map(\.path))
    }

    static func icon(_ l: ValidationResult.Level) -> String {
        switch l {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    static func color(_ l: ValidationResult.Level) -> Color {
        switch l {
        case .ok: .green
        case .warning: .orange
        case .error: .red
        }
    }
}

extension ValidationResult {
    /// Für die Tabellensortierung.
    var sortLevel: Int { level.rawValue }
}
