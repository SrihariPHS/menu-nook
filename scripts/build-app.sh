#!/bin/zsh
# Builds Nook.app from the Swift package, signs it and installs it to /Applications
# (~/Applications if this account can't write there).
# Usage: scripts/build-app.sh [--debug] [--no-install] [--run] [--universal]
set -euo pipefail
cd "${0:A:h}/.."

config=release install=1 run=0 archs=()
for a in "$@"; do
  case $a in
    --debug) config=debug ;;
    --no-install) install=0 ;;
    --run) run=1 ;;
    --universal) archs=(--arch arm64 --arch x86_64) ;; # Apple silicon and Intel, for releases
  esac
done

swift build -c $config $archs --product Nook
bin="$(swift build -c $config $archs --show-bin-path)/Nook"
app=build/Nook.app

rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp "$bin" $app/Contents/MacOS/Nook
cp Resources/Info.plist $app/Contents/Info.plist
cp -R docs/licenses $app/Contents/Resources/Licenses
# Version from VERSION; build number from the commit count, so every build is distinct.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(<VERSION)" $app/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD 2>/dev/null || echo 1)" $app/Contents/Info.plist
# ClipSync comes inside, so there is nothing to install for it and it is updated with Nook.
scripts/clipsync.sh ${archs:+--universal}
if [[ -x build/clipsync ]]; then
  mkdir -p $app/Contents/Helpers
  cp build/clipsync $app/Contents/Helpers/clipsync
  cp build/clipsync-licences.txt $app/Contents/Resources/Licenses/ClipSync-parts.txt
fi
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns $app/Contents/Resources/
[[ -f AGENTS.md ]] && cp AGENTS.md $app/Contents/Resources/
# Signed as "Nook Developer" when this Mac has that certificate (scripts/make-signing-cert.sh):
# the same identity every build, so macOS keeps Nook's permissions (Accessibility, camera)
# across rebuilds and updates. Without it, ad-hoc: macOS sees each build as a new app.
# With an Apple "Developer ID Application" certificate (Apple Developer Program), that wins:
# hardened runtime and a timestamp, so release.sh can notarize and downloads open without a warning.
devid=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/"Developer ID Application:/ { print $2; exit }')
helper=$app/Contents/Helpers/clipsync
if [[ -n $devid ]]; then
  [[ -f $helper ]] && codesign --force --sign "$devid" --options runtime --timestamp --identifier app.nook.Nook.clipsync $helper
  codesign --force --sign "$devid" --options runtime --timestamp --entitlements Resources/Nook.entitlements $app
else
  identity=$(security find-identity -p codesigning 2>/dev/null | awk '/"Nook Developer"/ { print $2; exit }')
  [[ -f $helper ]] && codesign --force --sign "${identity:--}" --timestamp=none --identifier app.nook.Nook.clipsync $helper
  codesign --force --sign "${identity:--}" --timestamp=none $app
fi

if (( install )); then
  # SIGTERM is handled by the app as a normal quit, so state is saved.
  pkill -x Nook 2>/dev/null && sleep 0.5 || true
  lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  dest=/Applications/Nook.app
  [[ -w /Applications ]] || { dest=~/Applications/Nook.app; mkdir -p ~/Applications; }
  rm -rf $dest && cp -R $app $dest
  $lsregister -f $dest
  # Older builds went to ~/Applications: keep one copy.
  old=~/Applications/Nook.app
  if [[ $dest != $old && -d $old ]]; then $lsregister -u $old; rm -rf $old; fi
  (( run )) && open $dest
  echo "Installed $dest"
else
  echo "Built $app"
fi
