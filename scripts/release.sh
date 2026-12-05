#!/bin/zsh
# Publishes a new Nook version: everyone's Nook picks it up within a day (or `nook update`).
# Usage: scripts/release.sh 1.2.0 ["What changed"]
# Needs the GitHub CLI (`gh auth login`) and a clean, pushed main branch.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?Usage: scripts/release.sh <version> [notes]}
notes="${2:-"Nook $version"}

**Install:** paste into Terminal: \`curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash\`
A Nook.zip downloaded in a browser makes macOS warn that Nook may be harmful (it isn't notarized by Apple): see the README's Install section to open it anyway."
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first."; exit 1; }

echo $version > VERSION
git diff --quiet VERSION || git commit -qm "Nook $version" VERSION
scripts/build-app.sh --no-install --universal
ditto -c -k --keepParent build/Nook.app build/Nook.zip
# Notarize when signed with a Developer ID and a notary profile was saved once with:
#   xcrun notarytool store-credentials nook --apple-id <id> --team-id <team>
# Then browser downloads open without "may be dangerous". Without it, the one-line installer is the way.
if codesign -dv build/Nook.app 2>&1 | grep -q "Authority=Developer ID Application"; then
  xcrun notarytool submit build/Nook.zip --keychain-profile "${NOTARY_PROFILE:-nook}" --wait
  xcrun stapler staple build/Nook.app
  ditto -c -k --keepParent build/Nook.app build/Nook.zip # again, with the ticket stapled
fi
git tag "v$version"
git push -q origin main "v$version"
gh release create "v$version" build/Nook.zip --title "Nook $version" --notes "$notes"
echo "Released Nook $version"
