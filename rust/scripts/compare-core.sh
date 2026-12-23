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
cd $rust && cargo build -q -p nook-core --example compare && r=$rust/target/debug/examples/compare
bad=0
rm -f $w/files/*.json(N); $w/swift fixtures $w/files; $r files $w/files || bad=1
[[ -n ${1:-} ]] && { print -- "-- $1"; $r files $1 || bad=1 }
python3 $rust/scripts/compare/lines.py > $w/lines
TZ=Australia/Sydney $w/swift answers < $w/lines > $w/a; TZ=Australia/Sydney $r answers < $w/lines > $w/b
$w/swift tables > $w/ta; $r tables > $w/tb
python3 - $w <<'P' || bad=1
import sys
w=sys.argv[1]; L=open(w+'/lines').read().split('\n'); a=open(w+'/a').read().split('\n'); b=open(w+'/b').read().split('\n')
names="time leading plan study quick pasted entry sum score minutes handle unread url style clean meeting".split()
assert len(a)==len(b),(len(a),len(b)); n=0; seen={}
# Where Rust is meant to differ: Swift takes "4 a.m." apart at the full stop, reads "+61 4…" and "1e3" as minutes, says
# "-0", leaves hosts in capitals, and keeps the loose dot of a small İ in the key it compares quotes by.
import re
meant=[('time leading quick plan',r'[ap]\.m\.|^\s*\+|\de\d|0 ?x'),('sum',r'-'),('quick pasted entry',r'[A-Zü]\w*\.'),('clean','İ')]
ok=lambda k,l,p,q: any(k in ks.split() and re.search(r,l) for ks,r in meant) and (k!='sum' or p=='-0')
kept=0
for l,x,y in zip(L,a,b):
    for k,p,q in zip(names,x.split('\t'),y.split('\t')):
        n+=1
        if p!=q and ok(k,l,p,q): kept+=1
        elif p!=q: seen.setdefault(k,[]).append((l,p,q))
for k,v in seen.items():
    print(f'{k}: {len(v)} differ');
    for t in v[:6]: print('   ',*map(repr,t))
ta=open(w+'/ta').read().split('\n'); tb=open(w+'/tb').read().split('\n'); d=[(p,q) for p,q in zip(ta,tb) if p!=q]
if d or len(ta)!=len(tb): print('tables:',len(ta),len(tb),len(d),'differ',d[:4])
print(f'{len(L)-1} lines, {n} answers, {len(ta)-1} rows of tables, {kept} different on purpose')
sys.exit(bool(seen or d))
P
(( bad )) && { print "They differ."; exit 1 }; print "The same."
