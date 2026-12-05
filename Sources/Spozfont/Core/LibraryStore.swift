import SwiftUI
import CoreText

/// Was in der Seitenleiste gewählt ist.
enum Source: Hashable {
    case all, library, active, inactive, system, favorites, recent
    case set(UUID), setFolder(UUID), smart(UUID), folder(String)
    case classification(FontClass), format(FontFormat)
    case duplicates, legacy, variable
}

enum SortKey: String, CaseIterable {
    case name, styles, classification, format, foundry, version
}

/// Dialoge/Werkzeuge, die als Sheet erscheinen.
enum ActiveSheet: Identifiable, Equatable {
    case documentFonts(URL?)
    case duplicates
    case validation([FontFace])
    case specimen([FontFace])
    case smartSet(SmartSet)
    case cacheCleanup
    case fontExplorerSets
    case convert([FontFace])
    case similar(FontFace?)
    case update
    var id: String {
        switch self {
        case .documentFonts: "doc"
        case .duplicates: "dups"
        case .validation: "validate"
        case .specimen: "specimen"
        case .smartSet(let s): "smart-\(s.id)"
        case .cacheCleanup: "cache"
        case .fontExplorerSets: "fex-sets"
        case .convert: "convert"
        case .similar: "similar"
        case .update: "update"
        }
    }
}

/// Zentraler Zustand der Bibliothek. Views lesen ihn per @Environment(LibraryStore.self).
@MainActor @Observable
final class LibraryStore {
    // MARK: Gespeicherte Daten
    var folders: [String] = [] { didSet { save() } }
    var sets: [FontSet] = [] { didSet { save(); if case .set = source { refilter() } } }
    var setFolders: [SetFolder] = [] { didSet { save(); if case .setFolder = source { refilter() } } }
    var smartSets: [SmartSet] = [] { didSet { save(); if case .smart = source { refilter() } } }
    /// Klassifikation: von Hand gesetzt (hat immer Vorrang) bzw. automatisch erkannt – je Familie.
    var classManual: [String: FontClass] = [:] { didSet { save(); applyClassOverrides() } }
    var classAuto: [String: FontClass] = [:] { didSet { save(); applyClassOverrides() } }
    /// Schnitte wie eingelesen (ohne Klassen-Korrekturen).
    private var rawFaces: [FontFace] = []

    /// Doppelte, die bewusst bleiben (z. B. Familie auf zwei Dateien verteilt) – zählen nicht mehr als doppelt.
    var ignoredDuplicates: Set<String> = [] { didSet { save(); updateDuplicates(); if source == .duplicates { refilter() } } }
    var favorites: Set<String> = [] { didSet { save(); if source == .favorites { refilter() } } }
    var recentlyActivated: [String] = []   // Face-IDs, neueste zuerst
    var showSystemFonts = true { didSet { if !loading { save(); rescan() } } }

    // MARK: Laufzeit
    private(set) var faces: [FontFace] = []
    private(set) var facesByID: [String: FontFace] = [:]
    private(set) var activePaths: Set<String> = [] { didSet { updateActiveCount() } }
    /// Zahl der aktiven Schnitte (für die Seitenleiste) – nur bei Änderungen neu gezählt.
    private(set) var activeCount = 0
    /// Zahlen für „Veraltete Formate“ und „Doppelte Schriften“ – einmal pro Einlesen gezählt.
    private(set) var legacyCount = 0
    /// Inhalts-Prüfsummen (Pfad → Hash von Datei + Begleitdateien) für „identische Kopien“. Leer = noch nicht verglichen.
    var contentHashes: [String: String] = [:]
    private(set) var duplicateCount = 0
    private func updateActiveCount() {
        let n = faces.reduce(0) { $0 + (isActive($1) ? 1 : 0) }
        if n != activeCount { activeCount = n }
    }
    private(set) var duplicatePostScriptNames: Set<String> = []
    private(set) var visibleFamilies: [FontFamily] = []
    private(set) var visibleFaceCount = 0
    private(set) var isScanning = false
    private(set) var scanProgress: (done: Int, total: Int) = (0, 0)
    private var index: [String: FontScanner.IndexEntry] = [:]

    var source: Source = .all { didSet { if source != oldValue { refilter() } } }
    /// Suche: wartet kurz, bis das Tippen pausiert, damit nicht bei jedem Buchstaben 33.000 Schnitte gefiltert werden.
    var searchText = "" { didSet { if searchText != oldValue { scheduleSearch() } } }
    private var searchTask: Task<Void, Never>?
    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.refilter()
        }
    }
    var sortKey: SortKey = .name { didSet { refilter() } }
    var sortAscending = true { didSet { refilter() } }

    /// Auswahl in der Liste: Familien-IDs ("fam:Name") oder Schnitt-IDs.
    /// Nach dem nächsten Auswählen zur Auswahl scrollen (z. B. „Zeigen“ in der Ähnlichkeitssuche).
    var revealSelection = false
    var selection: Set<String> = [] { didSet { if selection != oldValue { updateSelectedFaces() } } }

    // Vorschau
    var previewText = "" { didSet { UserDefaults.standard.set(previewText, forKey: "previewText") } }
    var listPreviewSize: Double = 22 { didSet { UserDefaults.standard.set(listPreviewSize, forKey: "listPreviewSize") } }
    var detailPreviewSize: Double = 64

    var sheet: ActiveSheet?
    var statusMessage = ""
    var alertMessage: String?

    static let systemRoots = ["/System/Library/Fonts", "/Library/Fonts", NSHomeDirectory() + "/Library/Fonts"]

    init() {
        let d = UserDefaults.standard
        previewText = d.string(forKey: "previewText") ?? ""
        if d.object(forKey: "listPreviewSize") != nil { listPreviewSize = d.double(forKey: "listPreviewSize") }
        loadLibrary()
        if needsSaveAfterLoad { save() }
        // Index im Hintergrund laden → sofort anzeigen, dann mit der Platte abgleichen
        isScanning = true
        let roots = self.roots
        // Schwere Arbeit im Hintergrund, Zustand nur auf dem MainActor ändern (der Task erbt ihn von init).
        Task { [weak self] in
            let (idx, c) = await Task.detached(priority: .userInitiated) {
                let idx = FontScanner.loadIndex().filter { path, _ in roots.contains { path == $0 || path.hasPrefix($0 + "/") } }
                return (idx, FontScanner.consolidate(idx))
            }.value
            guard let self else { return }
            self.index = idx
            self.setFaces(c.faces, companions: c.companions)
            self.isScanning = false
            self.rescan()
        }
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kCTFontManagerRegisteredFontsChangedNotification as String), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleActiveCheck() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    var roots: [String] { folders + (showSystemFonts ? Self.systemRoots : []) }

    // MARK: Scannen

    /// Wurde während eines laufenden Scans ein neuer angefordert (z. B. Ordner hinzugefügt)?
    private var rescanPending = false
    /// Wartende auf das Ende des Einlesens (siehe rescanAndWait).
    private var scanWaiters: [CheckedContinuation<Void, Never>] = []

    /// Liest neu ein und kehrt erst zurück, wenn alles (auch nachgeholte Scans) fertig ist.
    func rescanAndWait() async {
        await withCheckedContinuation { cont in
            scanWaiters.append(cont)
            rescan()
        }
    }

    func rescan() {
        guard !isScanning else { rescanPending = true; return }
        rescanPending = false
        isScanning = true
        let roots = self.roots, idx = index
        // Fortschritt kommt aus dem Hintergrund und wird auf dem MainActor übernommen.
        // Der Store lebt so lange wie die App; eine starke Referenz ist hier unbedenklich.
        let report: @Sendable (Int, Int) -> Void = { done, total in
            Task { @MainActor in if self.isScanning { self.scanProgress = (done, total) } }
        }
        Task { [weak self] in
            let (result, c) = await Task.detached(priority: .userInitiated) {
                let result = await FontScanner.scan(roots: roots, index: idx, progress: report)
                FontScanner.saveIndex(result.index)
                return (result, FontScanner.consolidate(result.index))
            }.value
            guard let self else { return }
            self.index = result.index
            self.setFaces(c.faces, companions: c.companions)
            self.isScanning = false
            self.scanProgress = (0, 0)
            // Testhilfe: SPOZFONT_TEST_SELECT="Familie" wählt nach dem Einlesen eine Familie aus
            if let fam = ProcessInfo.processInfo.environment["SPOZFONT_TEST_SELECT"] {
                self.selection = Set(fam.split(separator: ",").map { Self.familyRowID(String($0)) })
            }
            if ProcessInfo.processInfo.environment["SPOZFONT_TEST_SHEET"] == "duplicates" { self.sheet = .duplicates }
            if ProcessInfo.processInfo.environment["SPOZFONT_TEST_SHEET"] == "fexsets" { self.sheet = .fontExplorerSets }
            if ProcessInfo.processInfo.environment["SPOZFONT_TEST_SHEET"] == "convert" { self.sheet = .convert(self.selectedFaces) }
            if ProcessInfo.processInfo.environment["SPOZFONT_TEST_SOURCE"] == "legacy" { self.source = .legacy }
            if ProcessInfo.processInfo.environment["SPOZFONT_TEST_SHEET"] == "convertlegacy" { self.sheet = .convert(self.visibleFamilies.flatMap(\.faces)) }
            if ProcessInfo.processInfo.environment["SPOZFONT_TEST_SHEET"] == "similar" { self.sheet = .similar(self.selectedFaces.first) }
            self.checkActiveStates()
            if self.rescanPending {
                self.rescan()   // Wunsch von unterwegs nachholen (neue Ordner usw.)
            } else {
                let waiters = self.scanWaiters
                self.scanWaiters = []
                waiters.forEach { $0.resume() }
            }
        }
    }

    /// Begleitdateien (PostScript-Druckerdateien) je Koffer-Pfad – werden mit aktiviert.
    private(set) var companions: [String: [String]] = [:]

    /// Vorbereiteter Suchtext je Schnitt (klein, ohne Akzente) – einmal pro Einlesen statt bei jeder Suche.
    private var searchKeys: [String: String] = [:]
    /// Formate, die in der Bibliothek vorkommen (für die Seitenleiste).
    private(set) var availableFormats: [FontFormat] = []

    nonisolated static func searchFold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private func setFaces(_ list: [FontFace], companions: [String: [String]]) {
        self.companions = companions
        // Interne Apple-Schriften (".SF NS", ".LastResort" …) gehören nicht in die Liste
        let list = list.filter { !$0.family.hasPrefix(".") && !$0.postScriptName.hasPrefix(".") && $0.family != "LastResort" }
        rawFaces = list
        faces = Self.applying(classManual, classAuto, to: list)
        updateActiveCount()
        facesByID = Dictionary(faces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })   // mit Klassen-Korrekturen
        contentHashes = [:]   // Bestand neu eingelesen – alte Prüfsummen könnten nicht mehr stimmen
        searchKeys = Dictionary(list.map { f in
            (f.id, Self.searchFold([f.family, f.postScriptName, f.foundry, f.designer].joined(separator: "\u{1}")))
        }, uniquingKeysWith: { a, _ in a })
        let formats = Set(list.map(\.format))
        availableFormats = FontFormat.allCases.filter { formats.contains($0) }
        var count: [String: Set<String>] = [:]
        for f in list { count[f.postScriptName, default: []].insert(f.path) }
        allDuplicateNames = Set(count.filter { $0.value.count > 1 }.keys)
        legacyCount = list.reduce(0) { $0 + ($1.format.isLegacy && $1.location == .library ? 1 : 0) }
        updateDuplicates()
        refilter()
    }

    // MARK: Klassifikation

    private static func applying(_ manual: [String: FontClass], _ auto: [String: FontClass], to list: [FontFace]) -> [FontFace] {
        guard !manual.isEmpty || !auto.isEmpty else { return list }
        return list.map { f in
            guard let c = manual[f.family] ?? auto[f.family], c != f.classification else { return f }
            var g = f
            g.classification = c
            return g
        }
    }

    private func applyClassOverrides() {
        guard !loading, !rawFaces.isEmpty else { return }
        faces = Self.applying(classManual, classAuto, to: rawFaces)
        facesByID = Dictionary(faces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        refilter()
    }

    /// „Alle neu klassifizieren“ mit Rückfrage; Fortschritt in der Statuszeile.
    private var reclassifying = false

    func reclassifyAllAsk() {
        guard !reclassifying else { statusMessage = "Die Klassifizierung läuft schon …"; return }
        let alert = NSAlert()
        alert.messageText = "Alle Schriften neu klassifizieren?"
        alert.informativeText = "Spozfont ordnet alle Familien anhand des Schriftbilds neu ein – auch die, die schon eine Klasse aus der Schriftdatei haben (diese Angaben sind oft falsch). Von Hand gesetzte Klassen bleiben unverändert.\n\nVon Hand gesetzte Klassen sind in der Liste mit ✎ markiert."
        alert.addButton(withTitle: "Neu klassifizieren")
        alert.addButton(withTitle: "Abbrechen")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        reclassifying = true
        Task {
            defer { reclassifying = false }
            let n = await autoClassify(all: true) { [weak self] done, total in
                Task { @MainActor in self?.statusMessage = "Klassifiziere: \(done) von \(total) Familien …" }
            }
            statusMessage = "\(n) Familien neu klassifiziert."
        }
    }

    /// Wurde die Klasse dieser Familie automatisch gesetzt (und nicht von Hand)?
    func isAutoClassified(_ family: String) -> Bool { classManual[family] == nil && classAuto[family] != nil }

    /// Klasse von Hand setzen; `nil` = Handeintrag entfernen (zurück zur automatischen/ursprünglichen).
    func setClass(_ c: FontClass?, families: Set<String>) {
        var m = classManual
        for f in families { m[f] = c }
        classManual = m
    }

    /// Familien mit mindestens einem Schnitt ohne Klasse (ohne Handeintrag). Gemischte Familien gehören dazu –
    /// die erkannte Klasse gilt dann einheitlich für die ganze Familie.
    var unclassifiedFamilies: [String] {
        Array(Set(rawFaces.filter { $0.classification == .unknown }.map(\.family)).filter { classManual[$0] == nil })
    }

    /// Automatisch klassifizieren. `all`: auch Familien, die schon eine (oft falsche) Klasse aus der Datei haben.
    /// Von Hand gesetzte Klassen bleiben immer unangetastet.
    @discardableResult
    func autoClassify(all: Bool = false, progress: @escaping @Sendable (Int, Int) -> Void) async -> Int {
        let todo = all
            ? Array(Set(rawFaces.map(\.family)).filter { classManual[$0] == nil && !$0.hasPrefix(".") })
            : unclassifiedFamilies.filter { classAuto[$0] == nil }
        guard !todo.isEmpty else { return 0 }
        let result = await AutoClassifier.classify(families: todo, faces: rawFaces, progress: progress)
        var a = classAuto
        a.merge(result) { _, new in new }
        classAuto = a
        return result.count
    }

    /// Alle doppelten PostScript-Namen, auch die als „in Ordnung“ markierten.
    private var allDuplicateNames: Set<String> = []

    /// Doppelte ohne die bewusst behaltenen neu zählen.
    private func updateDuplicates() {
        duplicatePostScriptNames = allDuplicateNames.subtracting(ignoredDuplicates)
        duplicateCount = faces.reduce(0) { $0 + (duplicatePostScriptNames.contains($1.postScriptName) ? 1 : 0) }
    }

    /// Wie viele bewusst behaltene Doppelte es gerade gibt.
    var ignoredDuplicateCount: Int { allDuplicateNames.intersection(ignoredDuplicates).count }

    private var activeCheckPending = false
    private var lostActivationPrompted = false
    private func scheduleActiveCheck() {
        guard !activeCheckPending else { return }
        activeCheckPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.activeCheckPending = false
            self?.checkActiveStates()
        }
    }

    /// Aktivierungsstatus aller Bibliotheksdateien bei CoreText nachfragen (im Hintergrund).
    func checkActiveStates() {
        let paths = Array(Set(faces.filter { $0.location == .library }.map(\.path)))
        Task { [weak self] in
            let active = await Task.detached(priority: .utility) {
                Set(paths.filter { FontActivation.isActive(path: $0) })
            }.value
            guard let self, active != self.activePaths else { return }
            // Hat macOS viele Aktivierungen verloren (z. B. nach dem Löschen der Schriftcaches)? Dann nicht still
            // vergessen, sondern anbieten, sie wiederherzustellen.
            let existing = Set(paths)
            let lost = self.activePaths.subtracting(active).filter { existing.contains($0) }
            if lost.count >= 10 && !self.lostActivationPrompted {
                self.lostActivationPrompted = true
                let alert = NSAlert()
                alert.messageText = "\(lost.count) Schriften sind nicht mehr aktiv"
                alert.informativeText = "macOS hat Aktivierungen verloren – zum Beispiel nach dem Bereinigen der Schriftcaches. Sollen diese Schriften wieder aktiviert werden?"
                alert.addButton(withTitle: "Wieder aktivieren")
                alert.addButton(withTitle: "Nein, inaktiv lassen")
                if alert.runModal() == .alertFirstButtonReturn {
                    let lostList = Array(lost)
                    _ = await FontActivation.activate(paths: lostList + lostList.flatMap { self.companions[$0] ?? [] })
                    self.checkActiveStates()
                    return
                }
            }
            self.activePaths = active
            self.save()
            if [.active, .inactive].contains(self.source) { self.refilter() }
        }
    }

    // MARK: Filtern & Gruppieren

    func refilter() {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        var list: [FontFace]
        switch source {
        case .all: list = faces
        case .library: list = faces.filter { $0.location == .library }
        case .active: list = faces.filter { isActive($0) }
        case .inactive: list = faces.filter { !isActive($0) }
        case .system: list = faces.filter { $0.location != .library }
        case .favorites: list = faces.filter { favorites.contains($0.id) }
        case .recent: list = recentlyActivated.compactMap { facesByID[$0] }
        case .set(let id): list = members(of: sets.first { $0.id == id })
        case .setFolder(let id): list = faces(inFolder: id)
        case .smart(let id):
            let s = smartSets.first { $0.id == id }
            list = s.map { s in faces.filter { s.matches($0, isActive: isActive($0)) } } ?? []
        case .folder(let p): list = faces.filter { $0.path.hasPrefix(p + "/") || $0.path == p }
        case .classification(let c): list = faces.filter { $0.classification.belongs(to: c) }
        case .format(let f): list = faces.filter { $0.format == f }
        case .duplicates: list = faces.filter { duplicatePostScriptNames.contains($0.postScriptName) }
        case .legacy: list = faces.filter { $0.format.isLegacy && $0.location == .library }   // Systemschriften lassen sich nicht ändern
        case .variable: list = faces.filter(\.isVariable)
        }
        if !q.isEmpty {
            let needle = Self.searchFold(q)
            list = list.filter { searchKeys[$0.id]?.contains(needle) ?? false }
        }
        var groups = Dictionary(grouping: list, by: \.family).map { name, faces in
            FontFamily(name: name, faces: faces.sorted { $0.styleSortKey < $1.styleSortKey })
        }
        let asc = sortAscending
        func cmp(_ a: String, _ b: String) -> Bool {
            let r = a.localizedStandardCompare(b)
            return asc ? r == .orderedAscending : r == .orderedDescending
        }
        switch sortKey {
        case .name: groups.sort { cmp($0.name, $1.name) }
        case .styles: groups.sort { $0.faces.count == $1.faces.count ? $0.name < $1.name : (asc ? $0.faces.count < $1.faces.count : $0.faces.count > $1.faces.count) }
        case .classification:
            // Reihenfolge wie in der Seitenleiste (Antiqua-Gruppen direkt bei „Serif“)
            func rank(_ c: FontClass) -> Int { FontClass.allCases.firstIndex(of: c) ?? 0 }
            groups.sort { $0.classification == $1.classification ? $0.name < $1.name
                : (asc ? rank($0.classification) < rank($1.classification) : rank($0.classification) > rank($1.classification)) }
        case .format: groups.sort { $0.formatLabel == $1.formatLabel ? $0.name < $1.name : cmp($0.formatLabel, $1.formatLabel) }
        case .foundry: groups.sort { $0.foundry == $1.foundry ? $0.name < $1.name : cmp($0.foundry, $1.foundry) }
        case .version: groups.sort { $0.version == $1.version ? $0.name < $1.name : cmp($0.version, $1.version) }
        }
        visibleFamilies = groups
        visibleFaceCount = list.count
        updateSelectedFaces()
    }

    func members(of set: FontSet?) -> [FontFace] {
        guard let set else { return [] }
        var result = set.faceIDs.compactMap { facesByID[$0] }
        if result.count < set.faceIDs.count {   // Dateien verschoben? per PostScript-Name nachsuchen
            let found = Set(result.map(\.postScriptName))
            let missing = Set(set.postScriptNames).subtracting(found)
            // Pro fehlendem Namen nur die beste Kopie – sonst würden alle Doppelten mit aktiviert
            let byName = Dictionary(grouping: faces.filter { missing.contains($0.postScriptName) }, by: \.postScriptName)
            result += byName.values.compactMap { $0.sorted { ToolsSupport.isPreferred($0, over: $1) }.first }
        }
        return result
    }

    // MARK: Set-Ordner

    func childFolders(of parent: UUID?) -> [SetFolder] {
        setFolders.filter { $0.parentID == parent }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func childSets(of parent: UUID?) -> [FontSet] {
        let list = sets.filter { $0.parentID == parent }
        // oberste Ebene: eigene Reihenfolge behalten; in Ordnern alphabetisch wie in FontExplorer
        return parent == nil ? list : list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Alle Ordner-IDs unterhalb (inklusive) eines Ordners.
    func folderTree(_ id: UUID) -> Set<UUID> {
        var result: Set<UUID> = [id], queue = [id]
        while let next = queue.popLast() {
            for f in setFolders where f.parentID == next && result.insert(f.id).inserted { queue.append(f.id) }
        }
        return result
    }

    /// Alle Sets in einem Ordner und seinen Unterordnern.
    func sets(inFolder id: UUID) -> [FontSet] {
        let tree = folderTree(id)
        return sets.filter { $0.parentID.map(tree.contains) ?? false }
    }

    func faces(inFolder id: UUID) -> [FontFace] {
        var seen = Set<String>()
        return sets(inFolder: id).flatMap { members(of: $0) }.filter { seen.insert($0.id).inserted }
    }

    /// Löscht einen Ordner samt Unterordnern und Sets (die Schriftdateien bleiben unberührt).
    func deleteSetFolder(_ id: UUID) {
        let tree = folderTree(id)
        if case .setFolder(let s) = source, tree.contains(s) { source = .all }
        if case .set(let s) = source, let set = sets.first(where: { $0.id == s }), let p = set.parentID, tree.contains(p) { source = .all }
        sets.removeAll { $0.parentID.map(tree.contains) ?? false }
        setFolders.removeAll { tree.contains($0.id) }
    }

    // MARK: Auswahl

    static func familyRowID(_ name: String) -> String { "fam:" + name }

    /// Alle gewählten Schnitte (gewählte Familie → alle ihre sichtbaren Schnitte).
    /// Wird nur bei Änderung von Auswahl oder Liste neu berechnet, nicht bei jedem Lesen.
    private(set) var selectedFaces: [FontFace] = []

    private func updateSelectedFaces() {
        guard !selection.isEmpty else { if !selectedFaces.isEmpty { selectedFaces = [] }; return }
        var result: [FontFace] = []
        var seen = Set<String>()
        for fam in visibleFamilies {
            let famSelected = selection.contains(Self.familyRowID(fam.name))
            for f in fam.faces where famSelected || selection.contains(f.id) {
                if seen.insert(f.id).inserted { result.append(f) }
            }
        }
        if result.map(\.id) != selectedFaces.map(\.id) { selectedFaces = result }
    }

    var selectedFamilies: [FontFamily] {
        let ids = Set(selectedFaces.map(\.family))
        return visibleFamilies.filter { ids.contains($0.name) }
    }

    // MARK: Aktivieren

    func isActive(_ face: FontFace) -> Bool { face.location != .library || activePaths.contains(face.path) }

    func setActive(_ faces: [FontFace], _ on: Bool) {
        let lib = faces.filter { $0.location == .library }
        if lib.isEmpty {
            if !faces.isEmpty { statusMessage = "Systemschriften sind immer aktiv." }
            return
        }
        let paths = Array(Set(lib.map(\.path)))
        // Schutz gegen Versehen (⌘A + Leertaste): große Mengen nur nach Rückfrage aktivieren
        let newlyOn = on ? lib.filter { !isActive($0) } : []
        if on && Set(newlyOn.map(\.path)).count > 100 && !ToolsSupport.confirm(
            "\(newlyOn.count) Schnitte aktivieren?",
            "Sehr viele aktive Schriften machen Schriftmenüs lang und Programme langsamer.",
            ok: "Aktivieren", destructive: false) { return }
        let allPaths = Array(Set(paths + paths.flatMap { companions[$0] ?? [] }))
        Task {
            let errors = on ? await FontActivation.activate(paths: allPaths) : await FontActivation.deactivate(paths: allPaths)
            if on {
                activePaths.formUnion(paths)
                let ids = lib.map(\.id)
                recentlyActivated = Array((ids + recentlyActivated.filter { !ids.contains($0) }).prefix(500))
            } else {
                activePaths.subtract(paths)
            }
            save()
            if [.active, .inactive, .recent].contains(source) { refilter() }
            let fams = Set(lib.map(\.family)).count
            statusMessage = "\(lib.count) Schnitt\(lib.count == 1 ? "" : "e") aus \(fams) Famili\(fams == 1 ? "e" : "en") \(on ? "aktiviert" : "deaktiviert")."
            if !errors.isEmpty {
                alertMessage = "Einige Schriften konnten nicht \(on ? "aktiviert" : "deaktiviert") werden:\n\n" + errors.prefix(12).joined(separator: "\n")
            }
            checkActiveStates()
        }
    }

    /// Umschalten: sind alle aktiv → deaktivieren, sonst aktivieren.
    func toggleActive(_ faces: [FontFace]) {
        let lib = faces.filter { $0.location == .library }
        setActive(faces, !lib.allSatisfy { isActive($0) })
    }

    // MARK: Ordner & Sets

    func addFolders(_ urls: [URL]) {
        let new = urls.map { $0.standardizedFileURL.path }.filter { p in !folders.contains(p) }
        guard !new.isEmpty else { return }
        folders += new
        rescan()
    }

    func removeFolder(_ path: String) {
        let affected = faces.filter { $0.path.hasPrefix(path + "/") || $0.path == path }
        setActive(affected, false)
        folders.removeAll { $0 == path }
        if source == .folder(path) { source = .all }
        rescan()
    }

    func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Zur Bibliothek hinzufügen"
        panel.message = "Ordner oder Schriftdateien wählen – sie bleiben an ihrem Ort."
        if panel.runModal() == .OK { addFolders(panel.urls) }
    }

    @discardableResult
    func createSet(name: String, faces: [FontFace]) -> FontSet {
        let set = FontSet(name: name, faceIDs: faces.map(\.id), postScriptNames: faces.map(\.postScriptName))
        sets.append(set)
        return set
    }

    func add(_ faces: [FontFace], toSet id: UUID) {
        guard let i = sets.firstIndex(where: { $0.id == id }) else { return }
        for f in faces where !sets[i].faceIDs.contains(f.id) {
            sets[i].faceIDs.append(f.id)
            sets[i].postScriptNames.append(f.postScriptName)
        }
    }

    func remove(_ faces: [FontFace], fromSet id: UUID) {
        guard let i = sets.firstIndex(where: { $0.id == id }) else { return }
        let ids = Set(faces.map(\.id)), ps = Set(faces.map(\.postScriptName))
        sets[i].faceIDs.removeAll { ids.contains($0) }
        sets[i].postScriptNames.removeAll { ps.contains($0) }
    }

    func toggleFavorite(_ faces: [FontFace]) {
        let ids = Set(faces.map(\.id))
        if ids.isSubset(of: favorites) { favorites.subtract(ids) } else { favorites.formUnion(ids) }
    }

    // MARK: Dokumente (Ersatz für Auto-Aktivierung)

    /// Sucht Schnitte zu PostScript-Namen (bzw. „Familie Stil“). Untersetzungs-Präfixe „ABCDEF+“ werden entfernt.
    func match(postScriptNames names: [String]) -> (found: [FontFace], missing: [String]) {
        var byPS: [String: [FontFace]] = [:]
        var byFull: [String: [FontFace]] = [:]
        for f in faces {
            byPS[f.postScriptName.lowercased(), default: []].append(f)
            byFull[(f.family + " " + f.style).lowercased(), default: []].append(f)
            byFull[f.fullName.lowercased(), default: []].append(f)
        }
        var found: [FontFace] = [], missing: [String] = []
        for raw in names {
            var n = raw
            if n.count > 7, n.dropFirst(6).first == "+", n.prefix(6).allSatisfy(\.isUppercase) { n = String(n.dropFirst(7)) }
            let key = n.lowercased()
            if let hit = byPS[key] ?? byFull[key] {
                // bei Doppelten: bereits aktive bevorzugen, sonst Bibliothek
                found.append(hit.first { isActive($0) } ?? hit[0])
            } else {
                missing.append(n)
            }
        }
        return (found, missing)
    }

    // MARK: Speichern

    private struct Saved: Codable {
        var folders: [String]
        var sets: [FontSet]
        var setFolders: [SetFolder]?
        var smartSets: [SmartSet]
        var favorites: [String]
        var recentlyActivated: [String]
        var activePaths: [String]
        var showSystemFonts: Bool
        var ignoredDuplicates: [String]?
        var classManual: [String: String]?
        var classAuto: [String: String]?

        enum CodingKeys: String, CodingKey {
            case folders, sets, setFolders, smartSets, favorites, recentlyActivated, activePaths, showSystemFonts,
                 ignoredDuplicates, classManual, classAuto
        }

        init(folders: [String], sets: [FontSet], setFolders: [SetFolder]?, smartSets: [SmartSet], favorites: [String],
             recentlyActivated: [String], activePaths: [String], showSystemFonts: Bool, ignoredDuplicates: [String]?,
             classManual: [String: String]?, classAuto: [String: String]?) {
            self.folders = folders; self.sets = sets; self.setFolders = setFolders; self.smartSets = smartSets
            self.favorites = favorites; self.recentlyActivated = recentlyActivated; self.activePaths = activePaths
            self.showSystemFonts = showSystemFonts; self.ignoredDuplicates = ignoredDuplicates
            self.classManual = classManual; self.classAuto = classAuto
        }

        /// Tolerant lesen: fehlende Felder bekommen Standardwerte, einzelne kaputte Einträge werden übersprungen –
        /// sonst ginge bei einer kleinen Unstimmigkeit die ganze Bibliothek (Sets, Ordner …) verloren.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            folders = (try? c.decodeIfPresent([String].self, forKey: .folders)) ?? []
            sets = Self.lossy(c, .sets)
            setFolders = Self.lossy(c, .setFolders)
            smartSets = Self.lossy(c, .smartSets)
            favorites = (try? c.decodeIfPresent([String].self, forKey: .favorites)) ?? []
            recentlyActivated = (try? c.decodeIfPresent([String].self, forKey: .recentlyActivated)) ?? []
            activePaths = (try? c.decodeIfPresent([String].self, forKey: .activePaths)) ?? []
            showSystemFonts = (try? c.decodeIfPresent(Bool.self, forKey: .showSystemFonts)) ?? true
            ignoredDuplicates = try? c.decodeIfPresent([String].self, forKey: .ignoredDuplicates)
            classManual = try? c.decodeIfPresent([String: String].self, forKey: .classManual)
            classAuto = try? c.decodeIfPresent([String: String].self, forKey: .classAuto)
        }

        private struct Lossy<T: Decodable>: Decodable {
            let value: T?
            init(from decoder: Decoder) throws { value = try? T(from: decoder) }
        }
        private static func lossy<T: Decodable>(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [T] {
            ((try? c.decodeIfPresent([Lossy<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
        }
    }

    /// Wird gesetzt, wenn library.json nicht gelesen werden konnte – dann nie darüberschreiben.
    private var saveDisabled = false
    /// Nach dem Laden etwas angepasst (z. B. Klassen übertragen) → einmal speichern.
    private var needsSaveAfterLoad = false

    private var loading = false
    private var libraryURL: URL { FontScanner.supportDir.appendingPathComponent("library.json") }

    private func loadLibrary() {
        loading = true
        defer { loading = false }
        guard let data = try? Data(contentsOf: libraryURL) else { return }   // noch keine Bibliothek: normaler Start
        let s: Saved
        do { s = try JSONDecoder().decode(Saved.self, from: data) } catch {
            // Unlesbar: Datei sichern und NICHT überschreiben, sonst wären alle Sets weg
            saveDisabled = true
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = FontScanner.supportDir.appendingPathComponent("library-unlesbar-\(stamp).json")
            try? FileManager.default.copyItem(at: libraryURL, to: backup)
            alertMessage = "Die Bibliotheksdatei konnte nicht gelesen werden. Sie wurde gesichert (\(backup.lastPathComponent)), und Spozfont speichert vorerst nichts, damit deine Sets nicht verloren gehen.\n\n\(error.localizedDescription)"
            return
        }
        folders = s.folders
        sets = s.sets
        setFolders = s.setFolders ?? []
        smartSets = s.smartSets
        favorites = Set(s.favorites)
        recentlyActivated = s.recentlyActivated
        activePaths = Set(s.activePaths)
        showSystemFonts = s.showSystemFonts
        ignoredDuplicates = Set(s.ignoredDuplicates ?? [])
        classManual = (s.classManual ?? [:]).compactMapValues(FontClass.init(rawValue:))
        classAuto = (s.classAuto ?? [:]).compactMapValues(FontClass.init(rawValue:))
        // Neue Gruppen sofort füllen, ohne alles neu zu messen: bekannte Antiqua-Namen und Frakturen
        var migrated = classAuto
        for (fam, c) in migrated {
            if AutoClassifier.nameHint(fam) == .blackletter { migrated[fam] = .blackletter }
            else if c == .serif, let g = AutoClassifier.serifGroupByName(fam) { migrated[fam] = g }
        }
        if migrated != classAuto { classAuto = migrated; needsSaveAfterLoad = true }
    }

    /// Speichern wird kurz gesammelt (mehrere Änderungen → ein Schreibvorgang) und im Hintergrund geschrieben.
    private var saveTask: Task<Void, Never>?

    func save() {
        guard !loading, !saveDisabled else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            let snapshot = self.snapshot(), url = self.libraryURL
            let error = await Task.detached(priority: .utility) { Self.write(snapshot, to: url) }.value
            if let error { self.statusMessage = "Bibliothek konnte nicht gespeichert werden: \(error)" }
        }
    }

    /// Sofort speichern (beim Beenden der App), falls noch etwas aussteht.
    func saveNow() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        if let error = Self.write(snapshot(), to: libraryURL) { NSLog("Spozfont: Speichern fehlgeschlagen: %@", error) }
    }

    private func snapshot() -> Saved {
        Saved(folders: folders, sets: sets, setFolders: setFolders, smartSets: smartSets, favorites: Array(favorites),
              recentlyActivated: recentlyActivated, activePaths: Array(activePaths), showSystemFonts: showSystemFonts,
              ignoredDuplicates: Array(ignoredDuplicates),
              classManual: classManual.mapValues(\.rawValue), classAuto: classAuto.mapValues(\.rawValue))
    }

    nonisolated private static func write(_ s: Saved, to url: URL) -> String? {
        do {
            let data = try JSONEncoder().encode(s)
            // Vorige Fassung als Sicherung behalten
            let backup = url.deletingLastPathComponent().appendingPathComponent("library.bak.json")
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: backup)
                try? FileManager.default.copyItem(at: url, to: backup)
            }
            try data.write(to: url, options: .atomic)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
