#!/bin/zsh
# Builds Nook.app from the Rust workspace into rust/target/app and signs it. It installs nothing, and has its own identity,
# data folder and settings, so the Nook you use is never touched.
#   rust/scripts/build-app.sh            then: open rust/target/app/Nook.app
#   CLIPSYNC=/path/to/clipsync rust/scripts/build-app.sh   with ClipSync inside, for sharing with other devices
#   FLICK=/path/to/Flick.app rust/scripts/build-app.sh    with Flick inside
#   rust/scripts/build-app.sh --check    the build scripts/check.sh drives, with its hooks in it
set -euo pipefail
cd ${0:A:h}/..
features=() out=target/app
[[ ${1:-} == --check ]] && { features=(--features check); out=target/app-check }
MACOSX_DEPLOYMENT_TARGET=26.0 cargo build --release -p nook $features
app=$out/Nook.app
rm -rf $app; mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp target/release/Nook $app/Contents/MacOS/Nook
[[ -n ${CLIPSYNC:-} ]] && { mkdir -p $app/Contents/Helpers; cp $CLIPSYNC $app/Contents/Helpers/clipsync }
[[ -n ${FLICK:-} ]] && { mkdir -p $app/Contents/Helpers; cp -R $FLICK $app/Contents/Helpers/Flick.app }
cp Info.plist $app/Contents/Info.plist
cp ../Resources/AppIcon.icns $app/Contents/Resources/
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD)" $app/Contents/Info.plist
# The same identity every time when this Mac has one (scripts/make-signing-cert.sh), so macOS keeps what you allowed it.
identity=$(security find-identity -p codesigning 2>/dev/null | awk '/"Nook Developer"/ { print $2; exit }')
codesign --force --sign "${identity:--}" --timestamp=none $app
print "$PWD/$app"
