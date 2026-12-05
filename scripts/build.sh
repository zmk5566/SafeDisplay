#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/SafeDisplay.app"
CLI_BIN="$DIST_DIR/safedisplay"
SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="${ARCH:-arm64}"

rm -rf "$BUILD_DIR" "$APP_BUNDLE" "$CLI_BIN"
mkdir -p "$BUILD_DIR" "$DIST_DIR" "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "[1/5] Compiling shared Objective-C display engine (DisplayBridge.m)..."
clang -c -fobjc-arc -O2 -arch "$ARCH" \
    -isysroot "$SDK_PATH" \
    -mmacosx-version-min=14.0 \
    "$ROOT_DIR/Sources/Core/DisplayBridge.m" \
    -o "$BUILD_DIR/DisplayBridge.o"

echo "[2/5] Compiling headless CLI binary (safedisplay)..."
swiftc -O -target "${ARCH}-apple-macosx14.0" \
    -sdk "$SDK_PATH" \
    -import-objc-header "$ROOT_DIR/Sources/Core/DisplayBridge.h" \
    "$ROOT_DIR/Sources/Core/Localization.swift" \
    "$ROOT_DIR/Sources/Core/Models.swift" \
    "$ROOT_DIR/Sources/CLI/main.swift" \
    "$BUILD_DIR/DisplayBridge.o" \
    -framework Foundation \
    -framework CoreGraphics \
    -framework ColorSync \
    -framework QuartzCore \
    -framework IOKit \
    -o "$CLI_BIN"

echo "[3/5] Compiling macOS GUI app (SafeDisplay.app)..."
swiftc -O -target "${ARCH}-apple-macosx14.0" \
    -sdk "$SDK_PATH" \
    -import-objc-header "$ROOT_DIR/Sources/Core/DisplayBridge.h" \
    "$ROOT_DIR/Sources/Core/Localization.swift" \
    "$ROOT_DIR/Sources/Core/Models.swift" \
    "$ROOT_DIR/Sources/App/DisplayManager.swift" \
    "$ROOT_DIR/Sources/App/ContentView.swift" \
    "$ROOT_DIR/Sources/App/SafeDisplayApp.swift" \
    "$BUILD_DIR/DisplayBridge.o" \
    -framework Cocoa \
    -framework SwiftUI \
    -framework CoreGraphics \
    -framework QuartzCore \
    -framework IOKit \
    -framework UniformTypeIdentifiers \
    -o "$APP_BUNDLE/Contents/MacOS/SafeDisplay"

echo "[4/5] Bundling Resources and embedding CLI inside SafeDisplay.app..."
mkdir -p "$APP_BUNDLE/Contents/Resources/bin"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/Resources/clean-1080p-8bit-hdmi14.edid" "$APP_BUNDLE/Contents/Resources/"
cp "$CLI_BIN" "$APP_BUNDLE/Contents/Resources/bin/safedisplay"

echo "[5/5] Ad-hoc signing binaries..."
codesign --force --sign - "$CLI_BIN"
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Build complete:"
ls -lh "$CLI_BIN" "$APP_BUNDLE/Contents/MacOS/SafeDisplay"
