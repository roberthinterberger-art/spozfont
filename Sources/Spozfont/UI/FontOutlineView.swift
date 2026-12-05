import SwiftUI
import AppKit
import CoreText

/// Die zentrale Liste: Familien (aufklappbar zu Schnitten) mit Spalten und Live-Vorschau.
/// NSOutlineView statt SwiftUI-List – Zellen werden wiederverwendet, bleibt bei 50.000 Schriften flüssig.
struct FontOutlineView: NSViewRepresentable {
    @Environment(LibraryStore.self) private var store

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = KeyOutlineView()
        outline.coordinator = context.coordinator
        outline.headerView = NSTableHeaderView()
        outline.usesAlternatingRowBackgroundColors = true
        outline.allowsMultipleSelection = true
        outline.allowsColumnReordering = true
        outline.allowsColumnResizing = true
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.style = .fullWidth
        outline.intercellSpacing = NSSize(width: 6, height: 0)
        outline.indentationPerLevel = 14
        outline.autosaveName = "SpozfontColumns"

        for col in Column.allCases {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(col.rawValue))
            c.title = col.title
            c.width = col.width
            c.minWidth = col.minWidth
            if col == .preview { c.resizingMask = .autoresizingMask } else { c.resizingMask = .userResizingMask }
            if let key = col.sortKey { c.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: true) }
            outline.addTableColumn(c)
            if col == .name { outline.outlineTableColumn = c }
        }
        outline.autosaveTableColumns = true
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.action = #selector(Coordinator.clicked(_:))
        outline.doubleAction = #selector(Coordinator.doubleClicked(_:))
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        outline.menu = context.coordinator.makeMenu()
        context.coordinator.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        context.coordinator.reload(families: store.visibleFamilies)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.store = store
        // Abhängigkeiten lesen, damit SwiftUI bei Änderungen neu zeichnet
        let families = store.visibleFamilies
        let text = store.previewText
        let size = store.listPreviewSize
        _ = store.activePaths
        _ = store.favorites
        c.reload(families: families, previewText: text, previewSize: size)
    }

    // MARK: Spalten

    enum Column: String, CaseIterable {
        case status, name, preview, styles, classification, format, foundry, version
        var title: String {
            switch self {
            case .status: ""
            case .name: "Name"
            case .preview: "Vorschau"
            case .styles: "Schnitte"
            case .classification: "Klasse"
            case .format: "Format"
            case .foundry: "Hersteller"
            case .version: "Version"
            }
        }
        var width: CGFloat {
            switch self {
            case .status: 26
            case .name: 230
            case .preview: 300
            case .styles: 60
            case .classification: 110
            case .format: 110
            case .foundry: 150
            case .version: 80
            }
        }
        var minWidth: CGFloat { self == .status ? 26 : 40 }
        var sortKey: SortKey? {
            switch self {
            case .status, .preview: nil
            case .name: .name
            case .styles: .styles
            case .classification: .classification
            case .format: .format
            case .foundry: .foundry
            case .version: .version
            }
        }
    }

    // MARK: Knoten (NSOutlineView braucht Objekte mit stabiler Identität)

    final class FamilyNode: NSObject {
        var family: FontFamily
        var children: [FaceNode]
        init(_ f: FontFamily) {
            family = f
            children = f.faces.map(FaceNode.init)
        }
    }

    final class FaceNode: NSObject {
        let face: FontFace
        init(_ f: FontFace) { face = f }
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        var store: LibraryStore
        weak var outline: NSOutlineView?
        private var nodes: [FamilyNode] = []
        private var nodeByName: [String: FamilyNode] = [:]
        private var lastFamilies: [FontFamily] = []
        private var previewText = ""
        private var previewSize: CGFloat = 22
        private var applyingSelection = false

        init(store: LibraryStore) { self.store = store }

        func reload(families: [FontFamily], previewText: String? = nil, previewSize: Double? = nil) {
            guard let outline else { return }
            var needsRedraw = false
            if let t = previewText, t != self.previewText { self.previewText = t; needsRedraw = true }
            if let s = previewSize, CGFloat(s) != self.previewSize {
                self.previewSize = CGFloat(s)
                outline.rowHeight = rowHeight
                needsRedraw = true
            }
            if families != lastFamilies {
                lastFamilies = families
                let expanded = Set(nodes.filter { outline.isItemExpanded($0) }.map(\.family.name))
                var newByName: [String: FamilyNode] = [:]
                nodes = families.map { f in
                    let n = nodeByName[f.name].map { old -> FamilyNode in
                        if old.family != f { old.family = f; old.children = f.faces.map(FaceNode.init) }
                        return old
                    } ?? FamilyNode(f)
                    newByName[f.name] = n
                    return n
                }
                nodeByName = newByName
                outline.reloadData()
                for n in nodes where expanded.contains(n.family.name) { outline.expandItem(n) }
                applySelection()
            } else if needsRedraw {
                outline.reloadData()
                applySelection()
            } else {
                // Status/Favoriten geändert → nur sichtbare Zeilen auffrischen
                let visible = outline.rows(in: outline.visibleRect)
                if visible.length > 0 {
                    outline.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
                                       columnIndexes: IndexSet(integersIn: 0..<outline.numberOfColumns))
                }
            }
        }

        var rowHeight: CGFloat { max(22, ceil(previewSize * 1.55)) }

        private func applySelection() {
            guard let outline else { return }
            applyingSelection = true
            defer { applyingSelection = false }
            var rows = IndexSet()
            for r in 0..<outline.numberOfRows {
                if let id = rowID(outline.item(atRow: r)), store.selection.contains(id) { rows.insert(r) }
            }
            if rows != outline.selectedRowIndexes { outline.selectRowIndexes(rows, byExtendingSelection: false) }
            // „Zeigen“ (z. B. aus der Ähnlichkeitssuche): zur Schrift scrollen
            if store.revealSelection, let first = rows.first {
                outline.scrollRowToVisible(first)
                DispatchQueue.main.async { [store] in store.revealSelection = false }
            }
        }

        private func rowID(_ item: Any?) -> String? {
            if let f = item as? FamilyNode { return LibraryStore.familyRowID(f.family.name) }
            if let f = item as? FaceNode { return f.face.id }
            return nil
        }

        func faces(forRows rows: IndexSet) -> [FontFace] {
            guard let outline else { return [] }
            var result: [FontFace] = []
            for r in rows {
                let item = outline.item(atRow: r)
                if let f = item as? FamilyNode { result += f.family.faces }
                if let f = item as? FaceNode { result.append(f.face) }
            }
            var seen = Set<String>()
            return result.filter { seen.insert($0.id).inserted }
        }

        /// Zeilen, auf die sich eine Aktion bezieht (Rechtsklick außerhalb der Auswahl → nur diese Zeile).
        func targetFaces() -> [FontFace] {
            guard let outline else { return [] }
            let clicked = outline.clickedRow
            if clicked >= 0 && !outline.selectedRowIndexes.contains(clicked) { return faces(forRows: [clicked]) }
            return faces(forRows: outline.selectedRowIndexes)
        }

        // Data source
        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            if item == nil { return nodes.count }
            if let f = item as? FamilyNode { return f.children.count }
            return 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if let f = item as? FamilyNode { return f.children[index] }
            return nodes[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? FamilyNode).map { $0.children.count > 1 } ?? false
        }

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat { rowHeight }

        // Drag: Schriftdateien hinausziehen
        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
            if let f = item as? FaceNode { return f.face.url as NSURL }
            if let f = item as? FamilyNode { return f.family.representative.url as NSURL }
            return nil
        }

        /// Beim Ziehen einer Familie alle ihre Schnitte mitgeben (Finder, InDesign, Sets) – nicht nur einen.
        func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                         willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
            var seen = Set<String>(), urls: [NSURL] = []
            for item in draggedItems {
                let list: [FontFace] = (item as? FamilyNode)?.family.faces ?? ((item as? FaceNode).map { [$0.face] } ?? [])
                for f in list where seen.insert(f.path).inserted { urls.append(f.url as NSURL) }
            }
            guard !urls.isEmpty else { return }
            session.draggingPasteboard.clearContents()
            session.draggingPasteboard.writeObjects(urls)
        }

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let d = outlineView.sortDescriptors.first, let key = d.key, let k = SortKey(rawValue: key) else { return }
            store.sortKey = k
            store.sortAscending = d.ascending
        }

        // Delegate
        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let id = tableColumn?.identifier, let col = Column(rawValue: id.rawValue) else { return nil }
            let family = item as? FamilyNode
            let face = (item as? FaceNode)?.face
            let faces = family?.family.faces ?? (face.map { [$0] } ?? [])
            let rep = face ?? family?.family.representative

            switch col {
            case .status:
                let v = outlineView.makeView(withIdentifier: id, owner: nil) as? StatusCell ?? StatusCell()
                v.identifier = id
                let lib = faces.filter { $0.location == .library }
                if lib.isEmpty {
                    v.state = .system
                } else {
                    let n = lib.filter { store.isActive($0) }.count
                    v.state = n == 0 ? .inactive : (n == lib.count ? .active : .partial)
                }
                v.duplicate = faces.contains { store.duplicatePostScriptNames.contains($0.postScriptName) }
                v.needsDisplay = true
                return v
            case .preview:
                let v = outlineView.makeView(withIdentifier: id, owner: nil) as? PreviewCell ?? PreviewCell()
                v.identifier = id
                v.face = rep
                v.text = previewText.isEmpty ? (face.map { "\($0.family) \($0.style)" } ?? family?.family.name ?? "") : previewText
                v.size = previewSize
                v.needsDisplay = true
                return v
            default:
                let v = outlineView.makeView(withIdentifier: id, owner: nil) as? TextCell ?? TextCell()
                v.identifier = id
                let tf = v.field
                tf.font = .systemFont(ofSize: NSFont.systemFontSize)
                tf.textColor = .labelColor
                switch col {
                case .name:
                    if let family {
                        tf.stringValue = family.family.name
                        tf.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
                    } else {
                        tf.stringValue = face?.style ?? ""
                    }
                    if let rep, store.favorites.contains(rep.id) || faces.contains(where: { store.favorites.contains($0.id) }) {
                        tf.stringValue += " ★"
                    }
                case .styles: tf.stringValue = family.map { "\($0.family.faces.count)" } ?? ""
                case .classification:
                    tf.stringValue = rep?.classification.rawValue ?? ""
                    // Von Hand gesetzte Klassen markieren (automatische sind der Normalfall)
                    if let rep, store.classManual[rep.family] != nil { tf.stringValue += " ✎" }
                case .format:
                    tf.stringValue = family?.family.formatLabel ?? face?.format.rawValue ?? ""
                    if faces.contains(where: \.format.isLegacy) { tf.textColor = .systemOrange }
                case .foundry: tf.stringValue = family?.family.foundry ?? face?.foundry ?? ""
                case .version: tf.stringValue = rep?.version ?? ""
                default: break
                }
                if col != .name { tf.textColor = tf.textColor == .systemOrange ? .systemOrange : .secondaryLabelColor }
                return v
            }
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !applyingSelection, let outline else { return }
            var ids = Set<String>()
            for r in outline.selectedRowIndexes { if let id = rowID(outline.item(atRow: r)) { ids.insert(id) } }
            if ids != store.selection { store.selection = ids }
        }

        @objc func clicked(_ sender: NSOutlineView) {
            // Klick auf den Status-Punkt schaltet um
            let row = sender.clickedRow, col = sender.clickedColumn
            guard row >= 0, col >= 0, sender.tableColumns[col].identifier.rawValue == Column.status.rawValue else { return }
            store.toggleActive(faces(forRows: [row]))
        }

        @objc func doubleClicked(_ sender: NSOutlineView) {
            let row = sender.clickedRow
            guard row >= 0 else { return }
            let item = sender.item(atRow: row)
            if let f = item as? FamilyNode, f.children.count > 1 {
                sender.isItemExpanded(f) ? sender.collapseItem(f) : sender.expandItem(f)
            } else {
                store.toggleActive(faces(forRows: [row]))
            }
        }

        /// Leertaste: nur die Auswahl – nicht eine früher per Rechtsklick angeklickte Zeile.
        func toggleSelection() {
            guard let outline else { return }
            store.toggleActive(faces(forRows: outline.selectedRowIndexes))
        }

        // Kontextmenü
        func makeMenu() -> NSMenu {
            let m = NSMenu()
            m.delegate = self
            return m
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            let faces = targetFaces()
            guard !faces.isEmpty else { return }
            func item(_ title: String, _ action: @escaping () -> Void) {
                let i = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
                let a = MenuAction(action)
                i.target = a
                i.representedObject = a
                menu.addItem(i)
            }
            let s = store
            item("Aktivieren") { s.setActive(faces, true) }
            item("Deaktivieren") { s.setActive(faces, false) }
            menu.addItem(.separator())
            item(faces.allSatisfy { s.favorites.contains($0.id) } ? "Aus Favoriten entfernen" : "Zu Favoriten") { s.toggleFavorite(faces) }
            let setMenu = NSMenu()
            // Sets nach Set-Ordnern gegliedert (wie in der Seitenleiste)
            func fill(_ menu: NSMenu, parent: UUID?) {
                for folder in s.childFolders(of: parent) {
                    let sub = NSMenu()
                    fill(sub, parent: folder.id)
                    guard !sub.items.isEmpty else { continue }
                    let fi = NSMenuItem(title: folder.name, action: nil, keyEquivalent: "")
                    fi.submenu = sub
                    menu.addItem(fi)
                }
                for set in s.childSets(of: parent) {
                    let i = NSMenuItem(title: set.name, action: #selector(MenuAction.run), keyEquivalent: "")
                    let a = MenuAction { s.add(faces, toSet: set.id) }
                    i.target = a; i.representedObject = a
                    menu.addItem(i)
                }
            }
            fill(setMenu, parent: nil)
            if !s.sets.isEmpty { setMenu.addItem(.separator()) }
            let newSet = NSMenuItem(title: "Neues Set aus Auswahl …", action: #selector(MenuAction.run), keyEquivalent: "")
            let na = MenuAction { if let n = askName("Neues Set", "Name") { s.createSet(name: n, faces: faces) } }
            newSet.target = na; newSet.representedObject = na
            setMenu.addItem(newSet)
            let setItem = NSMenuItem(title: "Zu Set hinzufügen", action: nil, keyEquivalent: "")
            setItem.submenu = setMenu
            menu.addItem(setItem)
            if case .set(let id) = s.source { item("Aus diesem Set entfernen") { s.remove(faces, fromSet: id) } }
            menu.addItem(.separator())
            // Klassifikation von Hand setzen
            let fams = Set(faces.map(\.family))
            let current = Set(faces.map(\.classification))
            let classMenu = NSMenu()
            for c in FontClass.allCases where c != .unknown {
                let i = NSMenuItem(title: c.rawValue, action: #selector(MenuAction.run), keyEquivalent: "")
                i.indentationLevel = c.parent != nil ? 1 : 0
                let a = MenuAction { s.setClass(c, families: fams) }
                i.target = a; i.representedObject = a
                i.state = current == [c] ? .on : .off
                classMenu.addItem(i)
            }
            if fams.contains(where: { s.classManual[$0] != nil }) {
                classMenu.addItem(.separator())
                let r = NSMenuItem(title: "Von Hand gesetzte Klasse entfernen", action: #selector(MenuAction.run), keyEquivalent: "")
                let a = MenuAction { s.setClass(nil, families: fams) }
                r.target = a; r.representedObject = a
                classMenu.addItem(r)
            }
            let classItem = NSMenuItem(title: "Klassifikation", action: nil, keyEquivalent: "")
            classItem.submenu = classMenu
            menu.addItem(classItem)
            menu.addItem(.separator())
            item("Schriftmuster drucken / PDF …") { s.sheet = .specimen(faces) }
            item("Schriften prüfen …") { s.sheet = .validation(faces) }
            item("Ähnliche Schriften finden …") { s.sheet = .similar(faces.first) }
            if faces.contains(where: { $0.format == .type1 }) {
                item("In OpenType umwandeln …") { s.sheet = .convert(faces) }
            }
            menu.addItem(.separator())
            item("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting(faces.map(\.url)) }
            let lib = faces.filter { $0.location == .library }
            if !lib.isEmpty {
                item("In den Papierkorb …") {
                    let files = Set(lib.map(\.path)).count
                    guard ToolsSupport.confirm(
                        "\(lib.count) Schnitt\(lib.count == 1 ? "" : "e") in den Papierkorb legen?",
                        "Das betrifft \(files) Datei\(files == 1 ? "" : "en") samt Begleitdateien. Enthält eine Datei weitere Schnitte (z. B. ein Koffer), verschwinden diese mit.\n\nDu kannst alles aus dem Papierkorb zurückholen.",
                        ok: "In den Papierkorb") else { return }
                    Task { @MainActor in
                        let r = await s.trashFaces(lib)
                        s.statusMessage = "\(r.trashed) Datei\(r.trashed == 1 ? "" : "en") in den Papierkorb gelegt."
                    }
                }
            }
            item("PostScript-Namen kopieren") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(faces.map(\.postScriptName).joined(separator: "\n"), forType: .string)
            }
        }
    }
}

/// Fragt einen Namen ab (kleiner modaler Dialog).
@MainActor func askName(_ title: String, _ placeholder: String, initial: String = "") -> String? {
    let alert = NSAlert()
    alert.messageText = title
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    field.placeholderString = placeholder
    field.stringValue = initial
    alert.accessoryView = field
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Abbrechen")
    alert.window.initialFirstResponder = field
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let s = field.stringValue.trimmingCharacters(in: .whitespaces)
    return s.isEmpty ? nil : s
}

/// Hilfsobjekt für Menüeinträge mit Closure.
final class MenuAction: NSObject {
    let action: () -> Void
    init(_ a: @escaping () -> Void) { action = a }
    @objc func run() { action() }
}

/// Outline mit Tastatur: Leertaste = aktivieren/deaktivieren, ⌘⌫ ignoriert.
final class KeyOutlineView: NSOutlineView {
    weak var coordinator: FontOutlineView.Coordinator?
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            MainActor.assumeIsolated { coordinator?.toggleSelection() }
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: Zellen

final class TextCell: NSTableCellView {
    let field = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        field.lineBreakMode = .byTruncatingTail
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
}

final class StatusCell: NSView {
    enum State { case active, inactive, partial, system }
    var state: State = .inactive
    var duplicate = false

    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 10
        let r = NSRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        let path = NSBezierPath(ovalIn: r)
        switch state {
        case .active:
            NSColor.systemGreen.setFill(); path.fill()
        case .partial:
            NSColor.systemGreen.withAlphaComponent(0.35).setFill(); path.fill()
            let half = NSBezierPath(); half.appendArc(withCenter: NSPoint(x: r.midX, y: r.midY), radius: d / 2, startAngle: 90, endAngle: 270)
            NSColor.systemGreen.setFill(); half.fill()
        case .inactive:
            NSColor.tertiaryLabelColor.setStroke(); path.lineWidth = 1.2; path.stroke()
        case .system:
            NSColor.systemBlue.withAlphaComponent(0.55).setFill(); path.fill()
        }
        if duplicate {
            let dot = NSBezierPath(ovalIn: NSRect(x: r.maxX - 1, y: r.maxY - 3, width: 5, height: 5))
            NSColor.systemOrange.setFill(); dot.fill()
        }
    }

    override var toolTip: String? {
        get {
            var s: String
            switch state {
            case .active: s = "Aktiv – Klick deaktiviert"
            case .inactive: s = "Inaktiv – Klick aktiviert"
            case .partial: s = "Teilweise aktiv"
            case .system: s = "System-/installierte Schrift (immer aktiv)"
            }
            if duplicate { s += "\nDoppelt vorhanden (gleicher PostScript-Name)" }
            return s
        }
        set {}
    }
}

/// Zeichnet die Vorschau direkt mit CoreText (schnell, keine SwiftUI-Kosten).
final class PreviewCell: NSTableCellView {
    var face: FontFace?
    var text = ""
    var size: CGFloat = 22

    override func draw(_ dirtyRect: NSRect) {
        guard let face, let ctx = NSGraphicsContext.current?.cgContext else { return }
        guard let font = FontCache.shared.font(for: face, size: size) else {
            let windowsType1 = face.needsConversionForPreview
            let note = windowsType1 ? "Alte Type 1 – Vorschau nach Umwandeln in OpenType" : "Nicht lesbar"
            (note as NSString).draw(at: NSPoint(x: 4, y: (bounds.height - 14) / 2),
                                    withAttributes: [.foregroundColor: windowsType1 ? NSColor.systemOrange : NSColor.systemRed,
                                                     .font: NSFont.systemFont(ofSize: 11)])
            return
        }
        let selected = backgroundStyle == .emphasized
        let color = selected ? NSColor.alternateSelectedControlTextColor : NSColor.labelColor
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ])
        var line = CTLineCreateWithAttributedString(attr)
        let avail = Double(bounds.width - 8)
        if CTLineGetTypographicBounds(line, nil, nil, nil) > avail,
           let t = CTLineCreateTruncatedLine(line, avail, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor]))) {
            line = t
        }
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let y = (bounds.height - (ascent + descent)) / 2 + descent
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 4, y: y)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { needsDisplay = true } }
}
