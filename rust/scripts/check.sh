#!/bin/zsh
# Opens, types in, presses and closes the real notch, in a copy with settings, files and a pasteboard of its own. Presses
# and keys are made inside it, so your pointer, keyboard and clipboard are never touched. It shows on screen for a moment.
#   rust/scripts/check.sh              everything
#   ONLY=typing rust/scripts/check.sh  the ones with this in their name
#   OUT=/tmp/pages rust/scripts/check.sh   keeps a picture of each page too
set -uo pipefail
cd ${0:A:h}/..
cargo build -q -p nook --features check || exit 1
run=$(mktemp -d); trap "rm -rf $run" EXIT
[[ -n ${OUT:-} ]] && mkdir -p $OUT
# With the display asleep there is nowhere for a notch to be.
caffeinate -u -t 5 & caffeinate -d -w $$ &
# Settings for the next check, as "key type value".
typeset -a set=()
typeset -i n=0 at=0
busy() { local all=($run/*(N/)) over=($run/*/{good,bad}(N)); print $(( $#all - $#over )) }
check() { # name, steps, then what must be said, in order. $FROM names an earlier check whose files it starts with.
  local name=$1 me=$((n++))
  [[ $name == *${ONLY:-}* ]] || { set=(); return }
  # A few at a time, each with settings, files and a pasteboard of its own.
  while (( $(busy) >= ${AT_ONCE:-4} )); do sleep 0.05; done
  mkdir -p $run/$me; act $me "$@" &
  set=()
}
act() {
  local me=$1 name=$2 steps=$3 dir=$run/$1; shift 3
  local mine=app.nook.check.$$.$me
  for s in $set; do defaults write $mine ${=s}; done
  [[ -n ${OUT:-} ]] && steps+="; shot $OUT/${name// /-}.png"
  NOOK_DATA=$dir/data NOOK_PREFS=$mine NOOK_STEPS="$steps; quit" target/debug/Nook > $dir/said 2>&1 &
  local p=$!
  ( sleep 25; kill -9 $p ) 2>/dev/null & local guard=$!
  wait $p; local code=$?; pkill -P $guard 2>/dev/null; kill $guard 2>/dev/null
  if [[ -n ${THEN:-} ]]; then # and again with what it left
    NOOK_DATA=$dir/data NOOK_PREFS=$mine NOOK_STEPS="$THEN; quit" target/debug/Nook >> $dir/said 2>&1 || code=$?
  fi
  local at=1 n why=""
  (( code == 0 )) || why="it stopped with $code"
  for want; do
    n=$(tail -n +$at $dir/said | grep -nE -m1 -- "$want" | cut -d: -f1)
    [[ -n $n ]] && at=$((at + n)) || { why="never said: $want"; break }
  done
  defaults delete $mine 2>/dev/null
  if [[ -z $why ]]; then print "ok    $name"; touch $dir/good; else print "WRONG $name: $why\n$(sed 's/^/        /' $dir/said)"; touch $dir/bad; fi
}

check "opens under the pointer" "hover; wait 0.9; state; words" "open=true page=home" "Good (morning|afternoon|evening|night)" "Home \| .*All tools"
check "closes when it leaves" "hover; wait 0.9; state; away; wait 0.9; state" "open=true" "open=false"
check "stays while pinned" "open; wait 0.4; press Keep Nook; away; wait 0.9; state; words" "open=true.*pinned=true" "Stays open"
check "typing a sum" "open; wait 0.4; type 20% of 85; wait 0.2; words; key return; wait 0.2; state; words" "17, Return copies it" "page=home.*query=\"\"" "Copied 17"
check "typing an app" "open; wait 0.8; type calcul; wait 0.4; words" "Calculator, App \| .*Search the web"
check "typing keeps every letter" "open; wait 0.3; type qwertyuiop; state" "query=\"qwertyuiop\""
check "moving through results" "open; wait 0.8; type cal; wait 0.3; key down; key down; key up; state" "page=all"
check "esc goes back, then closes" "open; wait 0.3; page all; type abc; key esc; state; key esc; state; key esc; wait 0.6; state" "page=all.*query=\"\"" "page=home" "open=false"
check "arrows change page" "open; wait 0.3; key right; wait 0.2; state; key left; wait 0.2; state" "page=timer" "page=home"
check "numbers open pages" "open; wait 0.3; key cmd+1; state; key cmd+f; state" "page=home" "page=all"
check "opened and closed in a hurry" "open; close; open; wait 0.1; close; open; wait 0.7; state; close; wait 0.6; state" "open=true" "open=false"
set=("appearance.motion -string reduced")
check "with reduced motion" "open; wait 0.4; page all; wait 0.2; state; close; wait 0.4; state" "open=true page=all" "open=false"

# Timer
check "timer from the dial" "open; page timer; wait 0.3; press Start 25; wait 0.3; words; page home; wait 0.2; words" "Timer, 1" "Started 25m.*Pause timer" "(25:00|24:5.).*Running"
check "timer typed" "open; wait 0.3; type 25m tea; wait 0.2; words; key return; wait 0.3; words; page timer; wait 0.2; words" "Start a timer, 25m, tea" "tea started" "Ends"
check "timer on its page" "open; page timer; wait 0.3; focus timer; type 90s egg; key return; wait 0.3; words" "Started egg.*1:(30|29)"
check "timer said wrong" "open; page timer; wait 0.3; focus timer; type soon; key return; wait 0.2; words" "Try 25m, 1h30, 90s or 3:30pm"
check "timer dial by keys" "open; page timer; wait 0.3; key up; wait 1.2; words" "Start 30 minute timer"
check "timer stopped and put back" "open; link timer 25m tea; page timer; wait 0.3; press Stop; wait 0.3; words; press Undo; wait 0.3; words" "tea stopped" "Put back" "Ends"
check "timer paused" "open; link timer 25m tea; page timer; wait 0.3; press Pause; wait 0.2; words" "Paused.*Resume timer"
set=("timer.alert.overlay -bool true")
check "timer ends" "link timer 1s tea; wait 2.6; state; words; key return; wait 0.6; state" "open=true page=alert.*pinned=true" "tea \| 1s timer finished.*Snooze 5m.*Done" "open=false"
set=("timer.alert.overlay -bool true")
check "timer ends behind a page" "open; link timer 1s tea; wait 2.6; state; key return; wait 0.4; state" "page=alert" "open=true page=home"
check "timer studying" "link say line study maths 25/5x4; wait 0.5; words; page timer; wait 0.2; words" "Studying maths" "Round 1 of 4"
check "timer by the camera" "link timer 25m tea; wait 0.4; words" "Island: .*25m"
THEN="open; page timer; wait 0.3; words" check "timer kept over a quit" "link timer 25m tea; wait 0.3" "Ends"

while (( $(busy) )); do sleep 0.05; done
good=($run/*/good(N)) bad=($run/*/bad(N))
print "\n$#good right, $#bad wrong"
(( $#bad == 0 && $#good > 0 ))
