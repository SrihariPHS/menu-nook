#!/bin/zsh
# Publishes a new Nook version for Mac and Windows: everyone's Nook picks it up within a day (or `nook update`).
# Usage: scripts/release.sh 1.2.0 ["What changed"]
# Needs a clean, pushed main branch. The Mac's Nook is built here. The Windows ones are built and checked by GitHub, from
# this same version, which takes about 40 minutes; nothing is published for anyone until they have passed.
# If it stops on the way, run it again with the same version: it picks up where it was.
#   scripts/release.sh 1.2.0 --ready     everything but publishing: the files are left in build/dist to be tried first
#   scripts/release.sh 1.2.0 --publish   publishes exactly those files, and nothing if any has changed since
#
# No GitHub releases or tags: each one gets a "Source code (zip)" download, and a zip from a
# browser only confuses people (an app in one would make macOS warn it may be harmful). The app
# goes to the `dist` branch, one commit holding only the zips and their versions, which the install
# commands and the in-app updaters fetch. The notes go to CHANGELOG.md.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?Usage: scripts/release.sh <version> [notes]}
step=${2:-}
[[ $step == (--ready|--publish) ]] || step=
notes=${2:-"Nook $version"}; [[ -z $step ]] || notes="Nook $version"
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first."; exit 1; }
[[ $(git branch --show-current) == main ]] || { echo "Switch to main first."; exit 1; }
repo=$(git remote get-url origin | sed -E 's#.*github.com[:/]##; s#\.git$##')

dist=build/dist
# dist is one commit, replaced wholesale each release, so the repository never piles up old builds.
publish() {
  [[ $(<$dist/VERSION) == $version && $(<$dist/VERSION-windows) == $version ]] || { echo "build/dist isn't Nook $version. Run this with --ready first."; exit 1; }
  (cd $dist && shasum -a 256 -c SHA256SUMS.txt) || { echo "The files have changed since they were checked. Nothing was published."; exit 1; }
  [[ -z $(git -C $dist status --porcelain) ]] || { echo "build/dist has something else in it. Nothing was published."; exit 1; }
  git merge-base --is-ancestor "$(<build/dist-commit)" origin/main || { echo "Those files weren't built from main. Nothing was published."; exit 1; }
  git -C $dist push -qf "$(git remote get-url origin)" dist
  echo "Released Nook $version for Mac and Windows"
  echo "The website's line for Windows is a copy of scripts/windows/install.ps1. Publish it there if it has changed."
}
if [[ $step == --publish ]]; then git fetch -q origin main; publish; exit; fi

if [[ $(git log -1 --format=%s) != "Nook $version" ]]; then
echo $version > VERSION
# Newest first, under the changelog's two header lines.
mkdir -p build
# What was already written down under "Next" is this version's notes.
if grep -qx '## Next' CHANGELOG.md; then
  sed "s/^## Next\$/## $version · $(date +%F)/" CHANGELOG.md > build/changelog
else
  { head -3 CHANGELOG.md; print "\n## $version · $(date +%F)\n\n$notes"; tail -n +4 CHANGELOG.md; } > build/changelog
fi
mv build/changelog CHANGELOG.md
git commit -qm "Nook $version" VERSION CHANGELOG.md
fi
scripts/build-app.sh --no-install --universal
[[ -x build/Nook.app/Contents/Helpers/clipsync ]] || { echo "This build has no ClipSync inside. Install Go (brew install go) and try again."; exit 1; }
[[ -x build/Nook.app/Contents/Helpers/tandem ]] || { echo "This build has no Tandem inside. Install Rust (rustup.rs) and Node (brew install node) and try again."; exit 1; }
[[ -d build/Nook.app/Contents/Helpers/Flick.app ]] || { echo "This build has no Flick inside. Release from a Mac with Apple silicon."; exit 1; }
# Everyone would be asked to allow Flick all over again.
codesign -dv build/Nook.app/Contents/Helpers/Flick.app 2>&1 | grep -q "Signature=adhoc" && { echo "Flick isn't signed. Run scripts/make-signing-cert.sh, or release from the Mac that has the certificates."; exit 1; }
codesign --verify --deep --strict build/Nook.app
ditto -c -k --keepParent build/Nook.app build/Nook.zip
# Notarize when signed with a Developer ID and a notary profile was saved once with:
#   xcrun notarytool store-credentials nook --apple-id <id> --team-id <team>
if codesign -dv build/Nook.app 2>&1 | grep -q "Authority=Developer ID Application"; then
  xcrun notarytool submit build/Nook.zip --keychain-profile "${NOTARY_PROFILE:-nook}" --wait
  xcrun stapler staple build/Nook.app
  ditto -c -k --keepParent build/Nook.app build/Nook.zip # again, with the ticket stapled
fi
# GitHub turns away files of 100 MB.
(( $(stat -f %z build/Nook.zip) < 95000000 )) || { echo "Nook.zip is too big for GitHub: $(du -h build/Nook.zip | cut -f1)"; exit 1; }

# The Windows ones, from GitHub: built from exactly this version, and only if everything it checks there passed.
git push -q origin main
commit=$(git rev-parse HEAD) run=
print "Waiting for GitHub to build and check Nook for Windows…"
for i in {1..30}; do
  run=$(gh run list -R $repo --workflow windows.yml --commit $commit --limit 1 --json databaseId --jq '.[0].databaseId // empty')
  [[ -n $run ]] && break; sleep 10
done
[[ -n $run ]] || { echo "GitHub hasn't started on Nook for Windows. Nothing was published."; exit 1; }
gh run watch $run -R $repo --interval 60 --exit-status >/dev/null || { echo "Nook for Windows didn't pass: gh run view $run -R $repo. Nothing was published."; exit 1; }
rm -rf build/windows; mkdir -p build/windows
for arch file in x64 Nook-windows.zip arm64 Nook-windows-arm64.zip; do
  gh run download $run -R $repo -n Nook-$arch -D build/windows/$arch/Nook
  for part in Nook.exe nookhost.dll nook.com clipsync.exe Uninstall.ps1 Parts/Flick.exe Parts/flick.txt; do
    [[ -f build/windows/$arch/Nook/$part ]] || { echo "Nook for Windows ($arch) came without $part. Nothing was published."; exit 1; }
  done
  [[ $(tr -d '\r\n' < build/windows/$arch/Nook/VERSION) == $version ]] || { echo "Nook for Windows ($arch) isn't $version. Nothing was published."; exit 1; }
  (cd build/windows/$arch && zip -qr ../$file Nook)
  (( $(stat -f %z build/windows/$file) < 95000000 )) || { echo "$file is too big for GitHub."; exit 1; }
done

# Started afresh, so nothing from an earlier try is in it.
rm -rf $dist; mkdir -p $dist
cp build/Nook.zip build/windows/Nook-windows.zip build/windows/Nook-windows-arm64.zip $dist/
echo $version > $dist/VERSION
echo $version > $dist/VERSION-windows
(cd $dist && shasum -a 256 Nook.zip Nook-windows.zip Nook-windows-arm64.zip > SHA256SUMS.txt)
git -C $dist init -q -b dist
git -C $dist add Nook.zip Nook-windows.zip Nook-windows-arm64.zip VERSION VERSION-windows SHA256SUMS.txt
git -C $dist -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -q -m "Nook $version"
echo $commit > build/dist-commit
if [[ $step == --ready ]]; then
  echo "Nook $version is ready in build/dist, from ${commit:0:7}. Nothing is published. To publish it: scripts/release.sh $version --publish"
else publish; fi
