#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> 1. Generando fondo retina..."
swift scripts/create_dmg_background.swift

DMG_RW="/tmp/fresco_rw.dmg"
DMG_FINAL="$HOME/Documents/Fresco.dmg"
VOL_NAME="Fresco"
MOUNT_DIR="/Volumes/$VOL_NAME"

echo "==> 2. Limpiando montajes previos..."
hdiutil detach "$MOUNT_DIR" -force 2>/dev/null || true
rm -f "$DMG_RW"

echo "==> 3. Creando imagen temporal..."
hdiutil create -size 50m -fs HFS+ -volname "$VOL_NAME" -ov "$DMG_RW"

echo "==> 4. Montando imagen..."
hdiutil attach "$DMG_RW" -readwrite -mountpoint "$MOUNT_DIR"

echo "==> 5. Copiando archivos y recursos..."
cp -R "Fresco.app" "$MOUNT_DIR/Fresco.app"
ln -s /Applications "$MOUNT_DIR/Applications"

mkdir -p "$MOUNT_DIR/.background"
cp "scripts/dmg_background.png" "$MOUNT_DIR/.background/background.png"

if [[ -f "AppIcon.icns" ]]; then
  cp "AppIcon.icns" "$MOUNT_DIR/.VolumeIcon.icns"
  SetFile -a C "$MOUNT_DIR" || true
fi

echo "==> 6. Posicionando iconos con Finder y guardando .DS_Store de forma limpia..."
osascript <<EOF
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {300, 150, 960, 530}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 110
        try
            set background picture of theViewOptions to POSIX file "$MOUNT_DIR/.background/background.png"
        end try
        delay 1
        set position of item "Fresco.app" of container window to {160, 200}
        set position of item "Applications" of container window to {500, 200}
        delay 1
        close container window
        delay 2
    end tell
end tell
EOF

echo "==> 7. Sincronizando y expulsando..."
sync
SetFile -a V "$MOUNT_DIR/.background" || true
sleep 2
hdiutil detach "$MOUNT_DIR"

echo "==> 8. Creando DMG final comprimido..."
rm -f "$DMG_FINAL"
hdiutil convert "$DMG_RW" -format UDZO -imagekey zlib-level=9 -o "$DMG_FINAL"
rm -f "$DMG_RW"

echo "==> ¡Listo! Instalador perfecto en:"
ls -lh "$DMG_FINAL"
