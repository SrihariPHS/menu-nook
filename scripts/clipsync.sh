#!/bin/zsh
# Builds the ClipSync that goes inside Nook: build/clipsync, and the licences of what it is made from.
# Usage: scripts/clipsync.sh [--universal]   (CLIPSYNC_SOURCE if it isn't beside this folder)
# Built again only when ClipSync has changed. Without Go or its source Nook still builds, and fetches ClipSync when asked.
set -euo pipefail
cd "${0:A:h}/.."
source_folder=${CLIPSYNC_SOURCE:-$PWD/../ClipSync}/daemon out=$PWD/build
[[ -f $source_folder/host.go ]] && command -v go >/dev/null || { rm -f $out/clipsync; echo "No ClipSync source or Go here, so this Nook comes without it."; exit 0; }
archs=($(uname -m)); [[ ${1:-} == --universal ]] && archs=(arm64 x86_64)
made="$archs $(cat $source_folder/**/*.go $source_folder/go.sum | shasum -a 256)"
[[ -x $out/clipsync && -f $out/clipsync.made && $(<$out/clipsync.made) == $made ]] && exit 0
mkdir -p $out; parts=()
for arch in $archs; do
  (cd $source_folder && CGO_ENABLED=1 GOOS=darwin GOARCH=${arch/x86_64/amd64} CC="clang -arch $arch" MACOSX_DEPLOYMENT_TARGET=26.0 go build -trimpath -ldflags="-s -w" -o $out/clipsync-$arch .)
  parts+=($out/clipsync-$arch)
done
lipo -create $parts -output $out/clipsync; rm -f $parts
{
  print "ClipSync runs inside Nook. It is made with these, each under its own licence.\n"
  (cd $source_folder && go list -deps -f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Version}}|{{.Dir}}{{end}}{{end}}' . | sort -u) | while IFS='|' read -r name dir; do
    [[ -n $name ]] || continue
    print -- "\n==== $name\n"; cat $dir/(LICENSE|LICENCE|COPYING|NOTICE)*(N.)
  done
} > $out/clipsync-licences.txt
print -r -- "$made" > $out/clipsync.made
