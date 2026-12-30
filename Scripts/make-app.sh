#!/bin/bash
# Builds build/WritePeek.app and signs it for this Mac only.
# Usage: bash Scripts/make-app.sh [--install]
#   --install    copy the result to /Applications and open it
# Each new build has a new signature, so macOS asks for Accessibility again after an install.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(tr -d '[:space:]' < VERSION)"
APP="build/WritePeek.app"

# The 27.3 SDK needs a SwiftUI part that comes only with Xcode, so without Xcode the 26.5 one is used.
OLDER=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
if [[ "$(xcode-select -p)" == *CommandLineTools* && -d "$OLDER" ]]; then export SDKROOT="$OLDER"; fi

swift build -c release
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/WritePeek "$APP/Contents/MacOS/WritePeek"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/WritePeek.icns Resources/polish.md "$APP/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
codesign --force -s - "$APP"
echo "Built $APP ($VERSION)"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x WritePeek 2>/dev/null || true
    while pgrep -xq WritePeek; do sleep 0.2; done
    sleep 1 # macOS needs a moment before it opens the app again
    rm -rf /Applications/WritePeek.app
    cp -R "$APP" /Applications/WritePeek.app
    open /Applications/WritePeek.app
    echo "Installed /Applications/WritePeek.app"
fi
