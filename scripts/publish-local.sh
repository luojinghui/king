#!/bin/bash
# Locally builds a universal King.app (arm64 + x86_64), signs it with "King Self Signed",
# packages zip/dmg + Sparkle appcast.xml, and publishes them to GitHub Releases.
# Equivalent to .github/workflows/release.yml — use when GitHub macOS runners are slow or unavailable.
#
# Usage:
#   scripts/publish-local.sh [vX.Y.Z | X.Y.Z] [--dry-run] [--overwrite]
#
# Options:
#   vX.Y.Z | X.Y.Z  Tag or version to publish (defaults to tag on HEAD, or Resources/Info.plist version)
#   --dry-run       Build, sign, package, and generate appcast.xml locally without uploading to GitHub
#   --overwrite     Update/overwrite assets if the GitHub Release for this tag already exists
#
# Auth for GitHub upload (when not --dry-run):
#   1. `gh` CLI (recommended): brew install gh && gh auth login
#   2. Or set GITHUB_TOKEN (Personal Access Token with `contents: write` / `repo` scope)
#
# Required local signing materials (see spec/release-update.md):
#   - "King Self Signed" certificate in login keychain (or SIGN_IDENTITY env)
#   - Sparkle Ed25519 private key in SPARKLE_ED_PRIVATE_KEY env or ~/.king-release/sparkle_ed25519_private.key
set -euo pipefail
cd "$(dirname "$0")/.."

TAG_ARG=""
DRY_RUN=0
OVERWRITE=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --overwrite) OVERWRITE=1 ;;
    -h|--help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    v[0-9]*.[0-9]*.[0-9]*|[0-9]*.[0-9]*.[0-9]*)
      [ -z "$TAG_ARG" ] || { echo "publish-local: multiple versions specified" >&2; exit 2; }
      TAG_ARG="$arg"
      ;;
    *)
      echo "usage: scripts/publish-local.sh [vX.Y.Z | X.Y.Z] [--dry-run] [--overwrite]" >&2
      exit 2
      ;;
  esac
done

die() { echo "publish-local: $*" >&2; exit 1; }

# --- Resolve tag & version ------------------------------------------------------------------------
PLIST=Resources/Info.plist
PLIST_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")

if [ -n "$TAG_ARG" ]; then
  TAG="v${TAG_ARG#v}"
elif HEAD_TAG="$(git describe --tags --exact-match 2>/dev/null || true)" && [ -n "$HEAD_TAG" ]; then
  TAG="$HEAD_TAG"
else
  TAG="v$PLIST_VERSION"
fi
VERSION="${TAG#v}"

[ "$VERSION" = "$PLIST_VERSION" ] || die "Tag $TAG does not match Info.plist version $PLIST_VERSION (checkout $TAG or run scripts/release.sh first)"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "Tag $TAG does not exist locally (run scripts/release.sh first)"

PRERELEASE=0
case "$VERSION" in *-*) PRERELEASE=1 ;; esac

# Derive GitHub owner/repo from origin remote.
ORIGIN_URL="$(git remote get-url origin)"
REPO_SLUG="$(echo "$ORIGIN_URL" | sed -E 's#^git@github\.com:##; s#^https?://github\.com/##; s#\.git$##')"
[ -n "$REPO_SLUG" ] && [[ "$REPO_SLUG" == */* ]] || die "Cannot parse GitHub owner/repo from origin URL: $ORIGIN_URL"
REPO_URL="https://github.com/$REPO_SLUG"

# --- Preflight: signing identity & Sparkle EdDSA key ----------------------------------------------
SIGN_IDENTITY="${SIGN_IDENTITY:-King Self Signed}"
if ! security find-identity -p codesigning 2>/dev/null | grep -q "\"$SIGN_IDENTITY\""; then
  die "Code signing identity '$SIGN_IDENTITY' not found in keychain. See spec/release-update.md."
fi

SPARKLE_KEY_FILE="${SPARKLE_ED_PRIVATE_KEY_FILE:-$HOME/.king-release/sparkle_ed25519_private.key}"
if [ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
  SPARKLE_KEY="$SPARKLE_ED_PRIVATE_KEY"
elif [ -f "$SPARKLE_KEY_FILE" ]; then
  SPARKLE_KEY="$(cat "$SPARKLE_KEY_FILE")"
else
  die "Sparkle private key not found (set SPARKLE_ED_PRIVATE_KEY or place key at $SPARKLE_KEY_FILE)"
fi

# Check GitHub publish credentials up front unless --dry-run.
PUBLISH_METHOD=""
if [ "$DRY_RUN" = "0" ]; then
  if command -v gh >/dev/null 2>&1; then
    gh auth status >/dev/null 2>&1 || die "gh CLI is not authenticated. Run: gh auth login"
    PUBLISH_METHOD="gh"
  elif [ -n "${GITHUB_TOKEN:-}" ]; then
    PUBLISH_METHOD="curl"
  else
    die "GitHub upload requires either 'gh' CLI (brew install gh && gh auth login) or GITHUB_TOKEN env var. (Use --dry-run to only build & package locally.)"
  fi
fi

echo "==> Publishing King $VERSION (tag: $TAG, repo: $REPO_SLUG)"
swift --version

# --- Build universal King.app ---------------------------------------------------------------------
echo "==> Building universal King.app (arm64 + x86_64)..."
UNIVERSAL=1 VERSION="$VERSION" SIGN_IDENTITY="$SIGN_IDENTITY" scripts/bundle.sh release

ARCHS="$(lipo -archs build/King.app/Contents/MacOS/King)"
echo "$ARCHS" | grep -q "arm64" && echo "$ARCHS" | grep -q "x86_64" \
  || die "Expected universal binary (arm64 + x86_64), got: $ARCHS"

# --- Package zip, dmg, release notes --------------------------------------------------------------
echo "==> Packaging zip, dmg, and release notes..."
rm -rf dist/appcast "dist/King-$VERSION.dmg"
mkdir -p dist/appcast

ZIP_PATH="dist/appcast/King-$VERSION.zip"
DMG_PATH="dist/King-$VERSION.dmg"
NOTES_PATH="dist/appcast/King-$VERSION.md"
APPCAST_PATH="dist/appcast/appcast.xml"

ditto -c -k --sequesterRsrc --keepParent build/King.app "$ZIP_PATH"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto build/King.app "$STAGE/King.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "King $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null

awk -v v="$VERSION" '
  $0 ~ "^## \\[" v "\\]" { f=1; next }
  /^## \[/ { f=0 }
  f' CHANGELOG.md | sed -e '/./,$!d' > "$NOTES_PATH"
[ -s "$NOTES_PATH" ] || echo "- 详见提交记录。" > "$NOTES_PATH"

echo "--- Release notes ---"
cat "$NOTES_PATH"
echo "---------------------"

# --- Generate Sparkle appcast ---------------------------------------------------------------------
echo "==> Generating Sparkle appcast.xml..."
GEN_APPCAST=".build/artifacts/sparkle/Sparkle/bin/generate_appcast"
[ -x "$GEN_APPCAST" ] || die "generate_appcast not found at $GEN_APPCAST"

printf '%s' "$SPARKLE_KEY" | "$GEN_APPCAST" \
  --ed-key-file - \
  --download-url-prefix "$REPO_URL/releases/download/$TAG/" \
  --embed-release-notes \
  --maximum-deltas 0 \
  --link "$REPO_URL/releases" \
  -o "$APPCAST_PATH" \
  dist/appcast

cat "$APPCAST_PATH"

echo ""
echo "==> Artifacts ready:"
ls -lh "$ZIP_PATH" "$DMG_PATH" "$APPCAST_PATH"

if [ "$DRY_RUN" = "1" ]; then
  echo ""
  echo "==> Dry run complete. No changes uploaded to GitHub."
  exit 0
fi

# --- Ensure tag is pushed to origin ---------------------------------------------------------------
if ! git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1; then
  echo "==> Pushing tag $TAG to origin..."
  git push origin "$TAG"
fi

# --- Publish GitHub Release -----------------------------------------------------------------------
echo "==> Publishing GitHub Release $TAG via $PUBLISH_METHOD..."
if [ "$PUBLISH_METHOD" = "gh" ]; then
  if gh release view "$TAG" --repo "$REPO_SLUG" >/dev/null 2>&1; then
    [ "$OVERWRITE" = "1" ] || die "Release $TAG already exists on GitHub (pass --overwrite to replace assets)"
    gh release edit "$TAG" --repo "$REPO_SLUG" --title "King $VERSION" --notes-file "$NOTES_PATH"
    gh release upload "$TAG" --repo "$REPO_SLUG" --clobber "$ZIP_PATH" "$DMG_PATH" "$APPCAST_PATH"
  else
    GH_ARGS=(release create "$TAG" --repo "$REPO_SLUG" --title "King $VERSION" --notes-file "$NOTES_PATH")
    [ "$PRERELEASE" = "1" ] && GH_ARGS+=(--prerelease)
    gh "${GH_ARGS[@]}" "$ZIP_PATH" "$DMG_PATH" "$APPCAST_PATH"
  fi
else
  # Fallback: GitHub REST API with curl + GITHUB_TOKEN
  API="https://api.github.com/repos/$REPO_SLUG"
  AUTH_HEADER="Authorization: Bearer $GITHUB_TOKEN"
  ACCEPT_HEADER="Accept: application/vnd.github+json"

  RELEASE_JSON="$(curl -sS -H "$AUTH_HEADER" -H "$ACCEPT_HEADER" "$API/releases/tags/$TAG")"
  RELEASE_ID="$(printf '%s' "$RELEASE_JSON" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("id",""))')"

  if [ -n "$RELEASE_ID" ]; then
    [ "$OVERWRITE" = "1" ] || die "Release $TAG already exists on GitHub (pass --overwrite to replace assets)"
    # Delete existing assets with matching names before re-uploading.
    for ASSET_ID in $(printf '%s' "$RELEASE_JSON" | python3 -c '
import sys, json
d = json.load(sys.stdin)
names = {"King-'"$VERSION"'.zip", "King-'"$VERSION"'.dmg", "appcast.xml"}
for a in d.get("assets", []):
    if a.get("name") in names:
        print(a["id"])
'); do
      curl -fsS -X DELETE -H "$AUTH_HEADER" -H "$ACCEPT_HEADER" "$API/releases/assets/$ASSET_ID" >/dev/null
    done
  else
    PAYLOAD="$(python3 -c '
import json, sys
print(json.dumps({
    "tag_name": sys.argv[1],
    "name": f"King {sys.argv[2]}",
    "body": open(sys.argv[3], encoding="utf-8").read(),
    "prerelease": sys.argv[4] == "1",
    "draft": False,
}))
' "$TAG" "$VERSION" "$NOTES_PATH" "$PRERELEASE")"
    RELEASE_JSON="$(curl -fsS -X POST -H "$AUTH_HEADER" -H "$ACCEPT_HEADER" -H "Content-Type: application/json" -d "$PAYLOAD" "$API/releases")"
    RELEASE_ID="$(printf '%s' "$RELEASE_JSON" | python3 -c 'import sys,json; print(json.load(sys.stdin)["id"])')"
  fi

  UPLOAD_BASE="https://uploads.github.com/repos/$REPO_SLUG/releases/$RELEASE_ID/assets"
  for FILE in "$ZIP_PATH" "$DMG_PATH" "$APPCAST_PATH"; do
    NAME="$(basename "$FILE")"
    echo "    Uploading $NAME..."
    curl -fsS -X POST \
      -H "$AUTH_HEADER" \
      -H "$ACCEPT_HEADER" \
      -H "Content-Type: application/octet-stream" \
      --data-binary "@$FILE" \
      "$UPLOAD_BASE?name=$NAME" >/dev/null
  done
fi

echo ""
echo "==> Done! Release published: $REPO_URL/releases/tag/$TAG"
echo "    Appcast: $REPO_URL/releases/latest/download/appcast.xml"
