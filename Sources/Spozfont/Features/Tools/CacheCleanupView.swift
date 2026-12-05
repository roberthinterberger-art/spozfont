import SwiftUI
import AppKit

/// Schriftcaches von macOS und Adobe aufräumen.
struct CacheCleanupView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var adobeFiles: [String] = []
    @ViewState private var searching = false
    @ViewState private var working = false
    @ViewState private var result: String?
    @ViewState private var needsRestart = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Wann hilft das?", systemImage: "info.circle").font(.headline)
                        Text("macOS und Adobe-Programme merken sich Schriften in eigenen Zwischenspeichern. Werden diese beschädigt oder veralten sie, erscheinen Schriften doppelt oder gar nicht in Menüs, Texte werden falsch dargestellt, Programme stürzen beim Start ab oder es wird eine alte Version einer Schrift benutzt.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Vorher alle Programme beenden. Die Caches werden danach automatisch neu aufgebaut – das kann beim nächsten Start etwas dauern. Deine Schriftdateien bleiben unangetastet. Gehen dabei Aktivierungen verloren, bietet Spozfont beim nächsten Start an, sie wiederherzustellen.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }

                Section("macOS-Schriftcaches") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Benutzer-Schriftcaches löschen")
                            Text("Nur für deinen Benutzer, ohne Administrator-Passwort").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Löschen …") { clearUserCaches() }.disabled(working)
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("System-Schriftcaches löschen (Admin)")
                            Text("Für alle Benutzer – fragt nach dem Administrator-Passwort").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Löschen …") { clearSystemCaches() }.disabled(working)
                    }
                }

                Section {
                    if searching {
                        HStack { ProgressView().controlSize(.small); Text("Suche Adobe-Schriftlisten …").foregroundStyle(.secondary) }
                    } else if adobeFiles.isEmpty {
                        Label("Keine Adobe-Schriftlisten (AdobeFnt*.lst) gefunden", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    } else {
                        // Zusammenfassung mit gut sichtbarem Knopf – die einzelnen Dateien nur zum Aufklappen
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(adobeFiles.count) Adobe-Schriftliste\(adobeFiles.count == 1 ? "" : "n") gefunden").bold()
                                Text(adobeApps).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Button("In den Papierkorb …") { trashAdobeCaches() }
                                .buttonStyle(.borderedProminent)
                                .disabled(working)
                        }
                        DisclosureGroup("Einzelne Dateien anzeigen") {
                            ForEach(adobeFiles, id: \.self) { p in
                                HStack {
                                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text((p as NSString).lastPathComponent)
                                        Text(shortPath((p as NSString).deletingLastPathComponent))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                                    }
                                    Spacer()
                                    Button { ToolsSupport.reveal([p]) } label: { Image(systemName: "magnifyingglass") }
                                        .buttonStyle(.borderless).help("Im Finder zeigen")
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Adobe-Schriftcaches")
                        Spacer()
                        Button { findAdobeCaches() } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).help("Erneut suchen").disabled(searching)
                    }
                } footer: {
                    HStack {
                        Text("InDesign, Illustrator & Co. legen Listen „AdobeFnt*.lst“ an. Adobe-Programme müssen beim Löschen geschlossen sein.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                }

                if let result {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result).fixedSize(horizontal: false, vertical: true)
                                if needsRestart {
                                    Text("Bitte abmelden oder Mac neu starten, damit die Caches neu aufgebaut werden.").bold()
                                }
                            }
                        } icon: {
                            Image(systemName: needsRestart ? "arrow.triangle.2.circlepath" : "info.circle")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 620, height: 600)
        .onAppear(perform: findAdobeCaches)
    }

    /// Von welchen Programmen die Listen stammen (z. B. „InDesign, Illustrator, Photoshop, Bridge“).
    private var adobeApps: String {
        let names = ["InDesign", "Illustrator", "Photoshop", "Bridge", "Acrobat", "After Effects", "Premiere", "Animate", "Dreamweaver"]
        let found = names.filter { n in adobeFiles.contains { $0.contains(n) } }
        return found.isEmpty ? "Von Adobe-Programmen" : "Von " + found.joined(separator: ", ")
    }

    private func shortPath(_ p: String) -> String {
        let home = NSHomeDirectory()
        return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }

    // MARK: macOS

    private func clearUserCaches() {
        guard ToolsSupport.confirm("Benutzer-Schriftcaches löschen?",
                                   "Beende vorher am besten alle Programme. Anschließend solltest du dich ab- und wieder anmelden.",
                                   ok: "Löschen") else { return }
        runTool("/usr/bin/atsutil", ["databases", "-removeUser"], success: "Die Benutzer-Schriftcaches wurden gelöscht.")
    }

    private func clearSystemCaches() {
        guard ToolsSupport.confirm("System-Schriftcaches löschen?",
                                   "Dafür ist das Administrator-Passwort nötig. Beende vorher alle Programme und starte den Mac danach neu.",
                                   ok: "Fortfahren") else { return }
        runTool("/usr/bin/osascript",
                ["-e", "do shell script \"/usr/bin/atsutil databases -remove\" with administrator privileges"],
                success: "Die System-Schriftcaches wurden gelöscht.")
    }

    private func runTool(_ tool: String, _ args: [String], success: String) {
        working = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { ToolsSupport.run(tool, args) }.value
            working = false
            if r.status == 0 {
                result = success
                needsRestart = true
                store.statusMessage = success
            } else if r.output.contains("-128") {   // Benutzer hat abgebrochen
                result = "Abgebrochen."
                needsRestart = false
            } else {
                result = "Fehler (\(r.status)): " + r.output.trimmingCharacters(in: .whitespacesAndNewlines)
                needsRestart = false
            }
        }
    }

    // MARK: Adobe

    private func findAdobeCaches() {
        searching = true
        Task {
            let found = await Task.detached(priority: .utility) { Self.adobeFontLists() }.value
            adobeFiles = found
            searching = false
        }
    }

    /// Sucht AdobeFnt*.lst unter ~/Library (nur in Adobe-Ordnern, begrenzte Tiefe).
    nonisolated static func adobeFontLists() -> [String] {
        let lib = NSHomeDirectory() + "/Library"
        let roots = ["Application Support", "Caches", "Preferences"].map { lib + "/" + $0 }
        let fm = FileManager.default
        var result: [String] = []
        for root in roots {
            guard let top = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in top where name.localizedCaseInsensitiveContains("adobe") {
                let base = URL(fileURLWithPath: root).appendingPathComponent(name)
                guard let en = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsPackageDescendants]) else { continue }
                for case let url as URL in en {
                    if en.level > 7 { en.skipDescendants(); continue }
                    let n = url.lastPathComponent
                    if n.hasPrefix("AdobeFnt"), n.lowercased().hasSuffix(".lst") {
                        result.append(url.path)
                    }
                }
            }
        }
        return result.sorted()
    }

    private func trashAdobeCaches() {
        let running = NSWorkspace.shared.runningApplications
            .filter { ($0.bundleIdentifier ?? "").lowercased().hasPrefix("com.adobe.") && $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
        var text = "\(adobeFiles.count) Datei\(adobeFiles.count == 1 ? "" : "en") werden in den Papierkorb gelegt. Adobe-Programme bauen die Listen beim nächsten Start neu auf."
        if !running.isEmpty {
            text += "\n\nAchtung, noch geöffnet: " + running.joined(separator: ", ") + ". Bitte zuerst beenden."
        }
        guard ToolsSupport.confirm("Adobe-Schriftcaches löschen?", text, ok: "In den Papierkorb") else { return }
        var errors: [String] = []
        var count = 0
        for p in adobeFiles {
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil); count += 1 }
            catch { errors.append((p as NSString).lastPathComponent + ": " + error.localizedDescription) }
        }
        result = "\(count) Adobe-Schriftliste\(count == 1 ? "" : "n") in den Papierkorb gelegt."
            + (errors.isEmpty ? "" : "\n\nNicht möglich:\n" + errors.prefix(8).joined(separator: "\n"))
        needsRestart = false
        findAdobeCaches()
    }
}
