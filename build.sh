#!/bin/sh
# Compila e instala en ~/Applications. Sin dependencias de terceros.
set -eu
cd "$(dirname "$0")"
APP="build/Aethryon Driver.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS"
swiftc -O -target arm64-apple-macos14.0 -o "$APP/Contents/MacOS/aethryon-driver" Sources/*.swift
mkdir -p "$APP/Contents/Resources" && cp Assets/AppIcon.icns "Assets/menubar@2x.png" "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>mx.rauvia.aethryon-driver</string>
<key>CFBundleName</key><string>Aethryon Driver</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>aethryon-driver</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.81.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>Para listar y leer Descargas cuando lo autorices.</string>
<key>NSAppleEventsUsageDescription</key><string>Para leer y crear documentos con Word, Excel y PowerPoint cuando lo autorices.</string>
</dict></plist>
PL
# Con un certificado local estable los permisos de macOS sobreviven a las recompilaciones.
IDENTITY="Aethryon Local"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"; echo "Firmado con $IDENTITY"
else
  codesign --force --sign - "$APP"; echo "Firma ad-hoc: habrá que volver a dar los permisos"
fi
if [ "${1:-}" = "install" ]; then
  mkdir -p "$HOME/Applications" "$HOME/.local/bin"
  pkill -f "Contents/MacOS/aethryon-driver$" 2>/dev/null || true
  rm -rf "$HOME/Applications/Aethryon Driver.app"
  cp -R "$APP" "$HOME/Applications/"
  ln -sf "$HOME/Applications/Aethryon Driver.app/Contents/MacOS/aethryon-driver" "$HOME/.local/bin/aethryon-driver"
  echo "Instalado en ~/Applications/Aethryon Driver.app"
fi
