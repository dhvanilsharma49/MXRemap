#!/bin/zsh
# Builds build/MXRemap.app with plain swiftc (no Xcode project needed).
#   ./build.sh               native architecture only (fast, for development)
#   UNIVERSAL=1 ./build.sh   arm64 + x86_64 (for releases)
set -euo pipefail
cd "$(dirname "$0")"

APP=build/MXRemap.app
BIN="$APP/Contents/MacOS/MXRemap"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

build_arch() {  # $1 = arch, $2 = output
  swiftc -O -swift-version 5 -target "$1-apple-macos13.0" Sources/*.swift -o "$2"
}

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  mkdir -p build/tmp
  build_arch arm64  build/tmp/arm64
  build_arch x86_64 build/tmp/x86_64
  lipo -create build/tmp/arm64 build/tmp/x86_64 -output "$BIN"
  rm -rf build/tmp
else
  build_arch "$(uname -m)" "$BIN"
fi

cp Info.plist "$APP/Contents/Info.plist"
# Use the stable local identity if present (see scripts/setup-signing.sh) so macOS keeps
# Accessibility / Input Monitoring grants across rebuilds. Otherwise fall back to ad-hoc.
IDENTITY="${SIGN_IDENTITY:-MXRemap Local Signing}"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"
  echo "Signed with '$IDENTITY'"
else
  codesign --force --sign - "$APP"
  echo "Ad-hoc signed. Permissions will reset on every rebuild; run scripts/setup-signing.sh once to fix that."
fi
echo "Built $APP ($(lipo -archs "$BIN"))"
