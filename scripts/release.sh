#!/bin/zsh
# Publishes a new Nook version: everyone's Nook picks it up within a day (or `nook update`).
# Usage: scripts/release.sh 1.2.0 ["What changed"]
# Needs a clean, pushed main branch.
#
# No GitHub releases or tags: each one gets a "Source code (zip)" download, and a zip from a
# browser only confuses people (an app in one would make macOS warn it may be harmful). The app
# goes to the `dist` branch, one commit holding only Nook.zip and VERSION, which the install
# command and the in-app updater fetch. The notes go to CHANGELOG.md.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?Usage: scripts/release.sh <version> [notes]}
notes=${2:-"Nook $version"}
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first."; exit 1; }

echo $version > VERSION
# Newest first, under the changelog's two header lines.
mkdir -p build
{ head -3 CHANGELOG.md; print "\n## $version · $(date +%F)\n\n$notes"; tail -n +4 CHANGELOG.md; } > build/changelog
mv build/changelog CHANGELOG.md
git commit -qm "Nook $version" VERSION CHANGELOG.md
scripts/build-app.sh --no-install --universal
[[ -x build/Nook.app/Contents/Helpers/clipsync ]] || { echo "This build has no ClipSync inside. Put its source beside this folder (or set CLIPSYNC_SOURCE) and install Go."; exit 1; }
ditto -c -k --keepParent build/Nook.app build/Nook.zip
# Notarize when signed with a Developer ID and a notary profile was saved once with:
#   xcrun notarytool store-credentials nook --apple-id <id> --team-id <team>
if codesign -dv build/Nook.app 2>&1 | grep -q "Authority=Developer ID Application"; then
  xcrun notarytool submit build/Nook.zip --keychain-profile "${NOTARY_PROFILE:-nook}" --wait
  xcrun stapler staple build/Nook.app
  ditto -c -k --keepParent build/Nook.app build/Nook.zip # again, with the ticket stapled
fi

# dist: replaced wholesale each release, so the repository never piles up old builds.
dist=build/dist
mkdir -p $dist
cp build/Nook.zip $dist/Nook.zip
echo $version > $dist/VERSION
git -C $dist init -q -b dist
git -C $dist update-ref -d HEAD 2>/dev/null || true # next commit has no parent
git -C $dist add Nook.zip VERSION
git -C $dist -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -q -m "Nook $version"
git -C $dist push -qf "$(git remote get-url origin)" dist
git push -q origin main
echo "Released Nook $version"
