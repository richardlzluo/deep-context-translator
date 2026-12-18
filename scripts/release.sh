#!/bin/zsh
# Publishes a GitHub release that the app's updater picks up.
#
#   1. Raise MARKETING_VERSION (and CURRENT_PROJECT_VERSION) in project.yml, commit, and push.
#   2. scripts/release.sh            → builds, then creates release v<version> with the .zip and .dmg
#
# The tag must match MARKETING_VERSION: the app compares it with its own version.
# Release notes are generated from the merged pull requests; edit them on GitHub afterwards if you like.
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Commit or discard your changes first: the release must match a pushed commit." >&2
  exit 1
fi
git fetch --quiet origin
if [[ -z "$(git branch -r --contains HEAD)" ]]; then
  echo "Push this commit first (git push): GitHub tags the release on it." >&2
  exit 1
fi

VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' project.yml | head -1)
TAG="v$VERSION"
if gh release view "$TAG" >/dev/null 2>&1; then
  echo "Release $TAG already exists. Raise MARKETING_VERSION in project.yml first." >&2
  exit 1
fi

scripts/package.sh

OUT=build/Package
ZIP=$OUT/DeepContextTranslator-$VERSION.zip
DMG=$OUT/DeepContextTranslator-$VERSION.dmg
[[ -f "$ZIP" && -f "$DMG" ]] || { echo "package.sh didn't make $ZIP and $DMG" >&2; exit 1; }

echo "==> Creating GitHub release $TAG"
gh release create "$TAG" "$ZIP" "$DMG" \
  --target "$(git rev-parse HEAD)" \
  --title "Deep Context Translator $VERSION" \
  --generate-notes

echo "==> Done. Running copies on version < $VERSION will offer the update within a day (or at once from Check for Updates…)."
