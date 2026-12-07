#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
if [[ ! -d "$BUILD_DIR/Starry Night.saver" || ! -d "$BUILD_DIR/Starry Night.app" ]]; then
    "$PROJECT_DIR/Scripts/build.sh"
fi

codesign --verify --deep --strict "$BUILD_DIR/Starry Night.saver"
codesign --verify --deep --strict "$BUILD_DIR/Starry Night.app"
SAVER_PARENT="$HOME/Library/Screen Savers"
APP_PARENT="$HOME/Applications"
BACKUP_DIR="$HOME/Library/Application Support/Starry Night/Backups/$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$SAVER_PARENT" "$APP_PARENT"
for SPEC in saver app; do
    if [[ "$SPEC" == saver ]]; then
        NAME="Starry Night.saver"
        PARENT="$SAVER_PARENT"
    else
        NAME="Starry Night.app"
        PARENT="$APP_PARENT"
    fi
    TARGET="$PARENT/$NAME"
    STAGED="$(mktemp -d "$PARENT/.starrynight-install.XXXXXX")"
    ditto "$BUILD_DIR/$NAME" "$STAGED/$NAME"
    xattr -dr com.apple.quarantine "$STAGED/$NAME" 2>/dev/null || true
    codesign --verify --deep --strict "$STAGED/$NAME"
    if [[ -e "$TARGET" ]]; then
        mkdir -p "$BACKUP_DIR"
        mv "$TARGET" "$BACKUP_DIR/$NAME"
    fi
    if ! mv "$STAGED/$NAME" "$TARGET"; then
        if [[ -e "$BACKUP_DIR/$NAME" ]]; then
            mv "$BACKUP_DIR/$NAME" "$TARGET"
        fi
        rmdir "$STAGED" || true
        echo "Could not install $NAME; the previous version was restored." >&2
        exit 1
    fi
    rmdir "$STAGED"
    echo "Installed: $TARGET"
done
if [[ -d "$BACKUP_DIR" ]]; then
    echo "Previous installation saved: $BACKUP_DIR"
fi
echo "Choose Starry Night in System Settings → Screen Saver."
