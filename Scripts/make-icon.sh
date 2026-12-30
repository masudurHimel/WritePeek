#!/bin/bash
# Draws the icon and packs it into Resources/WritePeek.icns. Run again only when the design changes.
set -euo pipefail
cd "$(dirname "$0")/.."

SET=".build/icon/WritePeek.iconset"
rm -rf "$SET"
mkdir -p "$SET"
swift Scripts/make-icon.swift .build/icon/WritePeek.png
for size in 16 32 128 256 512; do
    sips -z $size $size .build/icon/WritePeek.png --out "$SET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) .build/icon/WritePeek.png --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/WritePeek.icns
mkdir -p docs/images
sips -z 256 256 .build/icon/WritePeek.png --out docs/images/icon.png >/dev/null
echo "Wrote Resources/WritePeek.icns and docs/images/icon.png"
