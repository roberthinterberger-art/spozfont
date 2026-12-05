# Spozfont: wandelt PostScript-Type-1-Schriften in OpenType (CFF, .otf) um.
# Läuft in FontForge:  fontforge -quiet -lang=py -script convert_type1.py jobs.json
#
# jobs.json: [{"ps": "PostScript-Name", "files": ["Koffer", "Druckerdatei", ...], "out": "/Ziel/Name.otf"}, ...]
# Ausgabe: je Auftrag eine JSON-Zeile auf stdout: {"i": 0, "ok": true, "out": "...", "kern": 99}
#                                               oder {"i": 0, "ok": false, "error": "..."}
#
# Die Umrisse werden 1:1 übernommen (Type 1 und OpenType-CFF nutzen dieselbe PostScript-Technik).
# Kerning alter Mac-Schriften steckt im Koffer (FOND-Ressource) – es wird ausgelesen und als GPOS-„kern“ eingebaut.
# Bei Windows-Type-1 (PFB/PFA) wird eine danebenliegende AFM-Datei übernommen.

import fontforge, json, os, re, struct, sys, codecs

# --------------------------------------------------------------------------- Ressourcen (Mac-Koffer)

def read_resources(path):
    """Alle Ressourcen aus dem Resource Fork (oder einer Datei im Ressourcenformat). {Typ: [(id, name, bytes)]}"""
    data = None
    for p in (path + "/..namedfork/rsrc", path):
        try:
            with open(p, "rb") as fh:
                data = fh.read()
            if len(data) >= 16:
                break
        except OSError:
            data = None
    if not data or len(data) < 16:
        return {}
    try:
        doff, moff, dlen, mlen = struct.unpack(">IIII", data[:16])
        m = data[moff:moff + mlen]
        tl_off, nl_off = struct.unpack(">HH", m[24:28])
        tl = m[tl_off:]
        ntypes = struct.unpack(">H", tl[:2])[0] + 1
        out = {}
        for i in range(ntypes):
            t, cnt, ro = struct.unpack(">4sHH", tl[2 + 8 * i:10 + 8 * i])
            for j in range(cnt + 1):
                e = tl[ro + 12 * j:ro + 12 * j + 12]
                rid, no = struct.unpack(">hh", e[:4])
                off = int.from_bytes(e[5:8], "big")
                ln = struct.unpack(">I", data[doff + off:doff + off + 4])[0]
                name = None
                if no != -1:
                    nl = m[nl_off + no:]
                    name = nl[1:1 + nl[0]].decode("mac_roman", "replace")
                out.setdefault(t.decode("mac_roman"), []).append((rid, name, data[doff + off + 4:doff + off + 4 + ln]))
        return out
    except Exception:
        return {}


def fond_style_names(b, styl_off):
    """FOND-Stil-Tabelle: {Stil-Nummer: PostScript-Name}."""
    result = {}
    if not styl_off or styl_off + 58 > len(b):
        return result
    st = b[styl_off:]
    indexes = st[10:58]                      # 48 Bytes: Stil → Index in der Namenstabelle
    nt = st[58:]
    count = struct.unpack(">h", nt[:2])[0]
    strings, pos = [], 2
    for _ in range(max(0, count)):
        if pos >= len(nt):
            break
        ln = nt[pos]
        strings.append(nt[pos + 1:pos + 1 + ln])
        pos += 1 + ln
    if not strings:
        return result
    base = strings[0].decode("mac_roman", "replace")
    for style in range(48):
        idx = indexes[style]
        if idx == 0:
            continue
        if idx == 1:
            result[style] = base
            continue
        if idx - 1 >= len(strings):
            continue
        name = base
        for k in strings[idx - 1]:           # Folge von Indizes auf Namensteile
            if 1 <= k <= len(strings):
                name += strings[k - 1].decode("mac_roman", "replace")
        result[style] = name
    return result


def fond_kerning(files, ps, own=None):
    """Kerning-Paare (Zeichencode links, rechts, Wert in Geviert-Anteilen) für den PostScript-Namen aus FOND-Ressourcen.
    Gesucht wird in allen Koffern des Ordners über den PostScript-Namen; der Rückfall ohne Namenstreffer gilt nur
    für die eigenen Dateien der Schrift (`own`), sonst bekäme sie das Kerning einer fremden Familie."""
    own = set(own if own is not None else files)
    candidates = []
    for path in files:
        for rid, name, b in read_resources(path).get("FOND", []):
            try:
                parsed = parse_fond(b)
            except Exception:
                continue                               # beschädigte FOND-Ressource: Kerning auslassen, Umwandlung trotzdem
            if parsed is None:
                continue
            tables, names = parsed
            for style, pairs in tables.items():
                if names.get(style) == ps:
                    return pairs                       # exakter Treffer über den PostScript-Namen
            if path in own and not names:
                candidates.append(tables)
    # Rückfall: genau ein Koffer mit genau einer Kerning-Tabelle
    if len(candidates) == 1 and len(candidates[0]) == 1:
        return list(candidates[0].values())[0]
    return []


def parse_fond(b):
    """FOND-Ressource → ({Stil: [(links, rechts, Wert)]}, {Stil: PostScript-Name}) oder None.
    Abgeschnittene Tabellen werden bis zur letzten vollständigen Stelle gelesen."""
    if len(b) < 28:
        return None
    _wtab, kern_off, styl_off = struct.unpack(">iii", b[16:28])
    if not kern_off or kern_off + 2 > len(b):
        return None
    k = b[kern_off:]
    nent = struct.unpack(">h", k[:2])[0] + 1
    pos, tables = 2, {}
    for _ in range(max(0, nent)):
        if pos + 4 > len(k):
            break
        style, npairs = struct.unpack(">hh", k[pos:pos + 4])
        npairs = max(0, min(npairs, (len(k) - pos - 4) // 4))
        pairs = []
        for j in range(npairs):
            a, c, v = struct.unpack(">BBh", k[pos + 4 + 4 * j:pos + 8 + 4 * j])
            pairs.append((a, c, v / 4096.0))           # 4.12-Festkomma, Anteil am Geviert
        tables[style] = pairs
        pos += 4 + 4 * npairs
    return tables, fond_style_names(b, styl_off)


def fond_family(files, ps):
    """Familienname aus dem Mac-Koffer (Name der FOND-Ressource, deren Stil-Tabelle den PostScript-Namen enthält)."""
    for path in files:
        for rid, name, b in read_resources(path).get("FOND", []):
            try:
                if len(b) >= 28 and name:
                    styl_off = struct.unpack(">i", b[24:28])[0]
                    if ps in fond_style_names(b, styl_off).values():
                        return name
            except Exception:
                pass
    return None


def apply_kerning(font, pairs):
    if not pairs:
        return 0
    def glyph_for(code):
        ch = bytes([code]).decode("mac_roman")
        try:
            g = font[ord(ch)]
            if g is not None:
                return g.glyphname
        except Exception:
            pass
        try:                                          # Symbolschriften: Position in der eigenen Kodierung
            g = font[code]
            return g.glyphname if g is not None and g.isWorthOutputting() else None
        except Exception:
            return None
    font.addLookup("kern", "gpos_pair", None,
                   (("kern", (("DFLT", ("dflt",)), ("latn", ("dflt",)))),))
    font.addLookupSubtable("kern", "kern-1")
    n = 0
    for a, c, v in pairs:
        ga, gc = glyph_for(a), glyph_for(c)
        val = int(round(v * font.em))
        if ga and gc and val:
            try:
                font[ga].addPosSub("kern-1", gc, val)
                n += 1
            except Exception:
                pass
    return n

# --------------------------------------------------------------------------- Umwandeln

def open_outline_font(files, ps, own=None):
    """Die Datei mit den Umrissen öffnen (Druckerdatei / PFB / PFA). Passt kein Name genau, wird nur auf die
    eigenen Dateien der Schrift ausgewichen – und nur, wenn es dort genau eine Datei mit Umrissen gibt
    (sonst entstünde z. B. „X-Regular.otf“ mit den Umrissen von X-Bold)."""
    own = set(own if own is not None else files)
    fallbacks = []
    for path in files:
        try:
            f = fontforge.open(path, ("fstypepermitted", "hidewindow", "alltables"))
        except Exception:
            continue
        has_outlines = any(len(g.foreground) for g in f.glyphs())
        if has_outlines and f.fontname == ps:
            for b in fallbacks:
                b.close()
            return f
        if has_outlines and path in own:
            fallbacks.append(f)
        else:
            f.close()
    if len(fallbacks) == 1:
        return fallbacks[0]
    for b in fallbacks:
        b.close()
    return None


def count_kerning(font):
    n = 0
    for lk in font.gpos_lookups:
        if font.getLookupInfo(lk)[0] != "gpos_pair":
            continue
        for st in font.getLookupSubtables(lk):
            for g in font.glyphs():
                n += sum(1 for p in g.getPosSub(st) if p[1] == "Pair")
    return n


def convert(job):
    ps, files, out = job["ps"], job["files"], job["out"]
    own = files[:job.get("own", len(files))]          # die Schrift selbst + ihre Begleitdateien
    font = open_outline_font(files, ps, own)
    if font is None:
        raise ConvertError("no_outlines", "Keine Umrisse gefunden (nur Bildschirmschrift?)")
    # Fehlt der Familienname (FontForge rät dann z. B. „A“ für „AGBreit“), den Namen aus dem Mac-Koffer nehmen
    if len(font.familyname or "") <= 2 and len(ps) > 3:
        family = fond_family(files, ps) or ps.split("-")[0]
        # Stil aus dem PostScript-Namen („X-BoldItalic“ → „Bold Italic“), damit Schnitte im Schriftmenü nicht kollidieren
        suffix = ps.split("-", 1)[1] if "-" in ps else ""
        style = " ".join(re.findall(r"[A-Z][a-z]*|[a-z]+|\d+", suffix)) or "Regular"
        font.familyname = family
        font.fullname = family if style == "Regular" else family + " " + style
        font.appendSFNTName("English (US)", "Family", family)
        font.appendSFNTName("English (US)", "SubFamily", style)
        font.appendSFNTName("English (US)", "Fullname", font.fullname)
    kern = count_kerning(font)                       # z. B. von FontForge selbst geladene AFM-Datei
    if kern == 0:
        kern = apply_kerning(font, fond_kerning(files, ps, own))
        if kern == 0:                                 # Windows-Type-1: AFM daneben?
            for path in own:
                stem = os.path.splitext(path)[0]
                for ext in (".afm", ".AFM"):
                    if os.path.exists(stem + ext):
                        try:
                            font.mergeFeature(stem + ext)
                            kern = count_kerning(font)
                        except Exception:
                            pass
                        break
    os.makedirs(os.path.dirname(out), exist_ok=True)
    font.generate(out, flags=("opentype", "PfEd-comments", "round"))
    font.close()
    return kern


class ConvertError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def main():
    with open(sys.argv[1], encoding="utf-8") as fh:
        jobs = json.load(fh)
    for i, job in enumerate(jobs):
        try:
            if os.path.exists(job["out"]):
                raise ConvertError("exists", "Zieldatei existiert schon")
            kern = convert(job)
            print(json.dumps({"i": i, "ok": True, "out": job["out"], "kern": kern}), flush=True)
        except ConvertError as e:
            print(json.dumps({"i": i, "ok": False, "error": str(e), "code": e.code}), flush=True)
        except Exception as e:
            print(json.dumps({"i": i, "ok": False, "error": str(e), "code": "error"}), flush=True)


main()
