#!/bin/bash
# Draws the README images from the app's real views, with sample content.
set -euo pipefail
cd "$(dirname "$0")/.."
bash Scripts/make-app.sh
build/WritePeek.app/Contents/MacOS/WritePeek --pictures docs/images
