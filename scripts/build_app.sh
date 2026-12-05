#!/bin/bash
# Baut Spozfont.app (Release) nach ./build/Spozfont.app
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Spozfont
APP=build/Spozfont.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Spozfont "$APP/Contents/MacOS/Spozfont"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp Resources/convert_type1.py "$APP/Contents/Resources/"
cp Resources/typeclasses.json "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/de.lproj"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Spozfont</string>
  <key>CFBundleDevelopmentRegion</key><string>de</string>
  <key>CFBundleLocalizations</key><array><string>de</string></array>
  <key>CFBundleAllowMixedLocalizations</key><true/>
  <key>CFBundleDisplayName</key><string>Spozfont</string>
  <key>CFBundleIdentifier</key><string>local.spozfont.app</string>
  <key>CFBundleExecutable</key><string>Spozfont</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
# Feste Signatur (scripts/setup_signing.sh), damit macOS-Erlaubnisse nach neuem Bauen erhalten bleiben.
SIGN_ID="Spozfinder Signatur"
# FontForge (für „In OpenType umwandeln“) mit in die App packen – braucht: brew install fontforge
FF_SIGN="-"
security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID" && FF_SIGN="$SIGN_ID"
python3 scripts/bundle_fontforge.py "$APP" "$FF_SIGN"
if security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID"; then
  codesign --force --deep -s "$SIGN_ID" "$APP"
else
  echo "Hinweis: Ohne Zertifikat wird nur behelfsmäßig signiert – Erlaubnisse gehen bei jedem Bauen verloren."
  echo "         Einmalig ausführen: ./scripts/setup_signing.sh"
  codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
fi
echo "Fertig: $(pwd)/$APP"
