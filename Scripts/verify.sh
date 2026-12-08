#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
mkdir -p "$BUILD_DIR"
"$PROJECT_DIR/Scripts/verify-info.sh"
mkdir -p "$BUILD_DIR/verification/preferences"
xcrun swiftc -swift-version 5 -parse-as-library \
    "$PROJECT_DIR/Sources/Shared/NightPreferences.swift" "$PROJECT_DIR/Sources/Tools/VerifyPreferences.swift" \
    -framework ScreenSaver -o "$BUILD_DIR/verification/preferences/VerifyPreferences"
"$BUILD_DIR/verification/preferences/VerifyPreferences"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/VerifyInfoOverlay.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore \
    -framework CoreLocation -framework EventKit -o "$BUILD_DIR/verify-info-overlay"
"$BUILD_DIR/verify-info-overlay"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/VerifyFramePacing.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore \
    -framework CoreLocation -framework EventKit -o "$BUILD_DIR/verify-frame-pacing"
"$BUILD_DIR/verify-frame-pacing"
echo "Checking mixed-resolution displays and cross-process presentation sessions…"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    "$PROJECT_DIR/Sources/Shared/NightDisplayTopology.swift" "$PROJECT_DIR/Sources/Tools/VerifyMultiDisplay.swift" \
    -framework AppKit -framework QuartzCore -o "$BUILD_DIR/verify-multi-display"
"$BUILD_DIR/verify-multi-display"
if [[ ! -f "$BUILD_DIR/Starry Night.app/Contents/Resources/default.metallib" ]]; then
    echo "Run Scripts/build.sh before verifying the renderer." >&2
    exit 1
fi
echo "Building the offline Metal verification tool…"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macos13.0" -module-name StarryNightVerification \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/Verify.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore -framework CoreLocation -framework EventKit \
    -o "$BUILD_DIR/VerifyNight"
cd "$PROJECT_DIR"
"$BUILD_DIR/VerifyNight" "$@"
echo "Checking the screen saver bundle, options, Retina size, and animation lifecycle…"
xcrun clang -fobjc-arc -mmacosx-version-min=13.0 \
    "$PROJECT_DIR/Sources/Tools/VerifySaver.m" \
    -framework AppKit -framework ScreenSaver -framework MetalKit \
    -o "$BUILD_DIR/VerifySaver"
"$BUILD_DIR/VerifySaver" "$BUILD_DIR/Starry Night.saver"
echo "Checking the standalone preview app…"
"$BUILD_DIR/Starry Night.app/Contents/MacOS/StarryNightPreview" --smoke-test
echo "Building test-only city lighting and warp phase checks…"
xcrun --sdk macosx metal -std=metal3.0 -mmacosx-version-min=13.0 \
    -I "$PROJECT_DIR/Sources/Shared" \
    -c "$PROJECT_DIR/Sources/Tools/VerifyPhases.metal" -o "$BUILD_DIR/PhaseVerification.air"
xcrun --sdk macosx metallib "$BUILD_DIR/PhaseVerification.air" -o "$BUILD_DIR/PhaseVerification.metallib"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macos13.0" -module-name StarryNightPhaseVerification \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/VerifyPhases.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore -framework CoreLocation -framework EventKit \
    -o "$BUILD_DIR/VerifyPhases"
"$BUILD_DIR/VerifyPhases" "$@"
echo "Checking the DeLorean and courthouse against model proportions…"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/VerifyBTTF.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore \
    -framework CoreLocation -framework EventKit -o "$BUILD_DIR/VerifyBTTF"
"$BUILD_DIR/VerifyBTTF" --library "$BUILD_DIR/PhaseVerification.metallib" \
    --output "$BUILD_DIR/verification/bttf-model" --size 1200
echo "Checking the ship markings and orthographic model views…"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macos13.0" -module-name StarryNightModelVerification \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/VerifyModel.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore -framework CoreLocation -framework EventKit \
    -o "$BUILD_DIR/VerifyModel"
"$BUILD_DIR/VerifyModel" --library "$BUILD_DIR/PhaseVerification.metallib" \
    --registry "$BUILD_DIR/Starry Night.app/Contents/Resources/RegistryAtlas.png" \
    --pony-sign "$BUILD_DIR/Starry Night.app/Contents/Resources/PrancingPonySign.png" \
    --output "$BUILD_DIR/verification/model" --size 2048 --beauty
echo "Checking the Prancing Pony sign, rain, and animation…"
python3 "$PROJECT_DIR/Sources/Tools/AuditBreeLayout.py" --root "$PROJECT_DIR" \
    --output "$BUILD_DIR/verification/bree-layout-audit.json"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macos13.0" -module-name StarryNightPonyVerification \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/VerifyPony.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore -framework CoreLocation -framework EventKit \
    -o "$BUILD_DIR/VerifyPony"
"$BUILD_DIR/VerifyPony" "$@"
echo "Checking global Display Care with scene animation frozen…"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macos13.0" -module-name StarryNightDisplayCareVerification \
    "$PROJECT_DIR"/Sources/Shared/*.swift "$PROJECT_DIR/Sources/Tools/VerifyDisplayCare.swift" \
    -framework AppKit -framework ScreenSaver -framework Metal -framework MetalKit -framework QuartzCore -framework CoreLocation -framework EventKit \
    -o "$BUILD_DIR/VerifyDisplayCare"
"$BUILD_DIR/VerifyDisplayCare" "$@"
