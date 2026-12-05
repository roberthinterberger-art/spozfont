import SwiftUI

// MARK: - Datenmodell

struct FontHelpShortcut: Hashable {
    let keys: String
    let action: String
}

enum FontHelpBlock: Hashable {
    case text(String)              // Markdown erlaubt (**fett**, *kursiv*)
    case heading(String)
    case bullets([String])
    case steps([String])
    case shortcuts([FontHelpShortcut])
    case tip(String)
    case note(String)
}

struct FontHelpTopic: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let blocks: [FontHelpBlock]

    /// Volltext für die Suche
    var searchText: String {
        var parts = [title]
        for b in blocks {
            switch b {
            case .text(let s), .heading(let s), .tip(let s), .note(let s): parts.append(s)
            case .bullets(let l), .steps(let l): parts += l
            case .shortcuts(let l): parts += l.flatMap { [$0.keys, $0.action] }
            }
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - Fenster

struct FontHelpView: View {
    @AppStorage("spozfontHelpTopic") private var selection = "start"
    @ViewState private var query = ""

    private var topics: [FontHelpTopic] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return FontHelpContent.topics }
        return FontHelpContent.topics.filter { $0.searchText.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(selection) }, set: { selection = $0 ?? "start" })) {
                ForEach(FontHelpContent.groups, id: \.0) { group, ids in
                    let items = topics.filter { ids.contains($0.id) }
                    if !items.isEmpty {
                        Section(group) {
                            ForEach(items) { t in
                                Label(t.title, systemImage: t.icon).tag(t.id)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
            .searchable(text: $query, placement: .sidebar, prompt: "Hilfe durchsuchen")
        } detail: {
            if let topic = FontHelpContent.topics.first(where: { $0.id == selection }) {
                FontHelpTopicView(topic: topic)
                    .id(topic.id)
            } else {
                ContentUnavailableView("Thema wählen", systemImage: "questionmark.circle")
            }
        }
        .frame(minWidth: 780, minHeight: 520)
    }
}

struct FontHelpTopicView: View {
    let topic: FontHelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: topic.icon)
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(.tint)
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 36)
                    Text(topic.title).font(.largeTitle.bold())
                }
                .padding(.bottom, 4)
                ForEach(Array(topic.blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func blockView(_ block: FontHelpBlock) -> some View {
        switch block {
        case .text(let s):
            Text(md(s)).fixedSize(horizontal: false, vertical: true)
        case .heading(let s):
            Text(s).font(.title3.bold()).padding(.top, 8)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(md(item)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .steps(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(i + 1)")
                            .font(.callout.weight(.bold)).monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Color.accentColor, in: Circle())
                        Text(md(item)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .shortcuts(let list):
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                ForEach(list, id: \.self) { s in
                    GridRow {
                        Text(s.keys)
                            .font(.system(.callout, design: .rounded).weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.quaternary, in: .rect(cornerRadius: 5))
                            .gridColumnAlignment(.trailing)
                        Text(md(s.action))
                    }
                }
            }
        case .tip(let s):
            callout(s, icon: "lightbulb.fill", color: .yellow)
        case .note(let s):
            callout(s, icon: "exclamationmark.triangle.fill", color: .orange)
        }
    }

    private func callout(_ s: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            Text(md(s)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.10), in: .rect(cornerRadius: 8))
    }

    private func md(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

// MARK: - Inhalte

enum FontHelpContent {
    static let groups: [(String, [String])] = [
        ("Grundlagen", ["start", "browse", "activate", "sets"]),
        ("Ordnung", ["classify", "duplicates", "convert"]),
        ("Werkzeuge", ["similar", "documents", "fontexplorer", "tools"]),
        ("Referenz", ["shortcuts", "faq"]),
    ]

    static let topics: [FontHelpTopic] = [
        // MARK: Erste Schritte
        FontHelpTopic(id: "start", title: "Erste Schritte", icon: "hand.wave", blocks: [
            .text("**Spozfont** ist deine Schriftverwaltung. Du siehst alle Schriften auf einen Blick, schaltest sie mit einem Klick ein und aus, ordnest sie in Sets und hältst deine Sammlung sauber."),
            .heading("Deine Schriften hinzufügen"),
            .steps([
                "Menü *Ablage → Ordner zur Bibliothek hinzufügen …* (**⌘O**) oder das **+** neben „Ordner“ in der Seitenleiste.",
                "Deinen Schriftordner wählen, z. B. **~/Schriften** (der Ordner „Schriften“ in deinem Benutzerordner).",
                "Spozfont liest alle Schriften ein – den Fortschritt siehst du unten in der Seitenleiste.",
            ]),
            .text("Du kannst Ordner oder einzelne Schriftdateien auch einfach ins Fenster ziehen. Spozfont lässt deine Dateien, wo sie sind – es kopiert oder verschiebt nichts."),
            .tip("Änderungen in deinen Ordnern bemerkt Spozfont von selbst. Falls doch mal etwas fehlt: *Ablage → Bibliothek neu einlesen* (**⌘R**)."),
            .heading("Spozfont läuft immer"),
            .bullets([
                "Spozfont ist dafür gedacht, **immer im Hintergrund zu laufen**. Damit es automatisch startet, wenn du dich am Mac anmeldest, steht es unter **Systemeinstellungen → Allgemein → Anmeldeobjekte** – dort kannst du das auch wieder ausschalten.",
                "So bekommt es neue Schriften, Änderungen in deinen Ordnern und Aktivierungen durch andere Programme sofort mit.",
                "Schließt du das Fenster, läuft Spozfont im Hintergrund weiter – ein Klick aufs Dock-Symbol holt es zurück. Beim Beenden (⌘Q) fragt Spozfont deshalb nach. Beim Abmelden, Neustarten oder Ausschalten fragt es nicht – dann hält es den Mac nicht auf.",
                "**Aktivierte Schriften bleiben aktiv**, auch wenn Spozfont beendet ist oder der Mac neu startet.",
            ]),
            .heading("Das Fenster im Überblick"),
            .bullets([
                "**Links – Seitenleiste:** Bibliothek, Sets, Ordner, Klassifikation, Prüfen und Formate.",
                "**Mitte – Schriftliste:** alle Familien mit Vorschau. Familien mit mehreren Schnitten klappst du mit dem Pfeil auf.",
                "**Rechts – Vorschau:** die gewählte Schrift in Ruhe ansehen, mit Text, Wasserfall, Zeichen, Info und Vergleich.",
                "**Oben:** Aktivieren/Deaktivieren, Vorschautext, *Dokument prüfen*, *Hinzufügen* und das Suchfeld.",
            ]),
            .text("In den Einstellungen (**⌘,**) legst du fest, ob auch die System- und installierten Schriften angezeigt werden."),
        ]),

        // MARK: Schriften ansehen
        FontHelpTopic(id: "browse", title: "Schriften ansehen", icon: "textformat", blocks: [
            .heading("Die Liste"),
            .bullets([
                "Jede Familie steht in einer Zeile – mit Vorschau, Anzahl der Schnitte, Klasse, Format, Hersteller und Version.",
                "Klick auf einen Spaltenkopf sortiert. Spalten kannst du breiter ziehen und umstellen.",
                "Der Kreis ganz vorne zeigt den Zustand: aktiv, inaktiv, teilweise aktiv oder Systemschrift (immer aktiv).",
                "Das **Suchfeld** oben rechts findet Familie, Hersteller oder PostScript-Namen.",
            ]),
            .heading("Vorschautext und Größe"),
            .bullets([
                "Im Feld **Vorschautext** oben tippst du deinen eigenen Text. Leer lassen = jede Schrift zeigt ihren Namen.",
                "Das Sternchen-Symbol daneben bietet fertige Beispieltexte (z. B. „Hamburgefonstiv“, Umlaute, Ziffern).",
                "Mit dem **Größenregler** unten rechts in der Statusleiste machst du die Vorschau in der Liste kleiner oder größer.",
            ]),
            .heading("Die Vorschau rechts"),
            .text("Wähle eine Schrift – rechts siehst du sie groß. Oben schaltest du zwischen fünf Ansichten um:"),
            .bullets([
                "**Text:** eigener Mustertext mit Größe, Zeilenabstand, Laufweite, Ausrichtung und umgekehrten Farben. Bei variablen Schriften gibt es Regler für die **Achsen**, außerdem lassen sich **OpenType-Features** (z. B. Ligaturen, Mediävalziffern) ein- und ausschalten.",
                "**Wasserfall:** derselbe Text in vielen Größen untereinander.",
                "**Zeichen:** alle Zeichen der Schrift. Klick zeigt das Zeichen groß, Rechtsklick kopiert es.",
                "**Info:** Hersteller, Version, Format, Lizenz, Dateipfad – mit *Im Finder zeigen* und *Pfad kopieren*.",
                "**Vergleich:** mehrere Schriften untereinander mit demselben Text.",
            ]),
            .heading("Schriften vergleichen"),
            .text("Wähle mit **⌘-Klick** (einzeln) oder **⇧-Klick** (Bereich) mehrere Schriften aus und öffne rechts die Ansicht **Vergleich**. Mit *Einzeilig* passt mehr auf den Bildschirm."),
            .tip("Alte Type-1-Schriften kann macOS teilweise nicht mehr anzeigen. Dann steht in der Liste ein Hinweis – nach dem Umwandeln in OpenType klappt die Vorschau."),
        ]),

        // MARK: Aktivieren
        FontHelpTopic(id: "activate", title: "Aktivieren & Favoriten", icon: "checkmark.circle", blocks: [
            .text("Eine **aktive** Schrift steht in allen Programmen zur Verfügung (InDesign, Illustrator, Word …). Inaktive Schriften bleiben in deiner Bibliothek, belasten aber die Programme nicht."),
            .heading("So schaltest du Schriften ein und aus"),
            .bullets([
                "**Leertaste:** schaltet die gewählten Schriften um – am schnellsten.",
                "**Klick auf den Kreis** vorne in der Zeile oder **Doppelklick** auf einen Schnitt.",
                "Die Knöpfe **Aktivieren** / **Deaktivieren** oben links in der Werkzeugleiste.",
                "Menü *Schriften → Aktivieren* (**⌥⌘A**) bzw. *Deaktivieren* (**⌥⌘⌫**).",
                "Rechtsklick auf eine Schrift → *Aktivieren* / *Deaktivieren*.",
                "Ganze Sets und Set-Ordner per Rechtsklick in der Seitenleiste.",
            ]),
            .text("Systemschriften von macOS sind immer aktiv und lassen sich nicht abschalten."),
            .heading("Favoriten"),
            .text("Schriften, die du oft brauchst, markierst du als Favorit: Menü *Schriften → Favorit an/aus* (**⌥⌘F**) oder Rechtsklick → *Zu Favoriten*. Du findest sie in der Seitenleiste unter **Favoriten**."),
            .heading("Zuletzt aktiviert"),
            .text("Unter **Zuletzt aktiviert** in der Seitenleiste siehst du, welche Schriften du zuletzt eingeschaltet hast – praktisch, um nach einem Projekt wieder aufzuräumen."),
            .tip("Unter **Aktiv** in der Seitenleiste siehst du alle gerade aktiven Schriften. Alles auswählen (**⌘A**) und **⌥⌘⌫** – schon ist wieder Ordnung."),
        ]),

        // MARK: Sets
        FontHelpTopic(id: "sets", title: "Sets & Rechtsklick", icon: "folder", blocks: [
            .text("**Sets** sind deine Schriftsammlungen – z. B. pro Kunde oder Projekt. Eine Schrift kann in beliebig vielen Sets sein; die Dateien bleiben trotzdem nur einmal auf der Festplatte."),
            .heading("Sets anlegen und füllen"),
            .bullets([
                "Schriften auswählen und *Schriften → Neues Set aus Auswahl …* (**⇧⌘N**) – oder das **+** neben „Sets“ in der Seitenleiste.",
                "Weitere Schriften hinzufügen: Rechtsklick → *Zu Set hinzufügen* oder einfach auf das Set in der Seitenleiste ziehen.",
                "Aus einem Set entfernen: im Set Rechtsklick → *Aus diesem Set entfernen*.",
            ]),
            .heading("Set-Ordner"),
            .text("Set-Ordner fassen mehrere Sets zusammen. Mit dem Pfeil klappst du sie auf und zu; sie können auch weitere Ordner enthalten."),
            .heading("Intelligente Sets"),
            .text("Ein intelligentes Set füllt sich von selbst nach Regeln: Name enthält …, Klassifikation, Format, Hersteller, nur aktive oder nur variable Schriften. Anlegen über das **+** neben „Sets“ → *Neues intelligentes Set …*. Neue passende Schriften erscheinen automatisch darin."),
            .heading("Rechtsklick-Menüs"),
            .bullets([
                "**Auf eine Schrift:** Aktivieren/Deaktivieren, Favoriten, Zu Set hinzufügen, Klassifikation, Schriftmuster, Prüfen, Ähnliche finden, In OpenType umwandeln (bei Type 1), Im Finder zeigen, In den Papierkorb, PostScript-Namen kopieren.",
                "**Auf ein Set:** Set aktivieren/deaktivieren, Umbenennen, Schriftmuster drucken, Set löschen.",
                "**Auf einen Set-Ordner:** alle Schriften im Ordner aktivieren/deaktivieren, Umbenennen, Ordner mit allen Sets löschen.",
                "**Auf ein intelligentes Set:** Bearbeiten, Alle aktivieren, Löschen.",
                "**Auf einen Bibliotheksordner:** Im Finder zeigen, Aus Bibliothek entfernen.",
            ]),
            .tip("Ein Set zu löschen löscht keine Schriften – nur die Sammlung."),
        ]),

        // MARK: Klassifikation
        FontHelpTopic(id: "classify", title: "Klassifikation", icon: "square.grid.3x2", blocks: [
            .text("Spozfont ordnet deine Schriften nach Stil: **Serif**, **Serifenlos**, **Egyptienne**, **Schreibschrift**, **Fraktur**, **Dekorativ**, **Monospace** und **Symbol**. So findest du schnell „irgendwas Klassizistisches“ oder „eine schöne Schreibschrift“."),
            .heading("In der Seitenleiste"),
            .bullets([
                "Unter **Klassifikation** stehen alle Klassen. Klick zeigt alle passenden Schriften.",
                "**Serif** lässt sich aufklappen: darunter liegen **Renaissance-Antiqua**, **Barock-Antiqua** und **Klassizistische Antiqua** (Einteilung nach DIN 16518). Ein Klick auf „Serif“ zeigt alle Antiqua-Schriften zusammen.",
                "**Nicht klassifiziert** sammelt alles, was noch keine Klasse hat.",
            ]),
            .heading("Automatisch klassifizieren"),
            .steps([
                "In der Seitenleiste **Nicht klassifiziert** wählen.",
                "Oben erscheint ein Hinweis – auf **Automatisch klassifizieren** klicken.",
                "Spozfont ordnet die Familien nacheinander ein; der Fortschritt läuft mit.",
            ]),
            .text("Klassen, die du von Hand gesetzt hast, sind in der Spalte „Klasse“ mit **✎** markiert – alle anderen hat Spozfont automatisch eingeordnet. Willst du alles noch einmal neu einordnen lassen (z. B. nach einem Update), nimm *Schriften → Alle neu klassifizieren …*. Deine eigenen Einträge bleiben dabei erhalten."),
            .heading("Wie entscheidet die Automatik?"),
            .bullets([
                "**1. Liste bekannter Schriften:** Spozfont kennt Tausende Schriften mit ihrer Klasse (aus Wikipedia und Google Fonts). Steht der Name dort, wird er übernommen.",
                "**2. Name:** Eindeutige Wörter im Namen helfen, z. B. „Sans“, „Grotesk“, „Slab“, „Script“, „Fraktur“, „Mono“.",
                "**3. Schriftbild:** Sonst schaut Spozfont auf die Buchstaben selbst – hat das „I“ Serifen? Wie stark ist der Kontrast? Hängen die Buchstaben zusammen? Sind alle gleich breit?",
            ]),
            .note("Die Automatik ist eine Hilfe, kein Typograf. Gerade bei Display-Schriften oder ausgefallenen Namen liegt sie manchmal daneben."),
            .heading("Von Hand ändern"),
            .text("Rechtsklick auf eine Schrift → **Klassifikation** → gewünschte Klasse wählen. Das gilt für die ganze Familie. **Von Hand gesetzte Einträge haben immer Vorrang** – auch „Alle neu klassifizieren“ überschreibt sie nicht. Zurücknehmen: Rechtsklick → *Klassifikation → Von Hand gesetzte Klasse entfernen*."),
        ]),

        // MARK: Doppelte
        FontHelpTopic(id: "duplicates", title: "Doppelte Schriften", icon: "exclamationmark.2", blocks: [
            .heading("Was ist das Problem?"),
            .text("Liegt derselbe Schnitt (derselbe PostScript-Name) in mehreren Dateien vor, entscheidet macOS oder das Programm **zufällig**, welche Kopie benutzt wird. Dann läuft Text plötzlich anders, InDesign meldet „geänderte Schrift“ oder ein PDF enthält die falsche Version."),
            .heading("Aufräumen"),
            .steps([
                "In der Seitenleiste unter *Prüfen* **Doppelte Schriften** wählen (die Zahl zeigt, wie viele es gibt).",
                "Oben auf **Doppelte aufräumen …** klicken (oder Menü *Schriften → Doppelte Schriften …*).",
                "Im Aufräum-Fenster die Fälle durchsehen und entscheiden.",
            ]),
            .heading("Die Filter"),
            .bullets([
                "**Alle:** jeder Schnitt, der mehrfach vorkommt.",
                "**Nur Konflikte:** die Kopien unterscheiden sich wirklich (andere Version, anderes Format) – hier lohnt es sich, genau hinzusehen.",
                "**Identische:** Dateien, die Byte für Byte gleich sind. Dafür einmal *Inhalte vergleichen* klicken. Solche Kopien kannst du gefahrlos wegräumen.",
                "**Type 1 ersetzbar:** alte Type-1-Dateien, von denen es schon eine moderne OpenType-Fassung gibt.",
            ]),
            .heading("Welche Kopie wird empfohlen?"),
            .bullets([
                "**Systemschriften** von macOS und installierte Schriften gehen immer vor – sie sind ohnehin aktiv und lassen sich nicht entfernen.",
                "Danach das **modernste Format**: OpenType vor TrueType vor Type 1.",
                "Bei gleichem Format die **neueste Version**, danach das jüngste Änderungsdatum.",
            ]),
            .heading("Die Knöpfe"),
            .bullets([
                "**Aufräumen:** legt alle nicht empfohlenen Kopien in den Papierkorb.",
                "**Nur empfohlene aktiv lassen:** löscht nichts, schaltet aber die anderen Kopien ab.",
                "**Ist in Ordnung:** du behältst die Doppelten bewusst (z. B. weil eine Familie auf zwei Dateien verteilt ist). Der Fall zählt dann nicht mehr als doppelt. Unten im Fenster holst du solche Fälle wieder zurück.",
            ]),
            .tip("Alles, was Spozfont entfernt, landet **nur im Papierkorb**. Solange du ihn nicht leerst, kannst du alles zurückholen."),
        ]),

        // MARK: Umwandeln
        FontHelpTopic(id: "convert", title: "In OpenType umwandeln", icon: "clock.badge.exclamationmark", blocks: [
            .heading("Warum umwandeln?"),
            .text("Adobe-Programme (InDesign, Illustrator, Photoshop …) unterstützen alte **PostScript-Type-1-Schriften seit 2023 nicht mehr**. Sie tauchen dort nicht mehr auf, und alte Dokumente zeigen fehlende Schriften. Die Lösung: die Schriften in das moderne **OpenType**-Format (.otf) umwandeln."),
            .heading("Einmalig: FontForge installieren"),
            .text("Das Umwandeln übernimmt das kostenlose Programm **FontForge**. Es gehört nicht zu Spozfont und muss einmal installiert werden. Fehlt es, erklärt das Fenster *In OpenType umwandeln* Schritt für Schritt, was zu tun ist – mit Knöpfen zum Kopieren der Befehle."),
            .steps([
                "Falls noch nicht vorhanden: **Homebrew** installieren (Anleitung auf brew.sh). Homebrew ist ein Werkzeug, das Programme wie FontForge installiert.",
                "Im Programm **Terminal** eingeben: `brew install fontforge` und Return drücken.",
                "Im Umwandeln-Fenster **Nochmal prüfen** klicken.",
            ]),
            .heading("So geht's"),
            .steps([
                "In der Seitenleiste unter *Prüfen* **Veraltete Formate (Type 1)** wählen.",
                "Oben **Alle in OpenType umwandeln …** klicken – oder einzelne Schriften auswählen und **Auswahl umwandeln …**. Geht auch per Rechtsklick oder Menü *Schriften → In OpenType umwandeln …*.",
                "Im Fenster prüfen und **Schnitte umwandeln** klicken.",
            ]),
            .heading("Was passiert dabei?"),
            .bullets([
                "Die Buchstabenformen bleiben **exakt gleich**, das **Kerning wird übernommen**.",
                "Die neuen Dateien liegen in deinem Bibliotheksordner im Ordner **„Umgewandelt (OpenType)“** – in derselben Ordnerstruktur wie vorher.",
                "War die alte Schrift aktiv, wird die neue automatisch aktiviert.",
                "Das Häkchen **Alte Dateien danach in den Papierkorb legen** ist anfangs **aus**. Schaltest du es ein, wandern die alten Dateien nur dann in den Papierkorb, wenn alle Schnitte einer Datei geklappt haben.",
                "Schriften, die sich nicht umwandeln lassen (z. B. beschädigte Dateien), kannst du danach mit **Nicht umwandelbare in den Papierkorb …** wegräumen.",
            ]),
            .note("Manche Schriftlizenzen verbieten das Umwandeln. Bei gekauften Schriften im Zweifel die Lizenz prüfen – oder beim Hersteller nach einer OpenType-Fassung fragen."),
        ]),

        // MARK: Ähnliche
        FontHelpTopic(id: "similar", title: "Ähnliche Schrift finden", icon: "text.magnifyingglass", blocks: [
            .text("Du hast ein Foto, einen Screenshot oder ein PDF mit einer Schrift und willst wissen, was in deiner Sammlung ähnlich aussieht? Oder du suchst eine Alternative zu einer bestimmten Schrift?"),
            .heading("Nach einem Bild suchen"),
            .steps([
                "Menü *Schriften → Ähnliche Schrift finden …* (**⇧⌘F**) oder in der Seitenleiste unter *Prüfen* auf **Ähnliche Schrift finden …** klicken.",
                "Ein Bild hineinziehen, mit **Bild einfügen** aus der Zwischenablage holen oder mit **Bild wählen …** öffnen.",
                "Spozfont liest den Text im Bild und zeigt die ähnlichsten Schriften mit Prozentwert. **Zeigen** springt zur Schrift in der Liste.",
            ]),
            .heading("Ähnlich wie eine Schrift"),
            .text("Wähle eine Schrift und klick rechts in der Vorschau auf **Ähnliche finden** – oder Rechtsklick → *Ähnliche Schriften finden …*."),
            .heading("Tipps für gute Treffer"),
            .bullets([
                "Am besten eine **deutliche Zeile** Schrift, möglichst **groß und gerade**.",
                "Bild vorher zuschneiden, sodass nur die Schrift zu sehen ist.",
                "Dunkle Schrift auf hellem Grund klappt am besten.",
            ]),
            .text("Alles passiert auf deinem Mac – das Bild wird nirgendwohin geschickt. Die Treffer sind Vorschläge nach Aussehen, keine sichere Erkennung."),
        ]),

        // MARK: Dokumente
        FontHelpTopic(id: "documents", title: "Schriften aus Dokumenten", icon: "doc.text.magnifyingglass", blocks: [
            .text("Du bekommst eine InDesign-Datei und willst wissen, welche Schriften sie braucht? Spozfont findet sie und aktiviert sie auf Wunsch gleich."),
            .heading("So geht's"),
            .steps([
                "Oben auf **Dokument prüfen** klicken oder Menü *Ablage → Schriften aus Dokument …* (**⇧⌘D**).",
                "Dokument hineinziehen oder **Datei wählen …**. Es gehen auch mehrere Dateien oder ganze Ordner.",
                "Spozfont zeigt, welche Schriften vorhanden sind und welche fehlen.",
            ]),
            .text("Unterstützt werden **InDesign** (INDD, IDML), **Illustrator** (AI), **PDF** und **EPS**. Du kannst solche Dateien auch direkt ins Hauptfenster ziehen."),
            .heading("Was du dann tun kannst"),
            .bullets([
                "**Alle vorhandenen aktivieren** – fertig zum Arbeiten.",
                "**Als Set speichern …** – die Schriften des Projekts als eigenes Set.",
                "**Fehlende kopieren** – Liste der fehlenden Schriften in die Zwischenablage, z. B. für eine Mail an den Kunden.",
                "**Sammeln …** – alle Schriftdateien in einen Ordner kopieren (wie „Verpacken“ in InDesign).",
            ]),
            .tip("In PDFs eingebettete Schriften reichen zum Drucken, aber nicht zum Bearbeiten. Adobe-Programme erkennen neu aktivierte Schriften manchmal erst nach einem Neustart."),
            .heading("Mit Claude"),
            .text("KI-Assistenten wie Claude (zum Beispiel in Bertfinity) können Spozfont fragen, welche Schriften du hast, welche aktiv sind und welche ein Dokument braucht. Möchte Claude Schriften aktivieren oder deaktivieren, erscheint ein Fenster – erst wenn du dort bestätigst, passiert etwas. Claude verschiebt oder löscht dabei nie Schriftdateien."),
        ]),

        // MARK: FontExplorer
        FontHelpTopic(id: "fontexplorer", title: "FontExplorer übernehmen", icon: "arrow.down.doc", blocks: [
            .text("Kommst du von FontExplorer X Pro, kannst du deine bisherige Ordnung mitnehmen. Beide Befehle findest du im Menü **Ablage** (sie sind nur verfügbar, wenn FontExplorer-Daten auf deinem Mac liegen)."),
            .heading("Aktive Schriften übernehmen"),
            .text("*Ablage → Aktive Schriften aus FontExplorer übernehmen …* aktiviert in Spozfont genau die Schriften, die in FontExplorer aktiv waren."),
            .heading("Sets und Ordner übernehmen"),
            .text("*Ablage → Sets und Ordner aus FontExplorer übernehmen …* zeigt deine FontExplorer-Sets. Wähle die gewünschten Ordner aus und klick **Übernehmen**. Sie erscheinen in Spozfont unter „Sets“ – mit allen Unterordnern, wie gewohnt."),
            .tip("Füge zuerst deinen Schriftordner zur Bibliothek hinzu. Spozfont verknüpft die Sets mit den Schriften aus deiner Bibliothek."),
            .text("FontExplorer X ist eine Marke von Monotype. Spozfont ist ein unabhängiges Projekt und steht in keiner Verbindung zu Monotype. Spozfont liest die FontExplorer-Daten nur und verändert sie nicht."),
        ]),

        // MARK: Werkzeuge
        FontHelpTopic(id: "tools", title: "Prüfen, Schriftmuster & Caches", icon: "wrench.and.screwdriver", blocks: [
            .heading("Schriften prüfen"),
            .text("*Schriften → Schriften prüfen …* untersucht deine Schriftdateien auf Fehler (beschädigte Dateien, fehlende Teile). Ist nichts ausgewählt, wird die ganze Bibliothek geprüft. Mit **Fehlerhafte deaktivieren** schaltest du problematische Schriften auf einen Schlag ab."),
            .tip("Beschädigte Schriften können Programme zum Absturz bringen. Eine Prüfung lohnt sich vor allem bei alten Sammlungen."),
            .heading("Schriftmuster drucken / PDF"),
            .text("*Schriften → Schriftmuster drucken / PDF …* (**⌘P**) erstellt ein Muster der gewählten Schriften – auch per Rechtsklick auf ein Set. Wähle das Layout **Katalog**, **Schriftmuster** oder **Zeichensatz**, gib einen Mustertext ein und dann **Drucken …** oder **Als PDF sichern …**. Ideal, um Kunden Schriften zur Auswahl zu schicken."),
            .heading("Schrift-Caches bereinigen"),
            .text("macOS und Adobe-Programme merken sich Schriften in eigenen Zwischenspeichern. Sind diese beschädigt, erscheinen Schriften doppelt, falsch oder gar nicht. *Schriften → Schrift-Caches bereinigen …* löscht sie:"),
            .bullets([
                "**Benutzer-Schriftcaches** – nur für dich, ohne Passwort.",
                "**System-Schriftcaches** – für alle Benutzer, fragt nach dem Administrator-Passwort.",
                "**Adobe-Schriftcaches** – die Listen „AdobeFnt*.lst“ von InDesign & Co. Adobe-Programme müssen dafür geschlossen sein.",
            ]),
            .note("Vorher alle Programme beenden und danach ab- und wieder anmelden (oder neu starten). Deine Schriftdateien bleiben unangetastet."),
        ]),

        // MARK: Tastenkürzel
        FontHelpTopic(id: "shortcuts", title: "Tastenkürzel", icon: "keyboard", blocks: [
            .heading("Schriften"),
            .shortcuts([
                FontHelpShortcut(keys: "Leertaste", action: "Gewählte Schriften aktivieren/deaktivieren"),
                FontHelpShortcut(keys: "Doppelklick", action: "Schnitt umschalten bzw. Familie auf-/zuklappen"),
                FontHelpShortcut(keys: "⌥⌘A", action: "Aktivieren"),
                FontHelpShortcut(keys: "⌥⌘⌫", action: "Deaktivieren"),
                FontHelpShortcut(keys: "⌥⌘F", action: "Favorit an/aus"),
                FontHelpShortcut(keys: "⇧⌘N", action: "Neues Set aus Auswahl"),
                FontHelpShortcut(keys: "⇧⌘F", action: "Ähnliche Schrift finden"),
                FontHelpShortcut(keys: "⌘P", action: "Schriftmuster drucken / PDF"),
                FontHelpShortcut(keys: "⌘A", action: "Alle Schriften in der Liste auswählen"),
                FontHelpShortcut(keys: "⌘-Klick", action: "Mehrere einzeln auswählen"),
                FontHelpShortcut(keys: "⇧-Klick", action: "Bereich auswählen"),
            ]),
            .heading("Bibliothek"),
            .shortcuts([
                FontHelpShortcut(keys: "⌘O", action: "Ordner zur Bibliothek hinzufügen"),
                FontHelpShortcut(keys: "⇧⌘D", action: "Schriften aus Dokument"),
                FontHelpShortcut(keys: "⌘R", action: "Bibliothek neu einlesen"),
            ]),
            .heading("Allgemein"),
            .shortcuts([
                FontHelpShortcut(keys: "⌘,", action: "Einstellungen"),
                FontHelpShortcut(keys: "⌘?", action: "Diese Hilfe"),
                FontHelpShortcut(keys: "⌘Q", action: "Spozfont beenden (mit Rückfrage)"),
            ]),
        ]),

        // MARK: FAQ
        FontHelpTopic(id: "faq", title: "Häufige Fragen", icon: "questionmark.bubble", blocks: [
            .heading("Wie bekomme ich neue Versionen?"),
            .text("Spozfont sieht einmal am Tag auf GitHub nach, ob es eine neue Version gibt, und fragt dich dann. Mit **Jetzt aktualisieren** lädt es die neue Version, prüft die Signatur, legt die alte App in den Papierkorb und startet neu. Von Hand: Menü *Spozfont → Nach Updates suchen …*. Abschalten in den *Einstellungen* (⌘,)."),
            .heading("Ich habe eine Schrift aktiviert, aber InDesign zeigt sie nicht."),
            .text("Viele Programme – besonders Adobe – lesen die Schriftliste nur beim Start. **Programm beenden und neu öffnen**, dann ist sie da. Hilft das nicht: Ist es eine alte Type-1-Schrift? Dann zuerst in OpenType umwandeln. Notfalls die Schrift-Caches bereinigen."),
            .heading("Warum kann ich manche Schriften nicht löschen oder deaktivieren?"),
            .text("Das sind **Systemschriften** von macOS (unter „System & installiert“). macOS braucht sie selbst und schützt sie. Spozfont lässt sie deshalb in Ruhe – sie sind immer aktiv."),
            .heading("Warum bleiben nach dem Aufräumen noch Doppelte übrig?"),
            .text("Manche Doppelte sind gewollt oder lassen sich nicht entfernen: Systemschriften, Fälle, die du mit **Ist in Ordnung** markiert hast, oder Familien, deren Schnitte auf mehrere Dateien verteilt sind. Spozfont räumt lieber zu wenig als zu viel auf."),
            .heading("Ich habe aus Versehen etwas gelöscht."),
            .text("Kein Problem: Spozfont legt alles nur in den **Papierkorb**. Öffne den Papierkorb im Dock, wähle die Dateien aus und nimm *Ablage → Zurücklegen*. Spozfont bemerkt die zurückgelegten Schriften von selbst."),
            .heading("Muss Spozfont laufen, damit meine Schriften aktiv sind?"),
            .text("Nein. Aktivierte Schriften bleiben aktiv, auch wenn Spozfont beendet ist. Laufen sollte es trotzdem, damit es neue Schriften und Änderungen sofort mitbekommt."),
            .heading("Verändert Spozfont meine Schriftdateien?"),
            .text("Nein. Spozfont liest deine Dateien nur. Ausnahmen sind nur Dinge, die du ausdrücklich startest: Umwandeln (legt **neue** Dateien an) und In-den-Papierkorb-Legen."),
            .heading("Die Klassifikation stimmt nicht."),
            .text("Rechtsklick auf die Schrift → **Klassifikation** → richtige Klasse wählen. Deine Wahl hat immer Vorrang vor der Automatik."),
            .heading("Eine Schrift wird in der Liste nicht angezeigt."),
            .text("Prüfe, ob ihr Ordner zur Bibliothek gehört (Seitenleiste → „Ordner“), ob das Suchfeld leer ist und ob du in der Seitenleiste „Alle Schriften“ gewählt hast. Dann *Ablage → Bibliothek neu einlesen* (**⌘R**)."),
        ]),
    ]
}
