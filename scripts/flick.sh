#!/bin/zsh
# Builds the Flick that goes inside Nook: build/Flick.app, the version in parts.txt (or FLICK_SOURCE).
# Usage: scripts/flick.sh   (FLICK_SIGN: the identity to sign it with, when this Mac has no "Flick Local Signing")
# Built again only when it has changed. The first time takes a few minutes. NOOK_PARTS=clipsync leaves Flick out.
# Flick needs Apple silicon, for the speech it does on this Mac. On an Intel Mac Nook works without it.
set -euo pipefail
cd "${0:A:h}/.."
out=$PWD/build
without() { rm -rf $out/Flick.app $out/flick.made; print -u2 "$1, so this Nook comes without Flick."; exit 0; }
[[ ${NOOK_PARTS:-flick} == *flick* ]] || without "Flick was left out"
[[ $(uname -m) == arm64 ]] || without "Flick is only built on Apple silicon"
source_folder=$(scripts/part.sh flick) || without "Flick's source couldn't be fetched"
own=$(security find-identity -p codesigning 2>/dev/null | awk '/"Flick Local Signing"/ { print $2; exit }')
sign=${own:-${FLICK_SIGN:--}}
made="$sign $(cd $source_folder && cat *.swift *.py *.sh engine/*.swift ThirdParty/Freefall/**/*.(swift|py) | shasum -a 256)"
[[ -d $out/Flick.app && -f $out/flick.made && $(<$out/flick.made) == $made ]] && exit 0
rm -rf $out/Flick.app $out/flick.made
print "Building Flick…"
FLICK_DEST=$out/Flick.app FLICK_MACOS=26.0 FLICK_SIGN=$sign zsh $source_folder/build.sh > $out/flick.log 2>&1 || { tail -20 $out/flick.log >&2; rm -rf $out/Flick.app; print -u2 "Flick didn't build. All of it is in build/flick.log."; exit 1; }
cp $source_folder/LICENSE $out/flick-licence.txt
print -r -- "$made" > $out/flick.made
