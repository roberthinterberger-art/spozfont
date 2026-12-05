import SwiftUI

/// Menüpunkte „Über Spozfont“ und Hilfe-Menü.
struct SpozfontHelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    private func openHelp(_ topic: String) {
        UserDefaults.standard.set(topic, forKey: "spozfontHelpTopic")
        openWindow(id: "help")
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("Über Spozfont") { openWindow(id: "about") }
        }
        CommandGroup(replacing: .help) {
            Button("Spozfont-Hilfe") { openHelp("start") }
                .keyboardShortcut("?", modifiers: .command)
            Button("Tastenkürzel") { openHelp("shortcuts") }
            Button("Häufige Fragen") { openHelp("faq") }
        }
    }
}
