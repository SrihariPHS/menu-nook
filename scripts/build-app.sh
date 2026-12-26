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

for product in Nook TandemWindow; do swift build -c $config $archs --product $product; done
bin="$(swift build -c $config $archs --show-bin-path)/Nook"
app=build/Nook.app

rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp "$bin" $app/Contents/MacOS/Nook
# Names only a debugger reads, and more than half of the file. Both are kept here, to make sense of a crash report.
slim() { mkdir -p build/symbols; cp $1 build/symbols/${1:t}; strip -x $1 2>/dev/null; }
[[ $config == debug ]] || slim $app/Contents/MacOS/Nook
cp Resources/Info.plist $app/Contents/Info.plist
cp -R docs/licenses $app/Contents/Resources/Licenses
# Version from VERSION; build number from the commit count, so every build is distinct.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(<VERSION)" $app/Contents/Info.plist
# Which ClipSync and Tandem are inside, for Settings and `nook version --json`.
for part in ClipSync Tandem; do
  /usr/libexec/PlistBuddy -c "Add :Nook$part string $(awk -v p=${(L)part} '$1 == p { print substr($3, 1, 7) }' scripts/parts.txt)" $app/Contents/Info.plist
done
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD 2>/dev/null || echo 1)" $app/Contents/Info.plist
# Signed as "Nook Developer" when this Mac has that certificate (scripts/make-signing-cert.sh):
# the same identity every build, so macOS keeps Nook's permissions (Accessibility, camera)
# across rebuilds and updates. Without it, ad-hoc: macOS sees each build as a new app.
# With an Apple "Developer ID Application" certificate (Apple Developer Program), that wins:
# hardened runtime and a timestamp, so release.sh can notarize and downloads open without a warning.
devid=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/"Developer ID Application:/ { print $2; exit }')
nook_keychain=${NOOK_KEYCHAIN:-$HOME/.nook/signing/nook.keychain-db}
nook_key_args=()
if [[ -f $nook_keychain ]]; then
  security unlock-keychain -p "$(cat ${nook_keychain:h}/password)" "$nook_keychain" 2>/dev/null || true
  identity=${NOOK_SIGN:-Nook Developer}
  nook_key_args=(--keychain "$nook_keychain")
else
  identity=${NOOK_SIGN:-$(security find-identity -p codesigning 2>/dev/null | awk '/"Nook Developer"/ { print $2; exit }')}
fi
# Flick, ClipSync and Tandem come inside, so there is nothing to install for them and they are updated with Nook.
flick_keychain=${FLICK_KEYCHAIN:-$HOME/.flick/signing/flick.keychain-db}
if [[ -f $flick_keychain ]]; then
  security unlock-keychain -p "$(cat ${flick_keychain:h}/password)" "$flick_keychain" 2>/dev/null || true
  FLICK_SIGN=${FLICK_SIGN:-Flick Local Signing} FLICK_KEYCHAIN="$flick_keychain" scripts/flick.sh
else
  FLICK_SIGN=${FLICK_SIGN:-${identity:--}} scripts/flick.sh
fi
if [[ -d build/Flick.app ]]; then
  mkdir -p $app/Contents/Helpers
  ditto build/Flick.app $app/Contents/Helpers/Flick.app
  cp build/flick-licence.txt $app/Contents/Resources/Licenses/Flick.txt
fi
scripts/clipsync.sh ${archs:+--universal}
if [[ -x build/clipsync ]]; then
  mkdir -p $app/Contents/Helpers
  cp build/clipsync $app/Contents/Helpers/clipsync
  cp build/clipsync-licences.txt $app/Contents/Resources/Licenses/ClipSync-parts.txt
fi
scripts/tandem.sh ${archs:+--universal}
if [[ -x build/tandem ]]; then
  mkdir -p $app/Contents/Helpers
  cp build/tandem $app/Contents/Helpers/tandem
  scripts/tandem-window.sh "${bin:h}/TandemWindow" $app/Contents/Helpers
  [[ $config == debug ]] || slim $app/Contents/Helpers/Tandem.app/Contents/MacOS/Tandem
  cp build/tandem-licences.txt $app/Contents/Resources/Licenses/Tandem-parts.txt
fi
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns $app/Contents/Resources/
[[ -f AGENTS.md ]] && cp AGENTS.md $app/Contents/Resources/
# What is inside is signed first. Flick keeps the signature it was built with, so macOS remembers what you allowed it.
helpers=($app/Contents/Helpers/(clipsync|tandem)(N)) window=$app/Contents/Helpers/Tandem.app
if [[ -n $devid ]]; then
  for helper in $helpers; do codesign --force --sign "$devid" $nook_key_args --options runtime --timestamp --identifier app.nook.Nook.${helper:t} $helper; done
  if [[ -d $app/Contents/Helpers/Flick.app ]]; then
    flick=$app/Contents/Helpers/Flick.app
    find $flick/Contents -type f \( -name '*.dylib' -o -name '*.so' -o -perm +111 \) -print0 | while IFS= read -r -d '' f; do
      if file -b $f | grep -q Mach-O; then codesign --force --sign "$devid" $nook_key_args --options runtime --timestamp --entitlements Resources/Flick.entitlements $f; fi
    done
    codesign --force --sign "$devid" $nook_key_args --options runtime --timestamp --entitlements Resources/Flick.entitlements $flick
  fi
  [[ -d $window ]] && codesign --force --sign "$devid" $nook_key_args --options runtime --timestamp $window
  codesign --force --sign "$devid" $nook_key_args --options runtime --timestamp --entitlements Resources/Nook.entitlements $app
else
  for helper in $helpers; do codesign --force --sign "${identity:--}" $nook_key_args --timestamp=none --identifier app.nook.Nook.${helper:t} $helper; done
  [[ -d $window ]] && codesign --force --sign "${identity:--}" $nook_key_args --timestamp=none $window
  codesign --force --sign "${identity:--}" $nook_key_args --timestamp=none $app
fi

if (( install )); then
  # SIGTERM is handled by the app as a normal quit, so state is saved.
  pkill -x Nook 2>/dev/null && sleep 0.5 || true
  lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  dest=/Applications/Nook.app
  [[ -w /Applications ]] || { dest=~/Applications/Nook.app; mkdir -p ~/Applications; }
  # The Flick inside goes with the Nook it came in. One you installed yourself is left alone.
  pkill -f "^$dest/Contents/Helpers/Flick.app/" 2>/dev/null && sleep 0.5 || true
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
