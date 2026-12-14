#!/bin/zsh
# Regenerates docs/*.png by rendering the real UI with sample data (no permissions,
# hardware or real settings involved).
set -euo pipefail
cd "$(dirname "$0")/.."
./build.sh
build/MXRemap.app/Contents/MacOS/MXRemap --snapshot docs
