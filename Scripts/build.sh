#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
mkdir -p "$BUILD_DIR"
STAGING_DIR="$(mktemp -d "$BUILD_DIR/.staging.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

if [[ "${1:-}" == "--native" ]]; then
    ARCHS=("$(uname -m)")
elif [[ $# -eq 0 ]]; then
    ARCHS=(arm64 x86_64)
else
    echo "Usage: $0 [--native]" >&2
    exit 2
fi

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
SAVER="$STAGING_DIR/Starry Night.saver"
APP="$STAGING_DIR/Starry Night.app"
mkdir -p "$SAVER/Contents/MacOS" "$SAVER/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$PROJECT_DIR/Resources/Saver-Info.plist" "$SAVER/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/App-Info.plist" "$APP/Contents/Info.plist"
for RESOURCE in "$PROJECT_DIR"/Resources/Scene-*.png "$PROJECT_DIR"/Resources/thumbnail*.png; do
    cp "$RESOURCE" "$SAVER/Contents/Resources/"
    cp "$RESOURCE" "$APP/Contents/Resources/"
done

echo "Compiling the full-resolution Metal scenery…"
xcrun --sdk macosx metal -std=metal3.0 -mmacosx-version-min=13.0 \
    -I "$PROJECT_DIR/Sources/Shared" \
    -c "$PROJECT_DIR/Sources/Shared/NightScene.metal" -o "$STAGING_DIR/NightScene.air"
xcrun --sdk macosx metallib "$STAGING_DIR/NightScene.air" -o "$STAGING_DIR/default.metallib"
cp "$STAGING_DIR/default.metallib" "$SAVER/Contents/Resources/"
cp "$STAGING_DIR/default.metallib" "$APP/Contents/Resources/"

if [[ "${STARRY_NIGHT_VERIFY_GENERATED_ASSETS:-0}" == "1" ]]; then
echo "Verifying the ship registry markings…"
xcrun swift "$PROJECT_DIR/Scripts/make-registry.swift" "$STAGING_DIR/RegistryAtlas.png"
if ! cmp -s "$STAGING_DIR/RegistryAtlas.png" "$PROJECT_DIR/Resources/RegistryAtlas.png"; then
    echo "The generated registry atlas differs from Resources/RegistryAtlas.png. Regenerate the reviewed resource before building." >&2
    exit 1
fi
cp "$STAGING_DIR/RegistryAtlas.png" "$SAVER/Contents/Resources/"
cp "$STAGING_DIR/RegistryAtlas.png" "$APP/Contents/Resources/"

echo "Drawing the Prancing Pony sign…"
xcrun swift "$PROJECT_DIR/Scripts/make-pony-sign.swift" "$STAGING_DIR/PrancingPonySign.png"
if ! cmp -s "$STAGING_DIR/PrancingPonySign.png" "$PROJECT_DIR/Resources/PrancingPonySign.png"; then
    echo "The generated pony sign differs from Resources/PrancingPonySign.png. Regenerate the reviewed resource before building." >&2
    exit 1
fi
cp "$STAGING_DIR/PrancingPonySign.png" "$SAVER/Contents/Resources/"
cp "$STAGING_DIR/PrancingPonySign.png" "$APP/Contents/Resources/"
else
echo "Bundling the reviewed ship markings and inn sign…"
for RESOURCE in RegistryAtlas.png PrancingPonySign.png; do
    cp "$PROJECT_DIR/Resources/$RESOURCE" "$STAGING_DIR/$RESOURCE"
    cp "$PROJECT_DIR/Resources/$RESOURCE" "$SAVER/Contents/Resources/"
    cp "$PROJECT_DIR/Resources/$RESOURCE" "$APP/Contents/Resources/"
done
fi

echo "Bundling the Prancing Pony material atlas…"
MATERIALS="$PROJECT_DIR/Resources/PonyMaterials.png"
if [[ ! -f "$MATERIALS" ]]; then
    echo "Missing Resources/PonyMaterials.png. Restore the reviewed material atlas before building." >&2
    exit 1
fi
MATERIAL_WIDTH="$(sips -g pixelWidth "$MATERIALS" | awk '/pixelWidth:/{print $2}')"
MATERIAL_HEIGHT="$(sips -g pixelHeight "$MATERIALS" | awk '/pixelHeight:/{print $2}')"
if [[ ! "$MATERIAL_WIDTH" =~ ^[0-9]+$ || ! "$MATERIAL_HEIGHT" =~ ^[0-9]+$ ]] \
    || (( MATERIAL_WIDTH < 2 || MATERIAL_HEIGHT < 2 || MATERIAL_WIDTH % 2 != 0 || MATERIAL_HEIGHT % 2 != 0 )); then
    echo "Resources/PonyMaterials.png must decode as an evenly divided 2 × 2 material atlas." >&2
    exit 1
fi
cp "$MATERIALS" "$STAGING_DIR/PonyMaterials.png"
cp "$STAGING_DIR/PonyMaterials.png" "$SAVER/Contents/Resources/"
cp "$STAGING_DIR/PonyMaterials.png" "$APP/Contents/Resources/"

echo "Bundling the snow-covered woodland atlas…"
NARNIA_TREES="$PROJECT_DIR/Resources/NarniaTrees.png"
if [[ ! -f "$NARNIA_TREES" ]]; then
    echo "Missing Resources/NarniaTrees.png. Restore the woodland atlas before building." >&2
    exit 1
fi
cp "$NARNIA_TREES" "$STAGING_DIR/NarniaTrees.png"
cp "$STAGING_DIR/NarniaTrees.png" "$SAVER/Contents/Resources/"
cp "$STAGING_DIR/NarniaTrees.png" "$APP/Contents/Resources/"

echo "Bundling the Hill Valley material atlas…"
cp "$PROJECT_DIR/Resources/HillValleyMaterials.png" "$STAGING_DIR/HillValleyMaterials.png"
cp "$STAGING_DIR/HillValleyMaterials.png" "$SAVER/Contents/Resources/"
cp "$STAGING_DIR/HillValleyMaterials.png" "$APP/Contents/Resources/"

SHARED=("$PROJECT_DIR"/Sources/Shared/*.swift)
SAVER_SOURCES=("$PROJECT_DIR"/Sources/Saver/*.swift)
APP_SOURCES=("$PROJECT_DIR"/Sources/App/*.swift)
FRAMEWORKS=(-framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore -framework CoreLocation -framework EventKit)
SAVER_BINARIES=()
APP_BINARIES=()
for ARCH in "${ARCHS[@]}"; do
    echo "Building the Mac screensaver and preview app ($ARCH)…"
    SAVER_BINARY="$STAGING_DIR/StarryNight-$ARCH"
    APP_BINARY="$STAGING_DIR/StarryNightPreview-$ARCH"
    xcrun swiftc -swift-version 5 -O -parse-as-library -sdk "$SDK_PATH" \
        -target "$ARCH-apple-macos13.0" -module-name StarryNight -emit-library \
        "${SHARED[@]}" "${SAVER_SOURCES[@]}" "${FRAMEWORKS[@]}" -o "$SAVER_BINARY"
    xcrun swiftc -swift-version 5 -O -parse-as-library -sdk "$SDK_PATH" \
        -target "$ARCH-apple-macos13.0" -module-name StarryNightPreview \
        "${SHARED[@]}" "${APP_SOURCES[@]}" "${FRAMEWORKS[@]}" -o "$APP_BINARY"
    SAVER_BINARIES+=("$SAVER_BINARY")
    APP_BINARIES+=("$APP_BINARY")
done
xcrun lipo -create "${SAVER_BINARIES[@]}" -output "$SAVER/Contents/MacOS/StarryNight"
xcrun lipo -create "${APP_BINARIES[@]}" -output "$APP/Contents/MacOS/StarryNightPreview"

echo "Creating the app icon…"
xcrun swift "$PROJECT_DIR/Scripts/make-icon.swift" "$STAGING_DIR/AppIcon.iconset"
xcrun iconutil -c icns "$STAGING_DIR/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp "$APP/Contents/Resources/AppIcon.icns" "$SAVER/Contents/Resources/AppIcon.icns"

codesign --force --sign - --timestamp=none "$SAVER"
ditto "$SAVER" "$APP/Contents/Resources/Starry Night.saver"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$SAVER"
codesign --verify --deep --strict "$APP"

# Replace only artifacts this script owns, after both builds and signatures succeed.
rm -rf "$BUILD_DIR/Starry Night.saver" "$BUILD_DIR/Starry Night.app"
mv "$SAVER" "$BUILD_DIR/Starry Night.saver"
mv "$APP" "$BUILD_DIR/Starry Night.app"
cp "$STAGING_DIR/RegistryAtlas.png" "$BUILD_DIR/RegistryAtlas.png"
cp "$STAGING_DIR/PrancingPonySign.png" "$BUILD_DIR/PrancingPonySign.png"
cp "$STAGING_DIR/PonyMaterials.png" "$BUILD_DIR/PonyMaterials.png"
cp "$STAGING_DIR/NarniaTrees.png" "$BUILD_DIR/NarniaTrees.png"
cp "$STAGING_DIR/HillValleyMaterials.png" "$BUILD_DIR/HillValleyMaterials.png"
echo "Built: $BUILD_DIR/Starry Night.app"
echo "Built: $BUILD_DIR/Starry Night.saver"
