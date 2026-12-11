# Spozfont

Schriftverwaltung für macOS. Native SwiftUI/AppKit-App, macOS 14+.

Spozfont zeigt alle Schriften auf einen Blick, schaltet sie mit einem Klick ein und aus, ordnet sie in Sets und hält die Sammlung sauber. Die Schriftdateien bleiben, wo sie sind: Spozfont kopiert und verschiebt nichts.

## Installieren

Die fertige App gibt es unter [Releases](https://github.com/roberthinterberger-art/spozfont/releases): `Spozfont.zip` laden, entpacken, `Spozfont.app` in den Ordner „Programme“ ziehen.

Spozfont ist nicht bei Apple beglaubigt. Beim ersten Start blockiert macOS deshalb die App. Dann: *Systemeinstellungen › Datenschutz & Sicherheit* › ganz unten **Dennoch öffnen**. Das ist nur einmal nötig. Lade die App nur von der Releases-Seite dieses Repos.

Voraussetzung: macOS 14 (Sonoma) oder neuer, Mac mit Apple-Chip oder Intel-Prozessor.

**Updates:** Spozfont sieht einmal am Tag auf GitHub nach einer neuen Version und tauscht sich auf Wunsch selbst aus, aber nur, wenn die neue Version mit demselben Zertifikat signiert ist. Abschaltbar in den Einstellungen.

**Alte Type-1-Schriften umwandeln:** Dafür braucht Spozfont das kostenlose Programm [FontForge](https://fontforge.org). Es ist in der fertigen App nicht enthalten (Lizenzgründe). Wer die Funktion nutzt, bekommt in Spozfont eine Schritt-für-Schritt-Anleitung: [Homebrew](https://brew.sh/de/) installieren, dann im Terminal `brew install fontforge`. Alle anderen Funktionen brauchen FontForge nicht.

## Bauen und starten

```bash
./scripts/build_app.sh        # erzeugt build/Spozfont.app (Apple-Chip + Intel)
open build/Spozfont.app       # oder nach /Programme ziehen
```

Es werden nur die Command Line Tools gebraucht, kein Xcode.

**Freiwillig, aber empfohlen:**
- `brew install fontforge`: wird für „In OpenType umwandeln“ (Type 1 → OTF) gebraucht und beim Bauen in die App gepackt (nur für den eigenen Gebrauch; nicht so weitergeben, siehe „Lizenz und Haftung“). Ohne FontForge baut die App trotzdem, nur das Umwandeln fehlt.
- `./scripts/setup_signing.sh` einmalig ausführen. Es legt das Zertifikat „Spozfinder Signatur“ im Schlüsselbund an (dasselbe wie bei Spozfinder). Damit bleiben macOS-Erlaubnisse auch nach neuem Bauen gültig.

## Funktionen

| Bereich | Was es kann |
|---|---|
| Bibliothek | Ordner hinzufügen (⌘O) oder ins Fenster ziehen, bemerkt Änderungen selbst, neu einlesen (⌘R) |
| Aktivieren | Leertaste, Klick auf den Kreis, ⌥⌘A / ⌥⌘⌫; aktive Schriften bleiben nach Neustart aktiv |
| Sets | Sets und Set-Ordner, intelligente Sets nach Regeln, Favoriten, „Zuletzt aktiviert“ |
| Vorschau | Text mit variablen Achsen und OpenType-Features, Wasserfall, Zeichen, Info, Vergleich |
| Klassifikation | Automatische Einordnung nach Schriftklassen |
| Ähnliche Schriften | Findet ähnlich aussehende Schriften |
| Dokumente prüfen | Liest die Schriften aus PDF, EPS/PS und IDML und gleicht sie mit der Bibliothek ab |
| Umwandeln | Type 1 (Mac-Koffer, PFB/PFA) in OpenType-CFF, mit Kerning |
| Aufräumen | Dubletten, Schrift-Prüfung, Schriftcaches leeren, Musterblätter erzeugen |
| Import | Sets und aktive Schriften aus FontExplorer X übernehmen (liest nur, ändert nichts) |
| KI-Assistenten | Kommandozeile `Spozfont --fonts` für Claude und andere Agenten: Schriften suchen, Status und Dokumentschriften abfragen; aktivieren nur nach Bestätigung im Fenster (siehe unten) |
| Hilfe | ⌘? öffnet die eingebaute Hilfe |

## Für KI-Assistenten

Agenten wie Claude Code können Spozfont über die Kommandozeile nutzen. Abfragen laufen ohne Rückfrage, Aktivieren und Deaktivieren nur, wenn du im Fenster bestätigst. Spozfont verschiebt dabei nie Dateien und schreibt nicht in die Bibliothek.

```bash
S=/Applications/Spozfont.app/Contents/MacOS/Spozfont
$S --fonts list garamond                  # Familien suchen
$S --fonts list --aktiv --bibliothek      # aktive eigene Schriften
$S --fonts info "Adobe Garamond"          # Schnitte, Status, Dateien
$S --fonts doc Plakat.indd                # welche Schriften ein Dokument braucht
$S --fonts activate --doc Plakat.indd     # diese aktivieren (mit Bestätigung)
```

`$S --fonts help` zeigt alle Befehle. In Bertfinity gibt es dazu den Skill „spozfont“.

## Daten

- Bibliothek, Sets, Index: `~/Library/Application Support/Spozfont/` (`library.json`, `index-v3.json`)
- Einstellungen: `UserDefaults` der App (`local.spozfont.app`)

## Herkunft

Bis Dezember 2026 lag Spozfont als zweites Programm im Swift-Paket von Spozfinder (`finder_app/Sources/Spozfont`). Seitdem ist es ein eigenes Projekt.

Für Agenten und Entwickler: siehe [AGENTS.md](AGENTS.md).

## Lizenz und Haftung

Spozfont ist kostenlos und bleibt es. Jeder darf es nutzen, auch beruflich und in Firmen, und für sich anpassen. Nicht erlaubt ist, Spozfont oder eine umgebaute Fassung als eigenes, konkurrierendes Produkt anzubieten, zu verkaufen oder unter anderem Namen zu verbreiten. Rechtlich gilt die [PolyForm Shield License 1.0.0](LICENSE); früher veröffentlichte Versionen bleiben unter MIT. Name und App-Symbol sind gesondert geschützt. Es ist ein kostenloses Hobbyprojekt ohne Gewähr.

**Fremde Teile:**
- `Resources/typeclasses.json` ist eine Liste, die Schriftnamen einer Schriftklasse zuordnet. Sie wurde aus Angaben der Wikipedia und den Metadaten von [Google Fonts](https://github.com/google/fonts) zusammengestellt und ins Deutsche übertragen. Die Liste enthält nur Namen und Klassen, keine Schriften. Diese eine Datei steht vorsorglich unter [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/deed.de), siehe `Resources/LICENSE-typeclasses.txt`.
- [FontForge](https://fontforge.org) (GPLv3 oder neuer) ist nicht Teil dieses Repos. `scripts/build_app.sh` packt ein vorhandenes FontForge beim Bauen in die App. Wer eine so gebaute App weitergibt, muss die Lizenzen von FontForge und seinen Bibliotheken beilegen.
- Das App-Icon (Vogel) wurde mit ChatGPT erzeugt. Das „Aa“ ist in [Source Serif 4](https://github.com/adobe-fonts/source-serif) gesetzt (SIL Open Font License); die Schrift selbst ist nicht im Repo.

**Schriftlizenzen:** Spozfont enthält keine Schriften. Ob du eine Schrift umwandeln oder weitergeben darfst, regelt ihre Lizenz.

## Datenschutz

Spozfont baut keine Netzwerkverbindungen auf und sammelt keine Daten: keine Statistik, keine Konten, keine Werbung. Alles bleibt auf deinem Mac (siehe „Daten“ oben).

## Marken

FontExplorer X ist eine Marke von Monotype. Spozfont ist ein unabhängiges Projekt und steht in keiner Verbindung zu Monotype. Der Name wird nur genannt, um die Übernahme-Funktion zu beschreiben.
