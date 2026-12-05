import Foundation

/// Startpunkt: Mit `--fonts` läuft nur die Kommandozeile (siehe FontCLI), noch bevor die App
/// ihre Bibliothek lädt – so verändert ein Kommandozeilen-Aufruf nie library.json.
@main
enum EntryPoint {
    static func main() {
        if CommandLine.arguments.contains("--fonts") {
            FontCLI.runFromCommandLine()
        }
        SpozfontApp.main()
    }
}
