#!/bin/zsh
# Builds the Tandem that goes inside Nook: build/tandem, and the licences of what it is made from.
# Usage: scripts/tandem.sh [--universal]   (the version in parts.txt, or TANDEM_SOURCE; TANDEM_TEST=1 also makes build/tandem-test,
# with a made-up screen, for the checks)
# Built again only when it has changed. The first time takes a few minutes. Without Rust or Node, Nook still builds without it.
set -euo pipefail
cd "${0:A:h}/.."
out=$PWD/build
without() { rm -f $out/tandem $out/tandem-test; print -u2 "$1, so this Nook comes without Tandem."; exit 0; }
[[ ${NOOK_PARTS:-tandem} == *tandem* ]] || without "Tandem was left out"
path=(~/.cargo/bin $path)
command -v cargo >/dev/null || without "Rust isn't on this Mac (rustup.rs)"
command -v npm >/dev/null || without "Node isn't on this Mac (brew install node)"
source_folder=$(scripts/part.sh tandem) || without "Tandem's source couldn't be fetched"
archs=($(uname -m)); [[ ${1:-} == --universal ]] && archs=(arm64 x86_64)
made="$archs $(cd $source_folder && cat Cargo.lock crates/host/Cargo.toml crates/host/src/**/*.rs ui/package-lock.json ui/index.html ui/src/**/*(.) ui/public/*(.) $out/../TandemHost/{Cargo.toml,Cargo.lock,src/main.rs} | shasum -a 256)"
[[ -x $out/tandem && -f $out/tandem.made && $(<$out/tandem.made) == $made && ( -z ${TANDEM_TEST:-} || -x $out/tandem-test ) ]] && exit 0
rm -f $out/tandem.made $out/tandem-test
print "Building Tandem…"
# Where TandemHost/Cargo.toml looks for it.
mkdir -p $out; ln -sfn $source_folder $out/tandem-source
log=$out/tandem.log
failed() { tail -30 $log >&2; print -u2 "Tandem didn't build. All of it is in build/tandem.log."; exit 1; }
(cd $source_folder/ui && npm ci --silent --no-audit --no-fund && npm run build) > $log 2>&1 || failed
export MACOSX_DEPLOYMENT_TARGET=26.0 CARGO_TARGET_DIR=$out/tandem-target
parts=()
for arch in $archs; do
  target=${arch/arm64/aarch64}-apple-darwin
  rustup target list --installed 2>/dev/null | grep -qx $target || rustup target add $target >> $log 2>&1 || failed
  if [[ -n ${TANDEM_TEST:-} && $arch == $(uname -m) ]]; then
    (cd TandemHost && cargo build --release --locked --target $target --features test-screen) >> $log 2>&1 || failed
    cp $out/tandem-target/$target/release/tandem $out/tandem-test
  fi
  (cd TandemHost && cargo build --release --locked --target $target) >> $log 2>&1 || failed
  parts+=($out/tandem-target/$target/release/tandem)
done
lipo -create $parts -output $out/tandem
{
  print "Tandem runs inside Nook. It is made with these, each under its own licence.\n"
  (cd TandemHost && cargo metadata --format-version 1 --locked --filter-platform aarch64-apple-darwin) | python3 -c '
import glob, json, os, sys
for p in sorted(json.load(sys.stdin)["packages"], key=lambda p: p["name"]):
    if not p["source"]: continue
    print("\n====", p["name"], p["version"], p["license"] or "", "\n")
    for f in sorted(glob.glob(os.path.dirname(p["manifest_path"]) + "/LICEN[SC]E*")):
        if os.path.isfile(f): print(open(f, errors="replace").read())'
} > $out/tandem-licences.txt
print -r -- "$made" > $out/tandem.made
