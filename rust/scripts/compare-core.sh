#!/bin/zsh
# Asks the Swift core and the Rust one the same things and compares every answer: state files written by Swift (Rust has
# to read each and write back the very same bytes), some thousands of typed lines, and the tables of words and dates.
#   rust/scripts/compare-core.sh                 everything
#   rust/scripts/compare-core.sh <folder>        also a copy of real state files (they are only read)
set -euo pipefail
rust=${0:A:h}/..; rust=${rust:A}; w=$rust/target/compare; mkdir -p $w/files
core=$rust/../Sources/NookCore; flags=(-swift-version 6 -suppress-warnings -Onone -j 4)
# The Swift core once, as a library, so changing the questions only builds the questions.
if [[ ! -e $w/libNookCore.a || -n $(find $core -name '*.swift' -newer $w/libNookCore.a | head -1) ]]; then
  (cd $w && swiftc $flags -parse-as-library -emit-library -static -emit-module -module-name NookCore -o libNookCore.a $core/*.swift)
  rm -f $w/swift
fi
if [[ ! -x $w/swift || $rust/scripts/compare/main.swift -nt $w/swift ]]; then
  swiftc $flags -I $w -L $w -lNookCore -o $w/swift $rust/scripts/compare/main.swift
fi
(( $# <= 1 )) || { print -u2 "Expected at most one folder"; exit 1 }
if (( $# )); then
  [[ -d $1 && -r $1 && -x $1 ]] || { print -u2 "Cannot read folder: $1"; exit 1 }
  folder=${1:A}
fi
cd $rust
cargo build -j4 -q -p nook-core --example compare --target-dir $rust/target
r=$rust/target/debug/examples/compare
bad=0
rm -f $w/files/*.json(N); $w/swift fixtures $w/files; $r files $w/files || bad=1
if (( $# )); then print -- "-- $folder"; $r files $folder; fi
python3 $rust/scripts/compare/lines.py > $w/lines
TZ=Australia/Sydney $w/swift answers < $w/lines > $w/a; TZ=Australia/Sydney $r answers < $w/lines > $w/b
$w/swift tables > $w/ta; $r tables > $w/tb
python3 $rust/scripts/compare/answers.py $w || bad=1
(( bad )) && { print "They differ."; exit 1 }; print "The same."
