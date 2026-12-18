#!/bin/bash
# Builds FileOne and wraps it in build/King.app, embedding Sparkle.framework for self-updates.
# Every successful build bumps the patch version in Resources/Info.plist (MAJOR.MINOR.PATCH, 1.0.1 → 1.0.2).
# CFBundleVersion is kept equal to it, so the app shows a single version everywhere.
#
# Usage: scripts/bundle.sh [debug|release]
#        VERSION=1.2.0 scripts/bundle.sh       # set the version explicitly (used by releases / CI)
#        UNIVERSAL=1 scripts/bundle.sh         # build arm64 + x86_64 and merge with lipo
#        SIGN_IDENTITY="..." scripts/bundle.sh # codesign identity; default: "King Self Signed" if it is
#                                              # in the keychain, otherwise ad-hoc ("-")
# See spec/release-update.md.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
APP="build/King.app"

# --- Build -----------------------------------------------------------------------------------------
if [ "${UNIVERSAL:-0}" = "1" ]; then
  # Per-triple builds + lipo work with plain Command Line Tools (the multi --arch mode needs Xcode).
  BINS=()
  for ARCH in arm64 x86_64; do
    TRIPLE="$ARCH-apple-macosx26.0"
    swift build -c "$CONFIG" --triple "$TRIPLE"
    BINS+=("$(swift build -c "$CONFIG" --triple "$TRIPLE" --show-bin-path)")
  done
  BIN="${BINS[0]}"
  mkdir -p build
  lipo -create "${BINS[0]}/FileOne" "${BINS[1]}/FileOne" -output build/FileOne-universal
  EXE=build/FileOne-universal
else
  swift build -c "$CONFIG"
  BIN="$(swift build -c "$CONFIG" --show-bin-path)"
  EXE="$BIN/FileOne"
fi

# --- Version (only after the compile succeeded) ---------------------------------------------------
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

# --- Assemble --------------------------------------------------------------------------------------
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$EXE" "$APP/Contents/MacOS/King"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Web surfaces: md-editor, code-editor, board, tokens.json (built from web/ with `npm run build`).
cp -R Resources/Web "$APP/Contents/Resources/Web"
# Copy SwiftPM resource bundles, if any.
find "$BIN" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;
# Sparkle ships as a universal binary framework; ditto keeps its symlinks intact.
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# --- Sign (inside out; no --deep) -----------------------------------------------------------------
if [ -z "${SIGN_IDENTITY:-}" ]; then
  if security find-identity -p codesigning 2>/dev/null | grep -q '"King Self Signed"'; then
    SIGN_IDENTITY="King Self Signed"
  else
    SIGN_IDENTITY="-"
  fi
fi
SIGN=(codesign --force --sign "$SIGN_IDENTITY")
# Hardened runtime only with a real Developer ID: with a self-signed cert it would trip library
# validation (no Team ID) and refuse to load Sparkle.framework.
case "$SIGN_IDENTITY" in "Developer ID"*) SIGN+=(--options runtime --timestamp) ;; esac
SPK="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for XPC in "$SPK"/XPCServices/*.xpc; do
  [ -e "$XPC" ] && "${SIGN[@]}" --preserve-metadata=entitlements "$XPC"
done
"${SIGN[@]}" "$SPK/Autoupdate"
"${SIGN[@]}" "$SPK/Updater.app"
"${SIGN[@]}" "$APP/Contents/Frameworks/Sparkle.framework"
"${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"

echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/King"), signed: $SIGN_IDENTITY)"
echo "Version $NEW_VER  ← was $OLD_VER"
