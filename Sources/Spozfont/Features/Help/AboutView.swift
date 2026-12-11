import SwiftUI

/// Fenster „Über Spozfont“.
struct FontAboutView: View {
    @Environment(\.openWindow) private var openWindow
    static let author = "Robert Hinterberger"
    static let year = "2026"
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private static var fontForgeLicenseURL: URL? {
        guard let res = Bundle.main.resourceURL else { return nil }
        let url = res.appendingPathComponent("fontforge/LICENSE-FontForge.txt")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private let highlights: [(String, String)] = [
        ("checkmark.circle", "Schriften mit einem Klick aktivieren – auch per Leertaste"),
        ("folder", "Sets, Set-Ordner und intelligente Sets"),
        ("square.grid.3x2", "Automatische Klassifikation nach DIN 16518"),
        ("exclamationmark.2", "Doppelte Schriften finden und aufräumen"),
        ("clock.badge.exclamationmark", "Alte Type-1-Schriften in OpenType umwandeln"),
        ("text.magnifyingglass", "Ähnliche Schriften per Bild finden"),
        ("doc.text.magnifyingglass", "Schriften aus InDesign, Illustrator und PDF finden"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                Text("Spozfont").font(.system(size: 26, weight: .bold))
                Text("Version \(version)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Text("Deine Schriftverwaltung – schnell, übersichtlich, ohne Abo.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
            .padding(.top, 28)
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(highlights, id: \.1) { icon, text in
                    HStack(spacing: 10) {
                        Image(systemName: icon)
                            .foregroundStyle(.tint)
                            .frame(width: 20)
                        Text(text).font(.callout)
                    }
                }
            }
            .padding(.horizontal, 36)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().padding(.vertical, 16)

            // Wie bei Spozfinder: wer, womit, wofür
            VStack(spacing: 6) {
                LabeledContent("Idee & Entwicklung") { Text(Self.author).fontWeight(.semibold) }
                LabeledContent("Umgesetzt mit") { Text("Swift · SwiftUI · AppKit") }
                LabeledContent("Programmiert mit Unterstützung von") { Text("Claude Code") }
                LabeledContent("Systemvoraussetzung") { Text("macOS 14 oder neuer") }
                LabeledContent("Läuft auf") {
                    let v = ProcessInfo.processInfo.operatingSystemVersion
                    Text("macOS \(v.majorVersion).\(v.minorVersion)")
                }
            }
            .font(.callout)
            .padding(.horizontal, 36)

            Divider().padding(.vertical, 16)

            VStack(alignment: .leading, spacing: 10) {
                credit("Umwandeln alter Schriften",
                       Self.fontForgeLicenseURL != nil
                       ? "Für „In OpenType umwandeln“ ist **FontForge** enthalten (GPLv3 oder neuer, [fontforge.org](https://fontforge.org)). Der Lizenztext liegt in der App."
                       : "„In OpenType umwandeln“ nutzt das freie Programm **FontForge** ([fontforge.org](https://fontforge.org)), wenn es installiert ist. Es ist nicht Teil von Spozfont.")
                credit("Daten für die Klassifikation",
                       "Wikipedia „List of typefaces“ und Unterseiten sowie die Metadaten von Google Fonts.")
            }
            .font(.caption)
            .padding(.horizontal, 36)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Button("Hilfe öffnen") { openWindow(id: "help") }
                if let url = Self.fontForgeLicenseURL {
                    Button("FontForge-Lizenz anzeigen") { NSWorkspace.shared.open(url) }
                }
            }
            .controlSize(.small)
            .padding(.top, 16)

            Text("© \(Self.year) \(Self.author). Kostenlos nutzbar, auch beruflich; nicht weiterverkaufen (PolyForm Shield 1.0.0).")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 12)
                .padding(.bottom, 20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func credit(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
