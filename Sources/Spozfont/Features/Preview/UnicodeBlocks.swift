import Foundation

/// Kompakte Tabelle der wichtigsten Unicode-Blöcke (aufsteigend sortiert).
enum UnicodeBlocks {
    struct Block: Sendable { let start: UInt32; let end: UInt32; let name: String }

    static let blocks: [Block] = [
        .init(start: 0x0000, end: 0x007F, name: "Basis-Latein"),
        .init(start: 0x0080, end: 0x00FF, name: "Latein-1, Ergänzung"),
        .init(start: 0x0100, end: 0x017F, name: "Latein, erweitert-A"),
        .init(start: 0x0180, end: 0x024F, name: "Latein, erweitert-B"),
        .init(start: 0x0250, end: 0x02AF, name: "IPA-Erweiterungen"),
        .init(start: 0x02B0, end: 0x02FF, name: "Modifizierende Zeichen"),
        .init(start: 0x0300, end: 0x036F, name: "Kombinierende Diakritika"),
        .init(start: 0x0370, end: 0x03FF, name: "Griechisch und Koptisch"),
        .init(start: 0x0400, end: 0x04FF, name: "Kyrillisch"),
        .init(start: 0x0500, end: 0x052F, name: "Kyrillisch, Ergänzung"),
        .init(start: 0x0530, end: 0x058F, name: "Armenisch"),
        .init(start: 0x0590, end: 0x05FF, name: "Hebräisch"),
        .init(start: 0x0600, end: 0x06FF, name: "Arabisch"),
        .init(start: 0x0700, end: 0x074F, name: "Syrisch"),
        .init(start: 0x0750, end: 0x077F, name: "Arabisch, Ergänzung"),
        .init(start: 0x0780, end: 0x07BF, name: "Thaana"),
        .init(start: 0x0900, end: 0x097F, name: "Devanagari"),
        .init(start: 0x0980, end: 0x09FF, name: "Bengalisch"),
        .init(start: 0x0A00, end: 0x0AFF, name: "Gurmukhi / Gujarati"),
        .init(start: 0x0B00, end: 0x0DFF, name: "Indische Schriften"),
        .init(start: 0x0E00, end: 0x0E7F, name: "Thailändisch"),
        .init(start: 0x0E80, end: 0x0EFF, name: "Laotisch"),
        .init(start: 0x0F00, end: 0x0FFF, name: "Tibetisch"),
        .init(start: 0x1000, end: 0x109F, name: "Birmanisch"),
        .init(start: 0x10A0, end: 0x10FF, name: "Georgisch"),
        .init(start: 0x1100, end: 0x11FF, name: "Hangul-Jamo"),
        .init(start: 0x1200, end: 0x139F, name: "Äthiopisch"),
        .init(start: 0x13A0, end: 0x13FF, name: "Cherokee"),
        .init(start: 0x1400, end: 0x167F, name: "Kanadische Silbenschrift"),
        .init(start: 0x1780, end: 0x17FF, name: "Khmer"),
        .init(start: 0x1AB0, end: 0x1AFF, name: "Kombinierende Diakritika, erweitert"),
        .init(start: 0x1D00, end: 0x1DBF, name: "Phonetische Erweiterungen"),
        .init(start: 0x1DC0, end: 0x1DFF, name: "Kombinierende Diakritika, Ergänzung"),
        .init(start: 0x1E00, end: 0x1EFF, name: "Latein, weiterer Zusatz"),
        .init(start: 0x1F00, end: 0x1FFF, name: "Griechisch, Zusatz"),
        .init(start: 0x2000, end: 0x206F, name: "Allgemeine Interpunktion"),
        .init(start: 0x2070, end: 0x209F, name: "Hoch- und tiefgestellte Zeichen"),
        .init(start: 0x20A0, end: 0x20CF, name: "Währungszeichen"),
        .init(start: 0x20D0, end: 0x20FF, name: "Kombinierende Symbole"),
        .init(start: 0x2100, end: 0x214F, name: "Buchstabenähnliche Symbole"),
        .init(start: 0x2150, end: 0x218F, name: "Zahlzeichen"),
        .init(start: 0x2190, end: 0x21FF, name: "Pfeile"),
        .init(start: 0x2200, end: 0x22FF, name: "Mathematische Operatoren"),
        .init(start: 0x2300, end: 0x23FF, name: "Technische Zeichen"),
        .init(start: 0x2400, end: 0x245F, name: "Steuerzeichenbilder / OCR"),
        .init(start: 0x2460, end: 0x24FF, name: "Umschlossene Alphanumerika"),
        .init(start: 0x2500, end: 0x257F, name: "Rahmenzeichnung"),
        .init(start: 0x2580, end: 0x259F, name: "Blockelemente"),
        .init(start: 0x25A0, end: 0x25FF, name: "Geometrische Formen"),
        .init(start: 0x2600, end: 0x26FF, name: "Verschiedene Symbole"),
        .init(start: 0x2700, end: 0x27BF, name: "Dingbats"),
        .init(start: 0x27C0, end: 0x27FF, name: "Mathematische Symbole"),
        .init(start: 0x2800, end: 0x28FF, name: "Braille"),
        .init(start: 0x2900, end: 0x2BFF, name: "Pfeile & Symbole, Ergänzung"),
        .init(start: 0x2C60, end: 0x2C7F, name: "Latein, erweitert-C"),
        .init(start: 0x2DE0, end: 0x2DFF, name: "Kyrillisch, erweitert-A"),
        .init(start: 0x2E00, end: 0x2E7F, name: "Interpunktion, Ergänzung"),
        .init(start: 0x2E80, end: 0x2FFF, name: "CJK-Radikale"),
        .init(start: 0x3000, end: 0x303F, name: "CJK-Symbole und -Interpunktion"),
        .init(start: 0x3040, end: 0x309F, name: "Hiragana"),
        .init(start: 0x30A0, end: 0x30FF, name: "Katakana"),
        .init(start: 0x3100, end: 0x31FF, name: "Bopomofo / Kanbun"),
        .init(start: 0x3200, end: 0x33FF, name: "CJK, umschlossen & Kompatibilität"),
        .init(start: 0x3400, end: 0x4DBF, name: "CJK-Ideogramme, Erweiterung A"),
        .init(start: 0x4DC0, end: 0x4DFF, name: "I-Ging-Hexagramme"),
        .init(start: 0x4E00, end: 0x9FFF, name: "CJK-Ideogramme"),
        .init(start: 0xA000, end: 0xA4CF, name: "Yi"),
        .init(start: 0xA640, end: 0xA69F, name: "Kyrillisch, erweitert-B"),
        .init(start: 0xA700, end: 0xA71F, name: "Tonzeichen"),
        .init(start: 0xA720, end: 0xA7FF, name: "Latein, erweitert-D"),
        .init(start: 0xA800, end: 0xABFF, name: "Weitere Schriften"),
        .init(start: 0xAC00, end: 0xD7AF, name: "Hangul-Silben"),
        .init(start: 0xE000, end: 0xF8FF, name: "Privater Bereich"),
        .init(start: 0xF900, end: 0xFAFF, name: "CJK-Kompatibilitätsideogramme"),
        .init(start: 0xFB00, end: 0xFB4F, name: "Alphabetische Präsentationsformen"),
        .init(start: 0xFB50, end: 0xFDFF, name: "Arabische Präsentationsformen-A"),
        .init(start: 0xFE00, end: 0xFE0F, name: "Variantenselektoren"),
        .init(start: 0xFE10, end: 0xFE6F, name: "Vertikale & kleine Formen"),
        .init(start: 0xFE70, end: 0xFEFF, name: "Arabische Präsentationsformen-B"),
        .init(start: 0xFF00, end: 0xFFEF, name: "Halb- und vollbreite Formen"),
        .init(start: 0xFFF0, end: 0xFFFF, name: "Spezielles"),
        .init(start: 0x10000, end: 0x1D3FF, name: "Historische Schriften"),
        .init(start: 0x1D400, end: 0x1D7FF, name: "Mathematische alphanumerische Symbole"),
        .init(start: 0x1D800, end: 0x1EFFF, name: "Weitere Schriften (SMP)"),
        .init(start: 0x1F000, end: 0x1F0FF, name: "Spielsymbole"),
        .init(start: 0x1F100, end: 0x1F2FF, name: "Umschlossene Zeichen, Ergänzung"),
        .init(start: 0x1F300, end: 0x1F5FF, name: "Verschiedene Piktogramme"),
        .init(start: 0x1F600, end: 0x1F64F, name: "Smileys"),
        .init(start: 0x1F650, end: 0x1F6FF, name: "Ornamente & Verkehr"),
        .init(start: 0x1F700, end: 0x1F8FF, name: "Geometrische Formen, erweitert"),
        .init(start: 0x1F900, end: 0x1FAFF, name: "Symbole & Piktogramme, Ergänzung"),
        .init(start: 0x1FB00, end: 0x1FBFF, name: "Symbole für Legacy-Computing"),
        .init(start: 0x20000, end: 0x3FFFF, name: "CJK-Ideogramme, Erweiterungen"),
        .init(start: 0xF0000, end: 0x10FFFF, name: "Privater Bereich, Ergänzung"),
    ]

    /// Index des Blocks (oder -1 für „Sonstige“), per Binärsuche.
    static func index(of v: UInt32) -> Int {
        var lo = 0, hi = blocks.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let b = blocks[mid]
            if v < b.start { hi = mid - 1 } else if v > b.end { lo = mid + 1 } else { return mid }
        }
        return -1
    }

    static func name(of v: UInt32) -> String {
        let i = index(of: v)
        return i >= 0 ? blocks[i].name : "Sonstige"
    }
}
