#!/bin/bash
# Cuts a King release: moves CHANGELOG "## [Unreleased]" under the new version, sets the version in
# Info.plist, commits, tags vX.Y.Z and pushes. GitHub Actions (.github/workflows/release.yml) then
# builds, signs and publishes it; installed apps pick it up through Sparkle.
#
# Usage: scripts/release.sh [X.Y.Z] [-y] [--local]
#   X.Y.Z    defaults to the next minor version (1.0.38 → 1.1.0), so a release always outranks the
#            patch-bumped local builds made by scripts/bundle.sh.
#   -y       push without asking.
#   --local  after pushing, also build & publish the GitHub Release locally via scripts/publish-local.sh.
# See spec/release-update.md.
set -euo pipefail
cd "$(dirname "$0")/.."

PLIST=Resources/Info.plist
PB=/usr/libexec/PlistBuddy
CHANGELOG=CHANGELOG.md
VERSION="" ; YES=0 ; LOCAL=0
for arg in "$@"; do
  case "$arg" in
    -y) YES=1 ;;
    --local) LOCAL=1 ;;
    [0-9]*.[0-9]*.[0-9]*) VERSION="$arg" ;;
    *) echo "usage: scripts/release.sh [X.Y.Z] [-y] [--local]" >&2; exit 2 ;;
  esac
done

die() { echo "release: $*" >&2; exit 1; }

CUR="$("$PB" -c "Print :CFBundleShortVersionString" "$PLIST")"
if [ -z "$VERSION" ]; then
  IFS=. read -r MAJ MIN _ <<< "$CUR"
  VERSION="$MAJ.$(( MIN + 1 )).0"
fi
TAG="v$VERSION"

# Sparkle only offers versions greater than the installed CFBundleVersion.
newest="$(printf '%s\n%s\n' "$CUR" "$VERSION" | sort -V | tail -1)"
[ "$VERSION" != "$CUR" ] && [ "$newest" = "$VERSION" ] || die "$VERSION must be greater than current $CUR"
[ -z "$(git status --porcelain)" ] || die "working tree is not clean; commit or stash first"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "tag $TAG already exists"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "main" ] || echo "release: warning: releasing from '$BRANCH', not main"

# CHANGELOG: "## [Unreleased]" → "## [X.Y.Z] - date", and open a fresh Unreleased section.
grep -q '^## \[Unreleased\]' "$CHANGELOG" || die "$CHANGELOG has no '## [Unreleased]' section"
NOTES="$(awk '/^## \[Unreleased\]/{f=1;next} /^## \[/{f=0} f' "$CHANGELOG" | sed '/^[[:space:]]*$/d')"
[ -n "$NOTES" ] || die "'## [Unreleased]' in $CHANGELOG is empty; describe the changes first"
TODAY="$(date +%Y-%m-%d)"
awk -v v="$VERSION" -v d="$TODAY" '
  /^## \[Unreleased\]/ && !done { print; print ""; print "## [" v "] - " d; done=1; next }
  { print }' "$CHANGELOG" > "$CHANGELOG.tmp" && mv "$CHANGELOG.tmp" "$CHANGELOG"

"$PB" -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
"$PB" -c "Set :CFBundleVersion $VERSION" "$PLIST"

echo "Release $TAG (was $CUR)"
echo "----------------------------------------"
echo "$NOTES"
echo "----------------------------------------"
git add "$PLIST" "$CHANGELOG"
git commit -q -m "chore(release): $TAG [#000000]"
git tag -a "$TAG" -m "King $VERSION"

if [ "$YES" != "1" ]; then
  read -r -p "Push $BRANCH and $TAG to origin? [y/N] " ans
  if [ "$ans" != "y" ] && [ "$ans" != "Y" ]; then
    echo "Not pushed. Push later with: git push origin $BRANCH $TAG"
    echo "Undo with: git tag -d $TAG && git reset --hard HEAD~1"
    exit 0
  fi
fi
git push origin "$BRANCH" "$TAG"
URL="$(git remote get-url origin | sed -E 's#^git@github.com:#https://github.com/#; s#\.git$##')"
echo "Pushed. Build: $URL/actions   Release: $URL/releases/tag/$TAG"

if [ "$LOCAL" = "1" ]; then
  echo ""
  exec scripts/publish-local.sh "$TAG" --overwrite
fi
