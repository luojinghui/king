#!/bin/bash
# Builds FileOne and wraps it in build/King.app with an ad-hoc signature.
# Every successful build bumps the patch version in Resources/Info.plist (MAJOR.MINOR.PATCH, 1.0.1 → 1.0.2).
# CFBundleVersion is kept equal to it, so the app shows a single version everywhere.
# Usage: scripts/bundle.sh [debug|release]
#        VERSION=1.2.0 scripts/bundle.sh   # set the version explicitly (new major / minor)
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
# Bump the version only after the compile succeeded.
PLIST=Resources/Info.plist
PB=/usr/libexec/PlistBuddy
OLD_VER="$("$PB" -c "Print :CFBundleShortVersionString" "$PLIST")"
if [ -n "${VERSION:-}" ]; then
  NEW_VER="$VERSION"
else
  IFS=. read -r MAJ MIN PAT <<< "$OLD_VER"
  NEW_VER="${MAJ:-1}.${MIN:-0}.$(( ${PAT:-0} + 1 ))"
fi
"$PB" -c "Set :CFBundleShortVersionString $NEW_VER" "$PLIST"
"$PB" -c "Set :CFBundleVersion $NEW_VER" "$PLIST"
APP="build/King.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/FileOne" "$APP/Contents/MacOS/King"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Web surfaces: md-editor, code-editor, board, tokens.json (built from web/ with `npm run build`).
cp -R Resources/Web "$APP/Contents/Resources/Web"
# Copy SwiftPM resource bundles, if any.
find "$BIN" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;
codesign --force --deep --sign - "$APP"
echo "Built $APP"
echo "Version $NEW_VER  ← was $OLD_VER"
