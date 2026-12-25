#!/bin/zsh
# Proves that off is off. ClipSync and Tandem are run for real in an isolated copy of Nook, in three states: never turned on,
# on, and turned off after being used (a copy each way, a file, this Mac's made-up screen seen for a while). Then everything
# Nook has is counted while nobody touches it: programs, open ports, CPU time, wakeups, energy and memory.
# It fails if anything is there after "off" that wasn't there before "on".
#   scripts/off-check.sh             three runs of each, about nine minutes
#   RUNS=1 scripts/off-check.sh      a quick look
#   scripts/off-check.sh --planted   leaves something behind on purpose, four ways, and fails unless each is noticed
# Your ClipSync, Tandem, clipboard and settings are never used. Nothing is shown and no key or click is taken.
set -euo pipefail
cd "${0:A:h}/.."
out=$PWD/.build/off-check; rm -rf $out; mkdir -p $out
export CONFIG=${CONFIG:-release} WINDOW=${WINDOW:-45} SECS=240
[[ -n ${BUILT:-} ]] || PARTS=build scripts/notch-check.sh
export BUILT=1
# Each has ports of its own, so two can run at once. Only the one that has shown a web page has WebKit's programs.
one() { local ports=(${=2}); PHASE=${3:-$1} PORT_A=$ports[1] PORT_B=$ports[2] TANDEM_PORT=$ports[3] PARTS=off scripts/notch-check.sh > $out/$1-$4.log 2>&1 || { print "$1 $4 didn't finish:"; cat $out/$1-$4.log; return 1; } }
# Neither is left running when the other goes wrong.
both() { local bad=0; wait $1 || bad=1; wait $2 || bad=1; return $bad }
if [[ ${1:-} == --planted ]]; then
  one never "43841 43842 48841" never 1 & a=$!; PLANT=process one process "43851 43852 48851" after 1 & b=$!; both $a $b
  for p in port timer window; do PLANT=$p one $p "43851 43852 48851" after 1; done
  scripts/off-check.py --planted $out; exit
fi
for i in {1..${RUNS:-3}}; do
  one never "43841 43842 48841" never $i & a=$!; one on "43851 43852 48851" on $i & b=$!; both $a $b
  one after "43861 43862 48861" after $i
done
scripts/off-check.py $out
