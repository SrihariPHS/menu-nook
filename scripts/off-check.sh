#!/bin/zsh
# Proves that off is off. ClipSync and Tandem are run for real in an isolated copy of Nook, in three states: never turned on,
# on, and turned off after being used. Then everything Nook has is counted while nobody touches it: programs (also ones that have
# lost whoever started them), open ports, CPU time, wakeups, energy and memory.
# It fails if anything is there after "off" that wasn't there before "on", or if anything went wrong on the way.
# How they are used is different every time: which things, in which order, with what, and what goes wrong. The first is always a plain
# day (copies, a file, this Mac's made-up screen seen). Each run says its seed, and SEED=<n> does that one again.
#   scripts/off-check.sh             three rounds, two uses in each, about nine minutes
#   RUNS=1 scripts/off-check.sh      a quick look
#   FROM=100 scripts/off-check.sh    other seeds than last time; WINDOW=300 watches each for five minutes
#   scripts/off-check.sh --planted   leaves something behind on purpose, eight ways, and fails unless each is noticed
# Your ClipSync, Tandem, clipboard and settings are never used. Nothing is shown and no key or click is taken.
set -euo pipefail
cd "${0:A:h}/.."
out=$PWD/.build/off-check; rm -rf $out; mkdir -p $out
export CONFIG=${CONFIG:-release} WINDOW=${WINDOW:-45}; export SECS=$((WINDOW + 480))
[[ -n ${BUILT:-} ]] || PARTS=build scripts/notch-check.sh
export BUILT=1 ALONE=$out/turn
# One that goes wrong on the way is still measured, and still fails. Each has a place of its own, and so its own ports.
one() { local slot=$1 name=$2 phase=$3 n=$4 seed=$5; PHASE=$phase SEED=$seed PORT_A=43${slot}41 PORT_B=43${slot}42 TANDEM_PORT=48${slot}41 PARTS=off scripts/notch-check.sh > "$out/$name-$n.log" 2>&1 || { print "$name $n went wrong:"; grep -v '^MEASURED' "$out/$name-$n.log"; return 1; } }
bad=0 jobs=()
# Four at a time, each lot a mix of the states, so whatever this Mac is busy with is the same for all of them.
all() { local pids=() slot=1 j; for j in $jobs; do local w=("${(@s:|:)j}"); PLANT=${w[5]:-} one $slot "$w[1]" $w[2] $w[3] $w[4] & pids+=($!); if (( slot++ == ${AT_ONCE:-4} )); then for p in $pids; do wait $p || bad=1; done; pids=() slot=1; fi; done; for p in $pids; do wait $p || bad=1; done; }
if [[ ${1:-} == --planted ]]; then
  jobs=("never|never|1|1"); for x in process orphan port advert timer "slow timer"; do jobs+=("$x|after|1|1|$x"); [[ $x == port ]] && jobs+=("never|never|2|1"); done; jobs+=("memory|after|1|1|memory" "window|after|1|1|window")
  all; scripts/off-check.py --planted $out || bad=1; exit $bad
fi
if [[ -n ${SEED:-} ]]; then jobs=("never|never|1|1" "after|after|$SEED|$SEED")
else for i in {1..${RUNS:-3}}; do s=$(( ${FROM:-1} + 2 * i - 2 )); jobs+=("never|never|$i|1" "on|on|$i|$i" "after|after|$s|$s" "after|after|$((s + 1))|$((s + 1))"); done; fi
all; scripts/off-check.py $out || bad=1; exit $bad
