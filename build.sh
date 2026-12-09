#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DERIVED="${HOME}/Library/Developer/Glass7Zip/build"
DEST="${HOME}/Applications/Glass7Zip.app"
OPEN_AFTER=0

for arg in "$@"; do
    case "$arg" in
        --open) OPEN_AFTER=1 ;;
    esac
done

xcodegen generate --spec "$ROOT/project.yml" --project "$ROOT"

xcodebuild \
    -project "$ROOT/Glass7Zip.xcodeproj" \
    -scheme Glass7Zip \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    build

BUILT="$DERIVED/Build/Products/Release/Glass7Zip.app"
mkdir -p "${HOME}/Applications"
rm -rf "$DEST"
ditto "$BUILT" "$DEST"
echo "Installed $DEST"

if [[ "$OPEN_AFTER" -eq 1 ]]; then
    pkill -x Glass7Zip 2>/dev/null || true
    open "$DEST"
fi
