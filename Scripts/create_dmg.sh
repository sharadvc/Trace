#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-1.0.0}"
APP_BUNDLE="$ROOT_DIR/build/Trace.app"
STAGING_DIR="$ROOT_DIR/build/dmg-staging"
DMG_PATH="$ROOT_DIR/build/Trace-${VERSION}.dmg"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "==> Trace.app not found; building first..."
    "$ROOT_DIR/Scripts/build_app.sh"
fi

echo "==> Preparing DMG staging directory..."
rm -rf "$STAGING_DIR" "$DMG_PATH"
mkdir -p "$STAGING_DIR"
ditto "$APP_BUNDLE" "$STAGING_DIR/Trace.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Creating compressed macOS disk image ($DMG_PATH)..."
hdiutil create \
    -volname "Trace ${VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

rm -rf "$STAGING_DIR"
shasum -a 256 "$DMG_PATH"
echo "==> DMG ready: $DMG_PATH"
