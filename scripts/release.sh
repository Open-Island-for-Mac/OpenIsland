#!/bin/bash
# Publishes a new version of Open Island on GitHub.
#
#   scripts/release.sh 1.1
#
# Builds and signs the app, tags the commit, uploads OpenIsland-<version>.dmg and .zip to a GitHub
# release, and writes the Homebrew cask for that version to build/open-island.rb.
# Needs the GitHub CLI (gh), signed in to the account that owns the repository.
set -euo pipefail

VERSION="${1:?Usage: scripts/release.sh <version>, for example 1.1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Only the public copy may publish: pushing the working repository would expose its history.
if [[ "$(git remote get-url origin 2>/dev/null)" != *Open-Island-for-Mac/OpenIsland* ]]; then
    echo "Run this in the public copy, whose origin is Open-Island-for-Mac/OpenIsland." >&2
    exit 1
fi
if ! git diff --quiet || ! git diff --cached --quiet; then
    echo "Commit or stash your changes first, so the release matches a commit." >&2
    exit 1
fi
if git rev-parse "v$VERSION" >/dev/null 2>&1; then
    echo "v$VERSION already exists." >&2
    exit 1
fi

# Releases are signed ad hoc: an Apple Development certificate carries its owner's name or email
# address, which would then be readable inside every download. SIGN_IDENTITY overrides.
VERSION="$VERSION" BUILD_NUMBER="$(git rev-list --count HEAD)" SIGN_IDENTITY="${SIGN_IDENTITY:--}" ./build.sh
cp build/OpenIsland.dmg "build/OpenIsland-$VERSION.dmg"
cp build/OpenIsland.zip "build/OpenIsland-$VERSION.zip"
SHA256="$(shasum -a 256 "build/OpenIsland-$VERSION.dmg" | cut -d' ' -f1)"

# A plain tag: an annotated one would record the name and email address of whoever ran this.
git tag "v$VERSION"
git push origin "v$VERSION"
# Written notes if there are some (NOTES_FILE, or packaging/release-notes-<version>.md),
# otherwise GitHub's list of changes.
NOTES_FILE="${NOTES_FILE:-packaging/release-notes-$VERSION.md}"
NOTES=(--generate-notes)
if [ -f "$NOTES_FILE" ]; then
    NOTES=(--notes-file "$NOTES_FILE")
fi
# The unversioned OpenIsland.dmg is what the website's Download button links to
# (releases/latest/download/OpenIsland.dmg), so it always gets the newest version.
gh release create "v$VERSION" "build/OpenIsland-$VERSION.dmg" "build/OpenIsland-$VERSION.zip" build/OpenIsland.dmg \
    --title "Open Island $VERSION" "${NOTES[@]}"

sed -e "s/@VERSION@/$VERSION/" -e "s/@SHA256@/$SHA256/" packaging/homebrew/open-island.rb.in > build/open-island.rb
echo
echo "Released Open Island $VERSION."
echo "Homebrew: copy build/open-island.rb to Casks/open-island.rb in your homebrew-open-island repository and push it."
