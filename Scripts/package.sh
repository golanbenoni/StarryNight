#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
"$PROJECT_DIR/Scripts/build.sh"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PROJECT_DIR/Resources/App-Info.plist")"
if [[ ! "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z._-]*$ ]]; then
    echo "The app version cannot be used in an archive filename: $VERSION" >&2
    exit 1
fi
DIST_DIR="$PROJECT_DIR/dist"
mkdir -p "$DIST_DIR"
PACKAGE_DIR="$(mktemp -d "$DIST_DIR/.package.XXXXXX")"
trap 'rm -rf "$PACKAGE_DIR"' EXIT
mkdir -p "$PACKAGE_DIR/Starry Night"
ditto "$PROJECT_DIR/build/Starry Night.app" "$PACKAGE_DIR/Starry Night/Starry Night.app"
ditto "$PROJECT_DIR/build/Starry Night.saver" "$PACKAGE_DIR/Starry Night/Starry Night.saver"
cp "$PROJECT_DIR/README.md" "$PACKAGE_DIR/Starry Night/Read Me.md"
# Keep the guide's relative artwork and provenance links usable after unzipping.
mkdir -p "$PACKAGE_DIR/Starry Night/docs/images" "$PACKAGE_DIR/Starry Night/Resources"
cp "$PROJECT_DIR/docs/images/prancing-pony.jpg" "$PROJECT_DIR/docs/images/narnia-lantern-waste.jpg" "$PROJECT_DIR/docs/images/back-to-the-future.jpg" "$PACKAGE_DIR/Starry Night/docs/images/"
cp "$PROJECT_DIR/docs/images/delorean-detail.jpg" "$PACKAGE_DIR/Starry Night/docs/images/"
cp "$PROJECT_DIR/Resources/NarniaTrees.png" "$PROJECT_DIR/Resources/NarniaTrees-prompt.txt" "$PACKAGE_DIR/Starry Night/Resources/"
cp "$PROJECT_DIR/Resources/HillValleyMaterials.png" "$PROJECT_DIR/Resources/HillValleyMaterials-prompt.txt" "$PACKAGE_DIR/Starry Night/Resources/"
ditto -c -k --sequesterRsrc --keepParent "$PACKAGE_DIR/Starry Night" "$DIST_DIR/StarryNight-$VERSION.zip"
echo "Created: $DIST_DIR/StarryNight-$VERSION.zip"
