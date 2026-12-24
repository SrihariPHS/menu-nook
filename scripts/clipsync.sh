#!/bin/zsh
# Builds the ClipSync that goes inside Nook: build/clipsync, and the licences of what it is made from.
# Usage: scripts/clipsync.sh [--universal]   (the version in parts.txt, or CLIPSYNC_SOURCE)
# Built again only when it has changed. Without Go or a connection Nook still builds, and fetches ClipSync when asked.
set -euo pipefail
cd "${0:A:h}/.."
out=$PWD/build
without() { rm -f $out/clipsync; print -u2 "$1, so this Nook comes without ClipSync."; exit 0; }
command -v go >/dev/null || without "Go isn't on this Mac (brew install go)"
source_folder=$(scripts/part.sh clipsync)/daemon || without "ClipSync's source couldn't be fetched"
[[ -f $source_folder/host.go ]] || without "That ClipSync can't run inside another app"
archs=($(uname -m)); [[ ${1:-} == --universal ]] && archs=(arm64 x86_64)
made="$archs $(cat $source_folder/**/*.go $source_folder/phone/* $source_folder/go.sum | shasum -a 256)"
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
