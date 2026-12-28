#!/bin/bash
# Builds "Open Island.app" (in ./build/app.noindex), OpenIsland.dmg and OpenIsland.zip into ./build.
#
#   ./build.sh                 signed with your free Apple Development certificate if you have
#                              one (macOS then keeps Open Island's permissions across rebuilds),
#                              otherwise ad-hoc
#   SIGN_IDENTITY=- ./build.sh force ad-hoc signing
#   SIGN_IDENTITY="Apple Development: you@example.com (TEAMID)" ./build.sh
#                              sign with a specific certificate
#   ./build.sh --install       also move it to /Applications and launch it (the .dmg and .zip stay)
set -euo pipefail

VERSION="${VERSION:-1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
# Folders ending in .noindex are skipped by Spotlight, so these copies never show up in
# Launchpad or Spotlight beside the one in /Applications.
APP_DIR="$OUT/app.noindex"
APP="$APP_DIR/Open Island.app"
# An ad-hoc signature changes with every build, so macOS forgets permissions each time;
# a certificate's signature stays the same.
DEFAULT_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ { print $2; exit }')"
IDENTITY="${SIGN_IDENTITY:-${DEFAULT_IDENTITY:--}}"

echo "==> Compiling Open Island (release, arm64)"
swift build --package-path "$ROOT" -c release --arch arm64
BIN_DIR="$(swift build --package-path "$ROOT" -c release --arch arm64 --show-bin-path)"

echo "==> Compiling Now Playing helper"
mkdir -p "$OUT"
clang -O2 -fobjc-arc -dynamiclib -arch arm64 -mmacosx-version-min=26.0 \
  -framework Foundation \
  "$ROOT/Helper/NowPlayingHelper.m" -o "$OUT/libIslandNowPlaying.dylib"

echo "==> Drawing app icon"
rm -rf "$OUT/AppIcon.iconset"
swift "$ROOT/Tools/make-icon.swift" "$OUT/AppIcon.iconset"
iconutil -c icns "$OUT/AppIcon.iconset" -o "$OUT/AppIcon.icns"

echo "==> Assembling Open Island.app"
rm -rf "$APP" "$OUT/Open Island.app"   # (where older builds left it)
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Island" "$APP/Contents/MacOS/Island"
cp "$OUT/libIslandNowPlaying.dylib" "$APP/Contents/Resources/"
cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
  "$ROOT/Resources/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Signing (identity: $IDENTITY)"
codesign --force --timestamp=none --sign "$IDENTITY" "$APP/Contents/Resources/libIslandNowPlaying.dylib"
codesign --force --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "==> Packaging OpenIsland.dmg and OpenIsland.zip"
STAGE="$OUT/dmg.noindex"
rm -rf "$STAGE" "$OUT/OpenIsland.dmg" "$OUT/OpenIsland.zip" "$OUT/Island.app" "$OUT/Island.dmg" "$OUT/Island.zip"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Open Island" -srcfolder "$STAGE" -ov -format UDZO "$OUT/OpenIsland.dmg"
rm -rf "$STAGE"
(cd "$APP_DIR" && ditto -c -k --keepParent "Open Island.app" "$OUT/OpenIsland.zip")

echo "==> Done"
echo "    $APP"
echo "    $OUT/OpenIsland.dmg"
echo "    $OUT/OpenIsland.zip"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to /Applications"
  LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  pkill -x Island 2>/dev/null || true
  # The running copy folds the island away before it quits; wait for it, or the new copy
  # would see it still running and step aside.
  for _ in $(seq 1 50); do pgrep -x Island >/dev/null || break; sleep 0.1; done
  rm -rf "/Applications/Open Island.app"
  # Moved, not copied: one copy, and macOS forgets the build folder's.
  "$LSREGISTER" -u "$APP" 2>/dev/null || true
  mv "$APP" /Applications/
  echo "    /Applications/Open Island.app"
  open "/Applications/Open Island.app"
fi
