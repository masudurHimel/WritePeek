#!/bin/bash
# Builds build/WritePeek.app and signs it for this Mac only.
# Usage: bash Scripts/make-app.sh [--universal] [--install]
#   --universal  make one app for both Apple silicon and Intel, as the downloads are
#   --install    copy the result to /Applications and open it
# Each new build has a new signature, so macOS asks for its permission again after an install.
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=no
INSTALL=no
for option in "$@"; do
    case "$option" in
        --universal) UNIVERSAL=yes ;;
        --install) INSTALL=yes ;;
        *) echo "Unknown option: $option" >&2; exit 1 ;;
    esac
done

VERSION="$(tr -d '[:space:]' < VERSION)"
APP="build/WritePeek.app"

# The 27.3 SDK needs a SwiftUI part that comes only with Xcode, so without Xcode the 26.5 one is used.
OLDER=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
if [[ "$(xcode-select -p)" == *CommandLineTools* && -d "$OLDER" ]]; then export SDKROOT="$OLDER"; fi

if [[ $UNIVERSAL == yes ]]; then
    BINARY=.build/WritePeek-universal
    swift build -c release --arch arm64
    swift build -c release --arch x86_64
    lipo -create -output "$BINARY" \
        "$(swift build -c release --arch arm64 --show-bin-path)/WritePeek" \
        "$(swift build -c release --arch x86_64 --show-bin-path)/WritePeek"
else
    BINARY=.build/release/WritePeek
    swift build -c release
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/WritePeek"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/WritePeek.icns Resources/polish.md "$APP/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
codesign --force -s - "$APP"
echo "Built $APP ($VERSION)"

if [[ $INSTALL == yes ]]; then
    pkill -x WritePeek 2>/dev/null || true
    while pgrep -xq WritePeek; do sleep 0.2; done
    sleep 1 # macOS needs a moment before it opens the app again
    rm -rf /Applications/WritePeek.app
    cp -R "$APP" /Applications/WritePeek.app
    open /Applications/WritePeek.app
    echo "Installed /Applications/WritePeek.app"
fi
