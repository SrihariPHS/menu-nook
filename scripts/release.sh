#!/bin/zsh
# Publishes a new Nook version: everyone's Nook picks it up within a day (or `nook update`).
# Usage: scripts/release.sh 1.2.0 ["What changed"]
# Needs the GitHub CLI (`gh auth login`) and a clean, pushed main branch.
#
# The app isn't attached to the GitHub release: a zip downloaded in a browser makes macOS warn
# that Nook may be harmful (it isn't notarized). It goes to the `dist` branch instead, one commit
# holding only Nook.zip and VERSION, which the install command and the in-app updater fetch.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?Usage: scripts/release.sh <version> [notes]}
install='curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash'
notes="${2:-"Nook $version"}

**Install or update:** paste into Terminal: \`$install\`"
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first."; exit 1; }

echo $version > VERSION
git diff --quiet VERSION || git commit -qm "Nook $version" VERSION
scripts/build-app.sh --no-install --universal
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

git tag "v$version"
git push -q origin main "v$version"
gh release create "v$version" --title "Nook $version" --notes "$notes"
echo "Released Nook $version"
