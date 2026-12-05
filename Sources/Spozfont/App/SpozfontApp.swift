import SwiftUI

@main
struct SpozfontApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ViewState private var store = LibraryStore()

    var body: some Scene {
        Window("Spozfont", id: "main") {
            MainWindow()
                .environment(store)
                .frame(minWidth: 1000, minHeight: 600)
        }
        .defaultSize(width: 1500, height: 900)
        .windowToolbarStyle(.unified)
        .commands {
            SpozfontCommands(store: store)
            SpozfontHelpCommands()
        }

        Window("Spozfont-Hilfe", id: "help") {
            FontHelpView()
        }
        .defaultSize(width: 1000, height: 720)

        Window("Über Spozfont", id: "about") {
            FontAboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        Settings {
            SpozfontSettings()
                .environment(store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Öffnet das Hauptfenster wieder (wird vom Fenster selbst gesetzt).
    @MainActor static var reopenMainWindow: (() -> Void)?
    /// Beim Neustart nach einem Update nicht „Wirklich beenden?“ fragen.
    nonisolated(unsafe) static var quitWithoutAsking = false

    /// Wie FontExplorer: Fenster schließen beendet Spozfont nicht – es läuft im Hintergrund weiter.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Klick aufs Dock-Symbol holt das Fenster zurück.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Task { @MainActor in AppDelegate.reopenMainWindow?() } }
        return true
    }

    /// Wie FontExplorer soll Spozfont immer laufen – deshalb vor dem Beenden nachfragen.
    /// Beim Abmelden, Neustarten oder Ausschalten nicht fragen, sonst hält Spozfont den Mac auf.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.quitWithoutAsking { return .terminateNow }
        if let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason)?.typeCodeValue,
           [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown].contains(reason) {
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = "Spozfont wirklich beenden?"
        alert.informativeText = "Spozfont sollte immer laufen, damit es neue Schriften, Änderungen in deinen Ordnern und Aktivierungen durch andere Programme sofort mitbekommt.\n\nAktivierte Schriften bleiben auch nach dem Beenden aktiv."
        alert.addButton(withTitle: "Weiterlaufen lassen")
        let quit = alert.addButton(withTitle: "Beenden")
        quit.hasDestructiveAction = true
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { return .terminateNow }
        // Abgebrochen: war das Fenster schon zu, wieder öffnen
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            Task { @MainActor in AppDelegate.reopenMainWindow?() }
        }
        return .terminateCancel
    }
}

struct SpozfontCommands: Commands {
    let store: LibraryStore

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Nach Updates suchen …") { store.checkForUpdates() }
        }
        CommandGroup(after: .newItem) {
            Button("Ordner zur Bibliothek hinzufügen …") { store.chooseFolders() }
                .keyboardShortcut("o")
            Button("Schriften aus Dokument …") { store.sheet = .documentFonts(nil) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Aktive Schriften aus FontExplorer übernehmen …") { store.importActiveFromFontExplorer() }
                .disabled(!FontExplorerImport.isAvailable)
            Button("Sets und Ordner aus FontExplorer übernehmen …") { store.sheet = .fontExplorerSets }
                .disabled(!FontExplorerImport.isAvailable)
            Divider()
            Button("Bibliothek neu einlesen") { store.rescan() }
                .keyboardShortcut("r")
        }
        CommandMenu("Schriften") {
            Button("Aktivieren") { store.setActive(store.selectedFaces, true) }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Button("Deaktivieren") { store.setActive(store.selectedFaces, false) }
                .keyboardShortcut(.delete, modifiers: [.command, .option])   // ⌥⌘D gehört macOS (Dock ein/aus)
            Divider()
            Button("Favorit an/aus") { store.toggleFavorite(store.selectedFaces) }
                .keyboardShortcut("f", modifiers: [.command, .option])
            Button("Neues Set aus Auswahl …") {
                if let n = askName("Neues Set", "Name") { store.createSet(name: n, faces: store.selectedFaces) }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Doppelte Schriften …") { store.sheet = .duplicates }
            Button("Alle neu klassifizieren …") { store.reclassifyAllAsk() }
            Button("Ähnliche Schrift finden …") { store.sheet = .similar(store.selectedFaces.first) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("In OpenType umwandeln …") {
                store.sheet = .convert(store.selectedFaces.isEmpty ? store.faces.filter { $0.format == .type1 } : store.selectedFaces)
            }
            Button("Schriften prüfen …") { store.sheet = .validation(store.selectedFaces.isEmpty ? store.faces.filter { $0.location == .library } : store.selectedFaces) }
            Button("Schriftmuster drucken / PDF …") { store.sheet = .specimen(store.selectedFaces) }
                .keyboardShortcut("p")
                .disabled(store.selectedFaces.isEmpty)
            Divider()
            Button("Schrift-Caches bereinigen …") { store.sheet = .cacheCleanup }
        }
    }
}

struct SpozfontSettings: View {
    @Environment(LibraryStore.self) private var store
    @AppStorage(Updater.enabledKey) private var checkUpdates = true
    var body: some View {
        @Bindable var store = store
        Form {
            Section("Bibliothek") {
                Toggle("System- und installierte Schriften anzeigen", isOn: $store.showSystemFonts)
                Text("Spozfont lässt deine Schriften an ihrem Ort. Aktivierte Schriften stehen allen Programmen zur Verfügung – auch nach einem Neustart.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Vorschau") {
                Slider(value: $store.listPreviewSize, in: 12...72) { Text("Größe in der Liste") }
            }
            Section {
                Toggle("Automatisch nach Updates suchen", isOn: $checkUpdates)
                Button("Jetzt suchen …") { store.checkForUpdates() }
            } header: {
                Text("Updates")
            } footer: {
                Text("Einmal am Tag fragt Spozfont bei GitHub nach, ob es eine neue Version gibt. Dabei wird nichts über dich oder deine Schriften übertragen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding()
    }
}
