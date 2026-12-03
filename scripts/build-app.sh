#!/bin/zsh
# Builds Nook.app from the Swift package, ad-hoc signs it and installs it to ~/Applications.
# Usage: scripts/build-app.sh [--debug] [--no-install] [--run]
set -euo pipefail
cd "${0:A:h}/.."

config=release install=1 run=0
for a in "$@"; do
  case $a in
    --debug) config=debug ;;
    --no-install) install=0 ;;
    --run) run=1 ;;
  esac
done

swift build -c $config --product Nook
bin="$(swift build -c $config --show-bin-path)/Nook"
app=build/Nook.app

rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp "$bin" $app/Contents/MacOS/Nook
cp Resources/Info.plist $app/Contents/Info.plist
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns $app/Contents/Resources/
[[ -f AGENTS.md ]] && cp AGENTS.md $app/Contents/Resources/
codesign --force --sign - $app

if (( install )); then
  # SIGTERM is handled by the app as a normal quit, so state is saved.
  pkill -x Nook 2>/dev/null && sleep 0.5 || true
  dest=~/Applications/Nook.app
  mkdir -p ~/Applications
  rm -rf $dest && cp -R $app $dest
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f $dest
  (( run )) && open $dest
  echo "Installed $dest"
else
  echo "Built $app"
fi
