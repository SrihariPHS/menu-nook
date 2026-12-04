#!/bin/zsh
# Publishes a new Nook version: everyone's Nook picks it up within a day (or `nook update`).
# Usage: scripts/release.sh 1.2.0 ["What changed"]
# Needs the GitHub CLI (`gh auth login`) and a clean, pushed main branch.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?Usage: scripts/release.sh <version> [notes]}
notes=${2:-"Nook $version"}
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first."; exit 1; }

echo $version > VERSION
git diff --quiet VERSION || git commit -qm "Nook $version" VERSION
scripts/build-app.sh --no-install --universal
ditto -c -k --keepParent build/Nook.app build/Nook.zip
git tag "v$version"
git push -q origin main "v$version"
gh release create "v$version" build/Nook.zip --title "Nook $version" --notes "$notes"
echo "Released Nook $version"
