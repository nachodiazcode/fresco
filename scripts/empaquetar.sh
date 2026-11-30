#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
BIN=".build/release/Fresco"
if [[ ! -x "$BIN" ]]; then
  BIN=".build/out/Products/Release/Fresco"
fi
APP="Fresco.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Fresco"
RES="$(dirname "$BIN")/Fresco_FrescoCore.bundle"
if [[ ! -d "$RES" ]]; then
  echo "falta Fresco_FrescoCore.bundle junto al binario" >&2
  exit 1
fi
cp -R "$RES" "$APP/Contents/Resources/Fresco_FrescoCore.bundle"
cp Info.plist "$APP/Contents/Info.plist"
if [[ -f "AppIcon.icns" ]]; then
  cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --deep -s - --entitlements Entitlements.plist -r='designated => identifier "cl.ignacio.fresco"' "$APP"
echo "listo: $APP"

# Actualizar en /Applications
if [[ -w "/Applications" || -w "/Applications/Fresco.app" ]]; then
  echo "Actualizando /Applications/Fresco.app..."
  rm -rf "/Applications/Fresco.app"
  cp -a "$APP" "/Applications/Fresco.app"
  xattr -cr "/Applications/Fresco.app" 2>/dev/null || true
fi

# Empaquetar DMG en Documents
echo "Creando instalador DMG con icono..."
DMG_TEMP="/tmp/fresco_dmg_staging"
rm -rf "$DMG_TEMP"
mkdir -p "$DMG_TEMP"
cp -a "$APP" "$DMG_TEMP/Fresco.app"
ln -s /Applications "$DMG_TEMP/Applications"
if [[ -f "AppIcon.icns" ]]; then
  cp AppIcon.icns "$DMG_TEMP/.VolumeIcon.icns"
  SetFile -a C "$DMG_TEMP" || true
fi
DMG_OUT="$HOME/Documents/Fresco.dmg"
rm -f "$DMG_OUT"
hdiutil create -volname "Fresco" -srcfolder "$DMG_TEMP" -ov -format UDZO "$DMG_OUT"
rm -rf "$DMG_TEMP"
echo "Instalador DMG listo en: $DMG_OUT"
