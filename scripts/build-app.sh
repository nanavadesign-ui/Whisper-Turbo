#!/bin/bash
# Builds WhisperTurbo.app from the SwiftPM package and signs it.
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Whisper Turbo"
EXECUTABLE="WhisperTurbo"
BUILD_DIR=".build/release"
APP="build/${APP_NAME}.app"

echo "==> Building release"
swift build -c release

if [ ! -f "${BUILD_DIR}/${EXECUTABLE}" ]; then
    echo "Binary not found: ${BUILD_DIR}/${EXECUTABLE}" >&2
    exit 1
fi

echo "==> Assembling bundle ${APP}"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${APP}/Contents/Frameworks"

cp "${BUILD_DIR}/${EXECUTABLE}" "${APP}/Contents/MacOS/${EXECUTABLE}"
cp Resources/Info.plist "${APP}/Contents/Info.plist"
cp Resources/AppIcon.icns "${APP}/Contents/Resources/AppIcon.icns"

if [ -d "Resources/Art" ]; then
    mkdir -p "${APP}/Contents/Resources/Art"
    cp Resources/Art/*.png "${APP}/Contents/Resources/Art/"
fi

# Resource bundles of SwiftPM dependencies (if any) must sit next to the binary.
for bundle in "${BUILD_DIR}"/*.bundle; do
    [ -e "$bundle" ] || continue
    cp -R "$bundle" "${APP}/Contents/Resources/"
done

# Dynamic libraries of SwiftPM dependencies.
for dylib in "${BUILD_DIR}"/*.dylib; do
    [ -e "$dylib" ] || continue
    cp "$dylib" "${APP}/Contents/Frameworks/"
done

# A stable signature keeps the permissions macOS granted across rebuilds.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(.*\)".*/\1/p' | head -1)"
if [ -z "${IDENTITY}" ]; then
    echo "==> No certificate found, signing ad hoc (permissions must be granted again after every build)"
    IDENTITY="-"
fi

echo "==> Signing identity: ${IDENTITY}"
codesign --force --deep --sign "${IDENTITY}" "${APP}"
codesign --verify --verbose=2 "${APP}"

echo "==> Done: ${APP}"
echo "Run: open \"${APP}\""
