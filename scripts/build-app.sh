#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/MetaScope.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Building MetaScope (release)..."
cd "$ROOT_DIR"
CACHE_DIR="${CLANG_MODULE_CACHE_PATH:-/tmp/metascope-cache}"
mkdir -p "$CACHE_DIR"
export CLANG_MODULE_CACHE_PATH="$CACHE_DIR"

SWIFT_FLAGS=()
if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]]; then
    SWIFT_FLAGS+=(--disable-sandbox --cache-path "$CACHE_DIR")
fi

swift build -c release "${SWIFT_FLAGS[@]}"

BIN_PATH="$(swift build -c release "${SWIFT_FLAGS[@]}" --show-bin-path)/MetaScope"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/MetaScope"
chmod +x "$MACOS_DIR/MetaScope"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "==> Generating macOS app icon..."
swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "==> Ad-hoc signing MetaScope.app..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo ""
echo "Built native macOS app bundle:"
echo "  $APP_BUNDLE"
echo ""
echo "To install to /Applications:"
echo "  cp -R \"$APP_BUNDLE\" /Applications/"
echo "To launch right now:"
echo "  open \"$APP_BUNDLE\""
