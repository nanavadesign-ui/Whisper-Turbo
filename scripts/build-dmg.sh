#!/bin/bash
# Builds Whisper Turbo.app and packs the installer build/WhisperTurbo.dmg.
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Whisper Turbo"
APP="build/${APP_NAME}.app"
DMG_FINAL="build/WhisperTurbo.dmg"
DMG_TEMP="build/WhisperTurbo-temp.dmg"
STAGING="/tmp/whisper-turbo-dmg-staging"
BG_SRC="Resources/Promo/dmg-background.png"
MOUNT_POINT="/Volumes/${APP_NAME}"

if [ "${1:-}" = "--rebuild" ] || [ ! -d "${APP}" ]; then
    ./scripts/build-app.sh
fi

echo "==> Preparing DMG contents"
rm -rf "${STAGING}" "${DMG_TEMP}" "${DMG_FINAL}"
mkdir -p "${STAGING}/.background"

cp -R "${APP}" "${STAGING}/${APP_NAME}.app"
ln -s /Applications "${STAGING}/Applications"

if [ -f "${BG_SRC}" ]; then
    cp "${BG_SRC}" "${STAGING}/.background/dmg-background.png"
fi

echo "==> Creating temporary image"
hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${STAGING}" \
    -ov \
    -format UDRW \
    "${DMG_TEMP}" >/dev/null

if hdiutil attach -readwrite -noverify -noautoopen "${DMG_TEMP}" >/dev/null 2>&1; then
    # Finder window layout needs a GUI session; skip it on CI.
    if [ -z "${CI:-}" ] && command -v osascript >/dev/null 2>&1; then
        osascript <<EOF || echo "==> Finder not available, skipping window layout"
tell application "Finder"
    tell disk "${APP_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {120, 120, 720, 528}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 120
        if exists file ".background:dmg-background.png" then
            set background picture of viewOptions to file ".background:dmg-background.png"
        end if
        set position of item "${APP_NAME}.app" of container window to {162, 190}
        set position of item "Applications" of container window to {438, 190}
        close
        open
        update without registering applications
        delay 1
    end tell
end tell
EOF
    fi
    sync
    hdiutil detach "${MOUNT_POINT}" -quiet || hdiutil detach "${MOUNT_POINT}" -force -quiet || true
fi

echo "==> Compressing final DMG"
hdiutil convert "${DMG_TEMP}" -format UDZO -imagekey zlib-level=9 -o "${DMG_FINAL}" >/dev/null
rm -rf "${STAGING}" "${DMG_TEMP}"

echo "==> Done: ${DMG_FINAL}"
