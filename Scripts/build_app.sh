#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Trace"
BUNDLE_DIR="$ROOT_DIR/build/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
INSTALL_TO_APPS=false

for arg in "$@"; do
    if [[ "$arg" == "--install" ]]; then
        INSTALL_TO_APPS=true
    fi
done

echo "==> Building release binaries (Trace + trace-cli)..."
cd "$ROOT_DIR"
swift build -c release --product Trace
swift build -c release --product trace-cli

BIN_PATH="$ROOT_DIR/.build/release/$APP_NAME"
CLI_PATH="$ROOT_DIR/.build/release/trace-cli"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: release binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Generating custom macOS app icon..."
rm -rf "$ICONSET_DIR"
mkdir -p "$ROOT_DIR/build"
swift "$ROOT_DIR/Scripts/generate_icon.swift" "$ICONSET_DIR" "$ROOT_DIR/Resources/AppIcon-Master.png"
iconutil -c icns "$ICONSET_DIR" -o "$ROOT_DIR/build/AppIcon.icns"

echo "==> Assembling ${APP_NAME}.app bundle..."
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
if [[ -f "$CLI_PATH" ]]; then
    cp "$CLI_PATH" "$MACOS_DIR/trace-cli"
    chmod +x "$MACOS_DIR/trace-cli"
fi
cp "$ROOT_DIR/build/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "==> Ad-hoc code signing ${APP_NAME}.app..."
codesign --force --deep --sign - "$BUNDLE_DIR"
codesign --verify --deep --strict "$BUNDLE_DIR"

echo "==> Built: $BUNDLE_DIR"

if [[ "$INSTALL_TO_APPS" == "true" ]]; then
    DEST_APP="/Applications/${APP_NAME}.app"
    echo "==> Installing to $DEST_APP..."
    rm -rf "$DEST_APP"
    ditto "$BUNDLE_DIR" "$DEST_APP"
    codesign --verify --deep --strict "$DEST_APP"
    echo "==> Installed: $DEST_APP"
fi
