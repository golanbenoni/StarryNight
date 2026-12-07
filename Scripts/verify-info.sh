#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$PROJECT_DIR/build"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macos13.0" -module-name StarryNightInfoVerification \
    "$PROJECT_DIR/Sources/Shared/NightInfoData.swift" "$PROJECT_DIR/Sources/Tools/VerifyInfoData.swift" \
    -framework AppKit -framework CoreLocation -framework EventKit \
    -o "$PROJECT_DIR/build/VerifyInfoData"
"$PROJECT_DIR/build/VerifyInfoData"
xcrun swiftc -swift-version 5 -O -parse-as-library \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macos13.0" -module-name StarryNightCalendarVerification \
    "$PROJECT_DIR/Sources/Shared/NightInfoData.swift" "$PROJECT_DIR/Sources/Tools/VerifyCalendarSelection.swift" \
    -framework AppKit -framework CoreLocation -framework EventKit \
    -o "$PROJECT_DIR/build/VerifyCalendarSelection"
"$PROJECT_DIR/build/VerifyCalendarSelection"
