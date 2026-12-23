#!/bin/bash
# Installs Nook, or updates it, from GitHub. Send friends this one line:
#   curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash
# After that Nook keeps itself up to date (Settings → General → Updates).
set -euo pipefail
repo=SrihariPHS/menu-nook
# /Applications, or ~/Applications for an account that can't write there.
dest=/Applications/Nook.app
[[ -w /Applications ]] || dest="$HOME/Applications/Nook.app"

major=$(sw_vers -productVersion | cut -d. -f1)
(( major >= 26 )) || { echo "Nook needs macOS 26 or later (this Mac has $(sw_vers -productVersion))."; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

# The newest build lives on the dist branch (scripts/release.sh), not as a release download.
if curl -fsL "https://raw.githubusercontent.com/$repo/dist/Nook.zip" -o "$work/Nook.zip"; then
  echo "Downloaded Nook."
  ditto -x -k "$work/Nook.zip" "$work"
else
  # No release yet: build from source (needs Xcode 26 or its command line tools).
  command -v swift >/dev/null || { echo "No release yet, and building needs Xcode: xcode-select --install"; exit 1; }
  echo "Building Nook from source…"
  git clone -q --depth 1 "https://github.com/$repo.git" "$work/src"
  (cd "$work/src" && scripts/build-app.sh --no-install >/dev/null)
  mv "$work/src/build/Nook.app" "$work/Nook.app"
fi

pkill -x Nook 2>/dev/null && sleep 0.5 || true
# The Flick inside goes with the Nook it came in. One you installed yourself is left alone.
pkill -f "^$dest/Contents/Helpers/Flick.app/" 2>/dev/null && sleep 0.5 || true
mkdir -p "$(dirname "$dest")"
rm -rf "${dest:?}"
ditto "$work/Nook.app" "$dest"
# Older installs went to ~/Applications: keep one copy.
if [[ $dest != "$HOME/Applications/Nook.app" ]]; then rm -rf "$HOME/Applications/Nook.app"; fi
xattr -dr com.apple.quarantine "$dest" 2>/dev/null || true
open "$dest"
echo "Nook $(defaults read "$dest/Contents/Info.plist" CFBundleShortVersionString) is ready. Point at your Mac's camera to open it, or at the small island on other screens."
