# Spozfont

Schriftverwaltung für macOS. Native SwiftUI/AppKit-App, macOS 14+.

Spozfont zeigt alle Schriften auf einen Blick, schaltet sie mit einem Klick ein und aus, ordnet sie in Sets und hält die Sammlung sauber. Die Schriftdateien bleiben, wo sie sind: Spozfont kopiert und verschiebt nichts.

## Bauen und starten

```bash
./scripts/build_app.sh        # erzeugt build/Spozfont.app
open build/Spozfont.app       # oder nach /Programme ziehen
```

Es werden nur die Command Line Tools gebraucht, kein Xcode.

**Freiwillig, aber empfohlen:**
- `brew install fontforge`: wird beim Bauen in die App gepackt und für „In OpenType umwandeln“ (Type 1 → OTF) gebraucht. Ohne FontForge baut die App trotzdem, nur das Umwandeln fehlt.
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
| Hilfe | ⌘? öffnet die eingebaute Hilfe |

## Daten

- Bibliothek, Sets, Index: `~/Library/Application Support/Spozfont/` (`library.json`, `index-v3.json`)
- Einstellungen: `UserDefaults` der App (`local.spozfont.app`)

## Herkunft

Bis Dezember 2026 lag Spozfont als zweites Programm im Swift-Paket von Spozfinder (`finder_app/Sources/Spozfont`). Seitdem ist es ein eigenes Projekt.

Für Agenten und Entwickler: siehe [AGENTS.md](AGENTS.md).

## Marken

FontExplorer X ist eine Marke von Monotype. Spozfont ist ein unabhängiges Projekt und steht in keiner Verbindung zu Monotype. Der Name wird nur genannt, um die Übernahme-Funktion zu beschreiben.
