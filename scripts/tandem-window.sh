#!/bin/zsh
# Puts together the small app that shows Tandem's windows: what `swift build --product TandemWindow` made, in a bundle of its own.
# It lives inside Nook (Contents/Helpers/Tandem.app) and only it may open the plain addresses devices have on Tailscale.
#   scripts/tandem-window.sh <built program> <folder to put Tandem.app in> [its id]
set -euo pipefail
root=${0:A:h:h} app=$2/Tandem.app
rm -rf $app; mkdir -p $app/Contents/{MacOS,Resources}
cp $1 $app/Contents/MacOS/Tandem
cp $root/Sources/TandemWindow/Info.plist $app/Contents/Info.plist
[[ -z ${3:-} ]] || plutil -replace CFBundleIdentifier -string $3 $app/Contents/Info.plist
plutil -replace CFBundleShortVersionString -string $(<$root/VERSION) $app/Contents/Info.plist
[[ -f $root/Resources/AppIcon.icns ]] && cp $root/Resources/AppIcon.icns $app/Contents/Resources/
exit 0
