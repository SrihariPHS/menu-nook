#!/bin/zsh
# Opens, types in, presses and closes the real notch, in a copy with settings, files and a pasteboard of its own. Presses
# and keys are made inside it, so your pointer, keyboard and clipboard are never touched. It shows on screen for a moment.
#   rust/scripts/check.sh              everything
#   ONLY=typing rust/scripts/check.sh  the ones with this in their name
#   OUT=/tmp/pages rust/scripts/check.sh   keeps a picture of each page too
set -uo pipefail
cd ${0:A:h}/..
cargo build -q -p nook --features check || exit 1
run=$(mktemp -d); trap "rm -rf $run; defaults delete app.nook.check 2>/dev/null" EXIT
[[ -n ${OUT:-} ]] && mkdir -p $OUT
bad=0 good=0
# Settings for the next check, as "key type value".
typeset -a set=()
check() { # name, steps, then what must be said, in order
  local name=$1 steps=$2; shift 2
  [[ $name == *${ONLY:-}* ]] || { set=(); return }
  defaults delete app.nook.check 2>/dev/null
  for s in $set; do defaults write app.nook.check ${=s}; done; set=()
  [[ -n ${KEEP:-} ]] || rm -rf $run/data
  [[ -n ${OUT:-} ]] && steps+="; shot $OUT/${name// /-}.png"
  NOOK_DATA=$run/data NOOK_PREFS=app.nook.check NOOK_STEPS="$steps; quit" target/debug/Nook > $run/said 2>&1 &
  local p=$!
  ( sleep 20; kill -9 $p ) 2>/dev/null & local guard=$!
  wait $p; local code=$?; kill $guard 2>/dev/null
  local at=1 n why=""
  (( code == 0 )) || why="it stopped with $code"
  for want; do
    n=$(tail -n +$at $run/said | grep -nE -m1 -- "$want" | cut -d: -f1)
    [[ -n $n ]] && at=$((at + n)) || { why="never said: $want"; break }
  done
  if [[ -z $why ]]; then (( good++ )); print "ok    $name"; else (( bad++ )); print "WRONG $name: $why"; sed 's/^/        /' $run/said; fi
}

check "opens under the pointer" "hover; wait 0.9; state; words" "open=true page=home" "Good (morning|afternoon|evening|night)" "Home \| .*All tools"
check "closes when it leaves" "hover; wait 0.9; state; away; wait 0.9; state" "open=true" "open=false"
check "stays while pinned" "open; wait 0.4; press Keep Nook; away; wait 0.9; state; words" "open=true.*pinned=true" "Stays open"
check "typing a sum" "open; wait 0.4; type 20% of 85; wait 0.2; words; key return; wait 0.2; state; words" "17, Return copies it" "page=home.*query=\"\"" "Copied 17"
check "typing an app" "open; wait 0.8; type calcul; wait 0.4; words" "Calculator, App \| .*Search the web"
check "typing keeps every letter" "open; wait 0.3; type qwertyuiop; state" "query=\"qwertyuiop\""
check "moving through results" "open; wait 0.8; type cal; wait 0.3; key down; key down; key up; state" "page=all"
check "esc goes back, then closes" "open; wait 0.3; page all; type abc; key esc; state; key esc; state; key esc; wait 0.6; state" "page=all.*query=\"\"" "page=home" "open=false"
check "arrows change page" "open; wait 0.3; key right; wait 0.2; state; key left; wait 0.2; state" "page=all" "page=home"
check "numbers open pages" "open; wait 0.3; key cmd+1; state; key cmd+f; state" "page=home" "page=all"
check "opened and closed in a hurry" "open; close; open; wait 0.1; close; open; wait 0.7; state; close; wait 0.6; state" "open=true" "open=false"
set=("appearance.motion -string reduced")
check "with reduced motion" "open; wait 0.4; page all; wait 0.2; state; close; wait 0.4; state" "open=true page=all" "open=false"

print "\n$good right, $bad wrong"
(( bad == 0 ))
