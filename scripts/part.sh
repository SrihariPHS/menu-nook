#!/bin/zsh
# Prints the folder with the source of one of the apps inside Nook, fetching the version in parts.txt first.
# Usage: scripts/part.sh clipsync|flick|tandem   (CLIPSYNC_SOURCE, FLICK_SOURCE or TANDEM_SOURCE to use a folder of your own instead)
set -euo pipefail
cd "${0:A:h}/.."
name=${1:?Usage: scripts/part.sh clipsync|flick|tandem}
own=${(U)name}_SOURCE
if [[ -n ${(P)own:-} ]]; then print -r -- ${${(P)own}:A}; exit 0; fi
read -r _ url commit < <(grep "^$name " scripts/parts.txt)
folder=$PWD/build/parts/$name
if [[ "$(git -C $folder rev-parse -q --verify HEAD 2>/dev/null)" != $commit || "$(git -C $folder rev-parse --show-toplevel 2>/dev/null)" != $folder ]]; then
  mkdir -p $folder; git -C $folder init -q
  # What it built last time is ignored by git and stays, so only what changed is built again.
  git -C $folder fetch -q --depth 1 $url $commit && git -C $folder checkout -q --force --detach FETCH_HEAD || { print -u2 "Couldn't fetch $name $commit from $url"; exit 1; }
fi
print -r -- $folder
