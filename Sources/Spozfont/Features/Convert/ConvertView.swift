import SwiftUI

/// Fenster „In OpenType umwandeln“: Übersicht → Fortschritt → Bericht.
struct ConvertView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let faces: [FontFace]

    @ViewState private var trashOld = false
    @ViewState private var running = false
    @ViewState private var done = 0
    @ViewState private var summary: LibraryStore.ConversionSummary?

    private var convertible: [FontFace] { store.convertibleFaces(faces) }
    private var families: Int { Set(convertible.map(\.family)).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.doc.on.clipboard")
                    .font(.system(size: 30)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("In OpenType umwandeln").font(.headline)
                    Text("PostScript Type 1 wird von Adobe-Programmen seit 2023 nicht mehr unterstützt.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            if let summary {
                result(summary)
            } else if running {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(done), total: Double(max(1, convertible.count)))
                    Text("Wandle um: \(done) von \(convertible.count) Schnitten …").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                .frame(maxHeight: .infinity)
            } else {
                overview
            }

            HStack {
                Spacer()
                if summary != nil {
                    Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                    Button("\(convertible.count) Schnitt\(convertible.count == 1 ? "" : "e") umwandeln") { start() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(running || convertible.isEmpty || !FontConverter.isAvailable)
                }
            }
        }
        .padding(20)
        .frame(width: 540, height: 400)
        .onAppear {
            // Testhilfe: SPOZFONT_TEST_CONVERT_START=1 startet sofort (ohne Papierkorb)
            if ProcessInfo.processInfo.environment["SPOZFONT_TEST_CONVERT_START"] == "1" { start() }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            if convertible.isEmpty {
                Text("In der Auswahl sind keine Type-1-Schriften aus der Bibliothek.").foregroundStyle(.secondary)
            } else {
                Text("\(convertible.count) Schnitte aus \(families) Famili\(families == 1 ? "e" : "en") werden in OpenType (.otf) umgewandelt.")
                Label("Die Umrisse bleiben exakt gleich, das Kerning wird mitgenommen.", systemImage: "checkmark.circle")
                Label("Neue Dateien liegen im Bibliotheksordner unter „\(FontConverter.targetFolderName)“ – in derselben Ordnerstruktur.", systemImage: "folder")
                Label("War die alte Schrift aktiv, wird die neue aktiviert.", systemImage: "bolt.circle")
            }
            Toggle("Alte Dateien danach in den Papierkorb legen", isOn: $trashOld)
                .padding(.top, 4)
            Text("Nur wenn alle Schnitte einer Datei erfolgreich umgewandelt wurden. Aus dem Papierkorb lassen sie sich zurückholen.")
                .font(.caption).foregroundStyle(.secondary)
            if !FontConverter.isAvailable {
                FontForgeMissingView()
            }
            Spacer()
            Text("Hinweis: Manche Schriftlizenzen verbieten das Umwandeln – bei gekauften Schriften im Zweifel die Lizenz prüfen.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .labelStyle(.titleAndIcon)
    }

    private func result(_ s: LibraryStore.ConversionSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("\(s.converted) Schnitte umgewandelt", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            if s.trashedFiles > 0 { Label("\(s.trashedFiles) alte Dateien in den Papierkorb gelegt", systemImage: "trash") }
            if s.kernMissing > 0 {
                Label("\(s.kernMissing) davon ohne Kerning (die alte Schrift hatte keins oder es war nicht zu finden)", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
            if !s.failedFaces.isEmpty {
                Button(role: .destructive) { trashFailed(s) } label: {
                    Label("Nicht umwandelbare in den Papierkorb …", systemImage: "trash")
                }
                .disabled(running)
            }
            if !s.failed.isEmpty {
                Label("\(s.failed.count) nicht umgewandelt:", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                List(s.failed.indices, id: \.self) { i in
                    VStack(alignment: .leading) {
                        Text(s.failed[i].name)
                        Text(s.failed[i].error).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listStyle(.bordered)
            } else {
                Spacer()
            }
        }
    }

    /// Nur Dateien, deren Schnitte ALLE nicht umwandelbar und alt (Type 1/Bitmap) sind – ein Koffer mit
    /// einer brauchbaren TrueType-Schrift darin bleibt.
    private func trashableFailed(_ s: LibraryStore.ConversionSummary) -> [FontFace] {
        let failedIDs = Set(s.failedFaces.map(\.id))
        let byPath = Dictionary(grouping: store.faces, by: \.path)
        return s.failedFaces.filter { f in
            (byPath[f.path] ?? [f]).allSatisfy { failedIDs.contains($0.id) && $0.format.isLegacy }
        }
    }

    private func trashFailed(_ s: LibraryStore.ConversionSummary) {
        let list = trashableFailed(s)
        guard !list.isEmpty else {
            store.alertMessage = "Die nicht umwandelbaren Schriften liegen in Dateien, die noch andere brauchbare Schriften enthalten – sie bleiben deshalb erhalten."
            return
        }
        let files = Set(list.map(\.path)).count
        guard ToolsSupport.confirm(
            "\(list.count) nicht umwandelbare Schnitt\(list.count == 1 ? "" : "e") in den Papierkorb legen?",
            "Das betrifft \(files) Datei\(files == 1 ? "" : "en") samt Begleitdateien. Es sind beschädigte Schriften oder reine Bildschirmschriften ohne Umrisse – macOS und Adobe können sie nicht mehr benutzen.\n\nDu kannst sie aus dem Papierkorb zurückholen.",
            ok: "In den Papierkorb") else { return }
        running = true
        Task {
            let r = await store.trashFaces(list)
            running = false
            var updated = s
            updated.failedFaces = []
            updated.failed = []
            summary = updated
            store.statusMessage = "\(r.trashed) nicht umwandelbare Datei\(r.trashed == 1 ? "" : "en") in den Papierkorb gelegt."
            if !r.errors.isEmpty { store.alertMessage = "Einige Dateien konnten nicht weggeräumt werden:\n\n" + r.errors.prefix(12).joined(separator: "\n") }
        }
    }

    private func start() {
        running = true
        let list = convertible, trash = trashOld
        Task {
            let result = await store.convert(list, trashOld: trash) { n in
                Task { @MainActor in done = n }
            }
            summary = result
            running = false
            store.statusMessage = "\(result.converted) Schnitte in OpenType umgewandelt."
        }
    }
}

/// Hinweis, wenn FontForge fehlt: erklärt Schritt für Schritt, wie man es bekommt.
/// Die Release-Version von Spozfont enthält FontForge nicht (Lizenz, siehe README), darum sieht das jeder Nutzer,
/// der die Umwandlung zum ersten Mal braucht.
struct FontForgeMissingView: View {
    @Environment(\.openURL) private var openURL
    @ViewState private var recheck = 0
    @ViewState private var copied = ""

    static let brewCommand = "brew install fontforge"
    static let homebrewCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#
    static var hasHomebrew: Bool {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var body: some View {
        let _ = recheck   // „Nochmal prüfen“ zeichnet neu und sucht FontForge erneut
        VStack(alignment: .leading, spacing: 8) {
            Label("Zum Umwandeln braucht Spozfont das kostenlose Programm FontForge. Es ist noch nicht installiert.",
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            if Self.hasHomebrew {
                Text("So geht’s: Programm **Terminal** öffnen, diesen Befehl einfügen und Return drücken. Danach hier **Nochmal prüfen** klicken.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                commandRow(Self.brewCommand)
            } else {
                Text("So geht’s, einmalig:").font(.callout)
                Text("1. Programm **Terminal** öffnen und zuerst Homebrew installieren (den Befehl einfügen, Return drücken, dem Text im Terminal folgen):")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                commandRow(Self.homebrewCommand)
                Text("2. Danach FontForge installieren:").font(.callout)
                commandRow(Self.brewCommand)
                Text("3. Hier **Nochmal prüfen** klicken.").font(.callout)
            }
            HStack {
                Button("Nochmal prüfen") { recheck += 1 }
                if !Self.hasHomebrew {
                    Button("Homebrew-Webseite öffnen") { openURL(URL(string: "https://brew.sh/de/")!) }
                }
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func commandRow(_ cmd: String) -> some View {
        HStack(alignment: .top) {
            Text(cmd).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            Button(copied == cmd ? "Kopiert" : "Kopieren") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cmd, forType: .string)
                copied = cmd
            }
            .controlSize(.small)
        }
        .padding(6)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
    }
}
