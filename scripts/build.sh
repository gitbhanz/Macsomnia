#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
export CLANG_MODULE_CACHE_PATH="$PROJECT_ROOT/.build/clang-cache"
SWIFT_ARGS=(--disable-sandbox --cache-path "$PROJECT_ROOT/.build/cache" --config-path "$PROJECT_ROOT/.build/config" --security-path "$PROJECT_ROOT/.build/security")
swift build "${SWIFT_ARGS[@]}" -c release
BIN_DIR="$(swift build "${SWIFT_ARGS[@]}" -c release --show-bin-path)"
APP="$PROJECT_ROOT/dist/Macsomnia.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/Helpers"
cp "$BIN_DIR/Macsomnia" "$APP/Contents/MacOS/Macsomnia"
cp "$BIN_DIR/MacsomniaHelper" "$APP/Contents/Library/Helpers/MacsomniaHelper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/make-icon.swift "$PROJECT_ROOT/.build/AppIcon.iconset"
iconutil -c icns "$PROJECT_ROOT/.build/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - --options runtime --identifier local.macsomnia.helper "$APP/Contents/Library/Helpers/MacsomniaHelper"
codesign --force --sign - --options runtime "$APP"
codesign --verify --deep --strict "$APP"
printf 'Built: %s\n' "$APP"
