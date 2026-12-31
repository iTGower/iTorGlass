#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="iTor"
BUILD_DIR="$PROJECT_DIR/build_output"
mkdir -p "$BUILD_DIR"

TARGETS=("arm64" "x86_64" "universal")
[ $# -gt 0 ] && TARGETS=("$1")

for TARGET_ARCH in "${TARGETS[@]}"; do
    ARCHS_VAL="$TARGET_ARCH"
    [ "$TARGET_ARCH" = "universal" ] && ARCHS_VAL="arm64 x86_64"

    ARCHIVE_PATH="$BUILD_DIR/${APP_NAME}-${TARGET_ARCH}.xcarchive"
    EXPORT_DIR="$BUILD_DIR/${TARGET_ARCH}"
    APP_BUNDLE="$EXPORT_DIR/${APP_NAME}.app"
    BG_TIFF="$BUILD_DIR/dmg_background_${TARGET_ARCH}.tiff"

    rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR" "$BG_TIFF"
    mkdir -p "$EXPORT_DIR"

    echo "🚀 [1/3] Сборка архива $APP_NAME ($TARGET_ARCH -> [$ARCHS_VAL])..."
    xcodebuild archive -project "$PROJECT_DIR/iTor.xcodeproj" -destination "generic/platform=macOS" -scheme iTor -configuration Release -archivePath "$ARCHIVE_PATH" ARCHS="$ARCHS_VAL" ONLY_ACTIVE_ARCH=NO SKIP_INSTALL=NO -quiet

    echo "📦 [2/3] Извлечение и ad-hoc подпись..."
    cp -R "$ARCHIVE_PATH/Products/Applications/${APP_NAME}.app" "$APP_BUNDLE"
    APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "1.0.7")
    DMG_PATH="$BUILD_DIR/${APP_NAME}-v${APP_VERSION}-${TARGET_ARCH}.dmg"
    rm -f "$DMG_PATH"
    codesign --force --deep --sign - "$APP_BUNDLE"

    echo "📦 [3/3] Создание .dmg..."
    swift "$PROJECT_DIR/Scripts/generate_dmg_background.swift" "$BG_TIFF" "$APP_VERSION" "$TARGET_ARCH" "$APP_BUNDLE"
    dmgbuild -s "$PROJECT_DIR/Scripts/dmg_settings.py" -D app="$APP_BUNDLE" -D background="$BG_TIFF" -D volume_name="$APP_NAME" "$APP_NAME" "$DMG_PATH"

    rm -rf "$ARCHIVE_PATH" "$BG_TIFF"
    echo "✅ Готово: $DMG_PATH"
done

shasum -a 256 "$BUILD_DIR"/*.dmg | awk -F/ '{print $1 " " $NF}' > "$BUILD_DIR/SHA256.txt"
echo "🎉 Все сборки завершены! Контрольные суммы в $BUILD_DIR/SHA256.txt"
