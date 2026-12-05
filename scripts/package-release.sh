#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-1.0.0}"
ARCH="${ARCH:-arm64}"
OUT_DIR="$ROOT_DIR/release"

"$ROOT_DIR/scripts/build.sh"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

ZIP_NAME="SafeDisplay-v${VERSION}-${ARCH}.zip"
(cd "$ROOT_DIR/dist" && ditto -c -k --sequesterRsrc --keepParent SafeDisplay.app "$OUT_DIR/$ZIP_NAME")

CLI_TAR="safedisplay-cli-v${VERSION}-${ARCH}.tar.gz"
(cd "$ROOT_DIR/dist" && tar -czf "$OUT_DIR/$CLI_TAR" safedisplay)

echo ""
echo "=== Release Artifacts ==="
shasum -a 256 "$OUT_DIR/$ZIP_NAME" "$OUT_DIR/$CLI_TAR"
