#!/usr/bin/env python3
"""Packt das per Homebrew installierte FontForge samt Bibliotheken und Python-Grundbibliothek in Spozfont.app.

Aufruf (aus build_app.sh):  python3 scripts/bundle_fontforge.py build/Spozfont.app "Signatur-Name oder -"

Ergebnis in Spozfont.app/Contents/Resources/fontforge/:
  bin/fontforge            – das Programm
  lib/*.dylib              – alle nicht-systemeigenen Bibliotheken, Verweise auf @executable_path/../lib umgebogen
  lib/python3.X/           – Python-Grundbibliothek (nur was das Umwandlungs-Skript braucht, ohne Tests usw.)
  LICENSE-FontForge.txt    – Lizenz (GPLv3+ / BSD), Quelltext: https://github.com/fontforge/fontforge
"""
import os, re, shutil, subprocess, sys

app, sign_id = sys.argv[1], sys.argv[2]
dest = os.path.join(app, "Contents/Resources/fontforge")
src_bin = os.path.realpath(shutil.which("fontforge") or "/opt/homebrew/bin/fontforge")
if not os.path.exists(src_bin):
    print("FontForge nicht gefunden – Spozfont wird ohne eingebautes FontForge gebaut.")
    sys.exit(0)

shutil.rmtree(dest, ignore_errors=True)
os.makedirs(dest + "/bin")
os.makedirs(dest + "/lib")


def deps(path):
    out = subprocess.run(["otool", "-L", path], capture_output=True, text=True).stdout.splitlines()[1:]
    return [l.strip().split(" (")[0] for l in out]


def rpaths(path):
    out = subprocess.run(["otool", "-l", path], capture_output=True, text=True).stdout.splitlines()
    return [out[i + 2].split("path ")[1].split(" (")[0] for i, l in enumerate(out) if "LC_RPATH" in l]


def resolve(ref, owner):
    if ref.startswith("@rpath/"):
        for rp in rpaths(owner):
            rp = rp.replace("@loader_path", os.path.dirname(owner)).replace("@executable_path", os.path.dirname(src_bin))
            cand = os.path.join(rp, ref[len("@rpath/"):])
            if os.path.exists(cand):
                return os.path.realpath(cand)
        return None
    if ref.startswith("@loader_path/"):
        return os.path.realpath(os.path.join(os.path.dirname(owner), ref[len("@loader_path/"):]))
    return os.path.realpath(ref) if os.path.exists(ref) else None


def is_system(ref):
    return ref.startswith("/usr/lib/") or ref.startswith("/System/")


# Alle Abhängigkeiten einsammeln (rekursiv)
copied = {}        # Original-Pfad → Name im lib-Ordner
python_framework = None
queue = [src_bin]
seen = set()
while queue:
    cur = queue.pop()
    if cur in seen:
        continue
    seen.add(cur)
    for ref in deps(cur):
        if is_system(ref):
            continue
        real = resolve(ref, cur)
        if not real:
            print("WARNUNG: nicht gefunden:", ref, "von", cur)
            continue
        if "Python.framework" in real and python_framework is None:
            python_framework = real
        if real not in copied:
            name = "libpython.dylib" if "Python.framework" in real else os.path.basename(real)
            copied[real] = name
            queue.append(real)

shutil.copy2(src_bin, dest + "/bin/fontforge")
for real, name in copied.items():
    shutil.copy2(real, dest + "/lib/" + name)
    os.chmod(dest + "/lib/" + name, 0o755)


# Verweise umbiegen (Original-Pfade für resolve() vorher merken)
orig = {dest + "/lib/" + n: r for r, n in copied.items()}


def fix_with_orig(path, original, is_lib):
    args = ["install_name_tool"]
    if is_lib:
        args += ["-id", "@executable_path/../lib/" + os.path.basename(path)]
    for ref in deps(path):
        if is_system(ref):
            continue
        real = resolve(ref, original)
        if real in copied:
            args += ["-change", ref, "@executable_path/../lib/" + copied[real]]
    for rp in rpaths(path):
        args += ["-delete_rpath", rp]
    args.append(path)
    r = subprocess.run(args, capture_output=True, text=True)
    if r.returncode != 0:
        print("install_name_tool:", r.stderr.strip())


fix_with_orig(dest + "/bin/fontforge", src_bin, False)
for path, original in orig.items():
    fix_with_orig(path, original, True)

# Python-Grundbibliothek (ohne Tests, IDLE, Tk, pip …)
if python_framework:
    version_dir = os.path.dirname(python_framework)                 # …/Versions/3.X
    ver = os.path.basename(version_dir)
    stdlib = os.path.join(version_dir, "lib", "python" + ver)
    skip = {"test", "idlelib", "tkinter", "turtledemo", "ensurepip", "site-packages", "lib2to3",
            "__pycache__", "unittest", "pydoc_data", "venv", "sqlite3", "curses", "dbm", "xmlrpc"}
    shutil.copytree(stdlib, dest + "/lib/python" + ver,
                    ignore=lambda d, names: [n for n in names if n in skip or n.startswith("config-") or n.endswith(".pyc")])
    with open(dest + "/python-version", "w") as fh:
        fh.write(ver)

# Lizenz beilegen
for cand in [os.path.join(os.path.dirname(os.path.dirname(src_bin)), "share/doc/fontforge/LICENSE"),
             os.path.join(os.path.dirname(os.path.dirname(src_bin)), "LICENSE")]:
    if os.path.exists(cand):
        shutil.copy2(cand, dest + "/LICENSE-FontForge.txt")
        break
else:
    with open(dest + "/LICENSE-FontForge.txt", "w") as fh:
        fh.write("FontForge – GPLv3+ mit vielen Teilen unter BSD-Lizenz.\n"
                 "Copyright (c) 2000-2025 FontForge-Autoren. Quelltext: https://github.com/fontforge/fontforge\n")

# Signieren (alle Mach-O-Dateien einzeln, damit macOS sie in der App startet)
machos = [dest + "/bin/fontforge"] + [dest + "/lib/" + n for n in copied.values()]
for root, _, files in os.walk(dest + "/lib"):
    for f in files:
        if f.endswith(".so"):
            machos.append(os.path.join(root, f))
for m in machos:
    subprocess.run(["codesign", "--force", "-s", sign_id, m], capture_output=True)

size = subprocess.run(["du", "-sh", dest], capture_output=True, text=True).stdout.split()[0]
print(f"FontForge eingebaut: {len(copied)} Bibliotheken, {size}")
