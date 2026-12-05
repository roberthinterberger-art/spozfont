# AGENTS.md – Spozfont

Anleitung für KI-Agenten und Entwickler, die an diesem Projekt arbeiten. Für Nutzer: [README.md](README.md).

## Was das ist

Spozfont ist eine native macOS-Schriftverwaltung (SwiftUI + AppKit, Swift 5.9, macOS 14+). Ein einziges ausführbares Swift-Paket-Ziel, keine externen Abhängigkeiten, kein Xcode-Projekt.

## Befehle

| Zweck | Befehl |
|---|---|
| Schnell prüfen, ob es kompiliert | `swift build` |
| App bauen (Release, signiert, Universal) | `./scripts/build_app.sh` → `build/Spozfont.app`; Zielordner `SPOZFONT_BUILD_DIR`, ohne FontForge `SPOZFONT_NO_FONTFORGE=1` |
| Starten | `open build/Spozfont.app` |
| Signatur-Zertifikat einmalig anlegen | `./scripts/setup_signing.sh` |
| Icon neu erzeugen | `swift scripts/make_icon.swift icon/vorlage-spozfinder.png /tmp/icon.png SourceSerif4.ttf` (färbt um und setzt „Aa“ in Source Serif 4, OFL; Schrift von github.com/google/fonts/tree/main/ofl/sourceserif4 laden, keine Apple-Systemschrift), dann `swift ../finder_app/scripts/make_icon.swift /tmp/icon.png /tmp/AppIcon.iconset Resources/AppIcon.png` (macOS-Raster) und `iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns` |

Es gibt keine Tests. Prüfen heißt: `swift build` ohne Fehler, dann die App bauen und die geänderte Funktion von Hand ausprobieren.

## Aufbau

```
Package.swift
Sources/Spozfont/
  App/          Einstieg (SpozfontApp.swift), Menüs
  Core/         FontModels (Datenmodell, @ViewState), FontScanner (Einlesen, Index),
                LibraryStore (Bibliothek, Sets, Speichern), FontActivation (Ein/Aus über CoreText)
  UI/           Hauptfenster, Seitenleiste, Schriftliste (FontOutlineView)
  Features/
    Preview/    Vorschau-Reiter: Text, Wasserfall, Zeichen, Info, variable Achsen, OpenType-Features
    Classify/   Automatische Klassifikation (nutzt Resources/typeclasses.json)
    Similar/    Ähnliche Schriften
    Documents/  Schriften aus PDF, EPS/PS, IDML lesen und abgleichen
    Convert/    Type 1 → OpenType (ruft FontForge mit Resources/convert_type1.py auf), FontForgeMissingView
    Update/     Nach Updates suchen, selbst austauschen (wie Spozfinder)
    Tools/      Dubletten, Prüfung, Cache leeren, Musterblätter, intelligente Sets
    Import/     FontExplorer-X-Import (nur lesen). Den Namen nur für diese Funktion nennen, nie als Werbung wie „Ersatz für …“ (Markenrecht)
    Help/       Hilfe-Fenster, Über-Fenster
Resources/      AppIcon, convert_type1.py, typeclasses.json (werden ins App-Bundle kopiert)
scripts/        build_app.sh, bundle_fontforge.py, setup_signing.sh, make_icon.swift
icon/           Vorlage für das Icon
```

## Regeln, die man kennen muss

- **`@ViewState` statt `@State`.** Die Command Line Tools enthalten kein SwiftUI-Makro-Plugin. `@ViewState` ist in `Core/FontModels.swift` definiert. Kein `@State`, kein `@Observable`-Makro, keine anderen Makros einführen, sonst bricht der Build ohne Xcode.
- **Oberfläche ist Deutsch.** Alle sichtbaren Texte, Hilfe und Fehlermeldungen auf Deutsch, in einfacher Sprache. Neue Funktionen auch in `Features/Help/HelpView.swift` beschreiben.
- **Dateien des Nutzers nie verschieben oder ändern.** Spozfont verwaltet Schriften nur über Verweise. Löschen nur nach Rückfrage und in den Papierkorb.
- **Bibliothek ist Nutzerdaten.** `~/Library/Application Support/Spozfont/library.json` nicht in einem inkompatiblen Format überschreiben. Beim Ändern des Formats Lesen alter Dateien erhalten. `LibraryStore` legt bei unlesbaren Dateien eine Sicherung an; das so lassen.
- **Ressourcen über das App-Bundle laden** (`Bundle.main`). Neue Ressourcen-Dateien müssen in `scripts/build_app.sh` ins Bundle kopiert werden.
- **FontForge ist freiwillig.** Fehlt es, muss die App ohne Absturz laufen, die Umwandlung abschalten und `FontForgeMissingView` (Anleitung Homebrew + `brew install fontforge`) zeigen.
- **Releases nie mit FontForge.** FontForge ist GPLv3; mitgeliefert müssten alle Lizenzen und der Quellcode beiliegen. Release-Builds immer mit `SPOZFONT_NO_FONTFORGE=1` und außerhalb von `build/`:
  `SPOZFONT_BUILD_DIR=/tmp/rel/Spozfont SPOZFONT_NO_FONTFORGE=1 ./scripts/build_app.sh`, dann in `/tmp/rel`: `ditto -c -k --keepParent Spozfont Spozfont.zip`. Tag `vX.Y`, Anhang muss `Spozfont.zip` heißen (darin `Spozfont/Spozfont.app`), signiert mit „Spozfinder Signatur“. Version in `build_app.sh` vorher hochzählen. Der Build ist Universal (arm64 + x86_64); `arch -x86_64` testet die Intel-Hälfte unter Rosetta.
- **Updates (`Features/Update/`):** wie bei Spozfinder. Fragt `api.github.com/repos/roberthinterberger-art/spozfont/releases/latest` (abschaltbar), tauscht sich nur aus, wenn die geladene App die Designated Requirement der laufenden erfüllt. Diese Prüfung nie entfernen oder lockern. Selbst gebaute Apps (Package.swift zwei Ebenen über der App) tauschen sich nicht aus. Testhilfe `SPOZFONT_UPDATE_AUTOINSTALL=1`.
- **Testen ohne echte Daten:** `CFFIXED_USER_HOME=/tmp/leer build/Spozfont.app/Contents/MacOS/Spozfont` – sonst arbeitet eine zweite Kopie mit der echten Bibliothek des Nutzers.
- **Signatur:** Das Zertifikat heißt „Spozfinder Signatur“ und wird mit Spozfinder geteilt. Nicht umbenennen, sonst verlieren beide Apps ihre macOS-Erlaubnisse.

## Nicht einchecken

`.build/`, `build/`, `.swiftpm/`, `*.iconset/` (stehen in `.gitignore`).

## Verwandte Projekte

- Spozfinder (Dateimanager), gleicher Aufbau und gleiche Signatur: `../finder_app`
