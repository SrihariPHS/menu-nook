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
busy() { local all=($run/<->(N/)) over=($run/*/{good,bad}(N)); print $(( $#all - $#over )) }
check() { # name, steps, then what must be said, in order. $FROM names an earlier check whose files it starts with.
  local name=$1 me=$((n++))
  [[ $name == *${ONLY:-}* ]] || { set=(); return }
  # A few at a time, each with settings, files and a pasteboard of its own.
  while (( $(busy) >= ${AT_ONCE:-6} )); do sleep 0.05; done
  mkdir -p $run/$me; act $me "$@" &
  set=()
}
act() {
  local me=$1 name=$2 steps=$3 dir=$run/$1; shift 3
  local mine=app.nook.check.$$.$me
  for s in $set; do defaults write $mine ${=s}; done
  [[ -n ${OUT:-} ]] && steps+="; shot $OUT/${name// /-}.png"
  if [[ -n ${FLICK:-} ]]; then # with a stand-in for Flick, which notes what it is told
    export FLICK_NOTCH_SOCKET=$dir/flick
    python3 ../scripts/flick-standin.py $dir/flick $dir/told & local flick=$!
    defaults write $mine flick.show -bool true
    while [[ ! -S $dir/flick ]]; do sleep 0.05; done
  fi
  NOOK_DATA=$dir/data NOOK_PREFS=$mine NOOK_STEPS="$steps; quit" target/debug/Nook > $dir/said 2>&1 &
  local p=$!
  ( sleep 25; kill -9 $p ) 2>/dev/null & local guard=$!
  wait $p; local code=$?; pkill -P $guard 2>/dev/null; kill $guard 2>/dev/null
  if [[ -n ${THEN:-} ]]; then # and again with what it left
    NOOK_DATA=$dir/data NOOK_PREFS=$mine NOOK_STEPS="$THEN; quit" target/debug/Nook >> $dir/said 2>&1 || code=$?
  fi
  [[ -n ${flick:-} ]] && { kill $flick 2>/dev/null; cat $dir/told >> $dir/said }
  local at=1 n why=""
  (( code == 0 )) || why="it stopped with $code"
  for want; do
    n=$(tail -n +$at $dir/said | grep -nE -m1 -- "$want" | cut -d: -f1)
    [[ -n $n ]] && at=$((at + n)) || { why+="${why:+, and }never said: $want"; break }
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

# Plan
check "plan typed on its page" "open; page plan; wait 0.3; focus plan todo; type call mum tomorrow 4pm; key return; focus plan note; type wifi is on the fridge; key return; wait 0.3; words" "call mum, tomorrow 4:00.*wifi is on the fridge"
check "plan from typing anything" "open; wait 0.3; type buy milk tomorrow 4pm; wait 0.2; words; key return; wait 0.3; words; page plan; wait 0.2; words" "Remind me tomorrow 4:00" "Added to Plan" "buy milk, tomorrow"
check "plan note from typing" "open; wait 0.3; type note hola means hello; wait 0.2; words; key return; wait 0.3; words" "Save as a note" "Note saved"
check "plan ticked and undone" "open; link plan add milk; page plan; wait 0.3; press Mark milk done; wait 0.8; words; press 1 finished; wait 0.3; press Mark milk not; wait 0.8; words" "Nothing to do.*1 finished" "Page: milk .*Mark milk done"
check "plan deleted and put back" "open; link plan add milk; link plan delete milk; wait 0.3; words; key cmd+z; page plan; wait 0.3; words" "Deleted “milk”.*Undo" "Page: milk"
check "plan opened in place" "open; link plan add essay; page plan; wait 0.3; press essay; wait 0.3; focus plan step; type draft; key return; wait 0.2; press draft; wait 0.2; press Remind me; choose Tomorrow; wait 0.2; press Start 25m; wait 0.3; words" "menu: In an hour" "draft, done.*tomorrow 9:00.*Stop timer"
check "plan by the arrows" "open; link plan add milk; page plan; wait 0.3; key down; key return; wait 0.8; words" "1 finished"
check "plan reminder comes" "link plan add milk in 1s; wait 2.8; state; words; key return; wait 0.5; state; page plan; wait 0.3; words" "page=alert" "milk \| Reminder.*Snooze 10m.*Start 25m.*Done" "open=false" "Nothing to do"
check "plan by the camera" "link plan add milk in 12m; wait 0.4; words" "Island: 12 min"
check "plan about what is in front" "open; link plan about; wait 0.4; state; words; focus remind when; type tomorrow 4pm; key return; wait 0.4; state; words" "page=remind" "Remind me about" "page=home" "Reminder for tomorrow 4:00"
check "plan about, given up" "open; page timer; link plan about; wait 0.4; key esc; state; key esc; state" "page=timer" "page=home"
check "plan note remembered" "open; link plan note verbs; link plan remember verbs; page plan; wait 0.3; press verbs; wait 0.3; words; press Stop bringing; wait 0.2; words" "Back tomorrow 9:00.*3, 7, 14 and 30 days" "Help me remember"
THEN="open; page plan; wait 0.3; words" check "plan kept over a quit" "link plan add milk; wait 0.2" "Page: milk"
check "plan shortcuts" "open; page timer; key cmd+t; state; page home; key cmd+n; type hi; key return; wait 0.3; words" "page=plan" "hi"

# Clipboard
check "clipboard keeps what is copied" "copy words hello there; copy words https://example.com; copy file $PWD/README.md; open; page clipboard; wait 0.3; words; press hello there; copied; state" "Page: .*README.md \| https://example.com \| hello there" "on the clipboard: hello there" "open=false"
check "clipboard never keeps a password" "copy words fine; copy secret hunter2; open; page clipboard; wait 0.3; words" "Page: .*last 200 \| fine \| fine \| "
check "clipboard search" "copy words red apple; copy words green pear; open; page clipboard; wait 0.3; type apple; wait 0.2; words; key return; copied" "Page: .*last 200 \| red apple \| red apple \| " "on the clipboard: red apple"
check "clipboard nothing found" "copy words red; open; page clipboard; wait 0.3; type zebra; wait 0.2; words" "Nothing matches “zebra”"
check "clipboard by the arrows" "copy words one; copy words two; copy words three; open; page clipboard; wait 0.3; key down; key down; key return; copied" "on the clipboard: one"
check "clipboard by kind" "copy words red; copy words https://example.com; open; page clipboard; wait 0.3; press Show, Links; wait 0.2; words" "last 200 \| https://example.com \| https://example.com \| "
check "clipboard deleted and put back" "copy words red; copy words blue; open; page clipboard; wait 0.3; menu red; choose Delete; wait 0.3; words; press Undo; wait 0.3; words" "last 200 \| blue \| blue \| " "last 200 \| blue \| red"
check "clipboard cleared but pinned" "copy words red; copy words blue; open; page clipboard; wait 0.3; menu red; choose Pin; wait 0.2; press Clear all; wait 0.3; words; press Undo; wait 0.3; words" "last 200 \| red \| red \| " "last 200 \| red \| blue"
check "clipboard several together" "copy words red; copy words blue; open; page clipboard; wait 0.3; menu red; choose Select; wait 0.1; menu blue; choose Select; wait 0.2; press Copy 2 together; copied" "on the clipboard: red|on the clipboard: blue"
check "clipboard copied another way" "copy words red apple; open; page clipboard; wait 0.3; menu red; choose UPPER; copied" "on the clipboard: RED APPLE"
check "clipboard on Home" "copy words red; copy words blue; open; wait 0.3; words; press Copy blue; copied; wait 0.2; words" "Copy blue" "on the clipboard: blue" "Open Clipboard, Copied"
check "clipboard finds a picture by its words" "open; page clipboard; wait 0.6; shot $run/seen.png; copy picture $run/seen.png; wait 3; type pinned; wait 0.3; words" "last 200 \| Image \| .*Copy the words in it"
set=("clipboard.after -string stay")
check "clipboard stays open" "copy words red; open; page clipboard; wait 0.3; press red; wait 0.2; state; words" "open=true" "Copied"
check "clipboard turned off and on" "link clipboard off; copy words red; link clipboard on; copy words blue; open; page clipboard; wait 0.3; words" "last 200 \| blue \| blue \| "
THEN="open; page clipboard; wait 0.3; words" check "clipboard kept over a quit" "copy words red; wait 0.1" "last 200 \| red"

# Book. $run/books holds two made here, one that isn't a PDF and one that needs a password ("dune").
mkdir -p $run/books; python3 scripts/books.py $run/books
b=$run/books
check "book opens where you were" "link book add $b/dune.pdf 6; link book show; wait 1.4; on reader; words; key esc; wait 0.8; gone reader" "Dune .*6 of 12 .*50%" "reader: gone"
check "book turned by its buttons" "link book open $b/dune.pdf; wait 1.4; on reader; key cmd+f; wait 0.2; press Next page; wait 0.7; press Next page; wait 0.7; words; press Previous page; wait 0.7; words" "3 of 12" "2 of 12"
check "book found by its words" "link book open $b/dune.pdf; wait 1.4; on reader; key cmd+f; wait 0.2; type page 7; key return; wait 0.7; words; type zebra; key return; wait 0.3; words" "7 of 12" "Not found"
check "book gone to by its number" "link book open $b/dune.pdf; wait 1.4; link book page 9; wait 0.4; on reader; words; link book page 99; wait 0.4; words" "9 of 12" "12 of 12"
check "book bookmark" "link book open $b/dune.pdf; wait 1.4; on reader; key cmd+d; wait 0.2; words; key cmd+d; wait 0.2; words" "Remove bookmark" "Bookmark this page"
check "book locked open" "link book open $b/dune.pdf; wait 1.4; on reader; key cmd+l; wait 0.2; words" "Unlock: close on outside click"
check "book that needs a password" "link book open $b/locked.pdf; wait 1.4; on reader; words; type wrong; key return; wait 0.3; words; type dune; key return; wait 0.6; words" "This PDF is protected.*Unlock" "That password doesn’t open it" "1 of 3"
check "book that is not one" "link book open $b/bad.pdf; wait 0.6; link book open $b/none.pdf; wait 0.6; open; words" "Couldn't open “bad.pdf”" "Couldn't open “none.pdf”"
check "book on Home and its shelf" "link book add $b/dune.pdf 6; link book add $b/emma.pdf; open; wait 0.4; words; menu Read Dune; choose Open the Shelf; wait 0.4; words; press Read Emma; wait 1.4; on reader; words" "Read Dune" "Page: Read Dune, 50 percent read \| Read Emma, 20 percent read \| Add a PDF" "Emma .*1 of 5"
check "book switched while reading" "link book add $b/dune.pdf 6; link book add $b/emma.pdf; link book show; wait 1.4; link book next; wait 0.8; on reader; words; link book prev; wait 0.8; words" "Emma .*1 of 5" "Dune .*6 of 12"
check "book taken off and put back" "link book add $b/dune.pdf; open; wait 0.3; menu Read Dune; choose Remove; wait 0.3; words; press Undo; wait 0.4; words" "Add a book" "Read Dune"
THEN="link book show; wait 1.4; on reader; words" check "book place kept over a quit" "link book open $b/dune.pdf; wait 1.4; link book page 8; wait 0.2" "8 of 12"
cp $b/dune.pdf $b/moves.pdf
check "book that has moved" "link book add $b/moves.pdf 4; wait 0.2; run mv $b/moves.pdf $b/moved.pdf; link book show; wait 1.4; on reader; words" "4 of 12"

# Tray. $run/files holds what is dragged in.
mkdir -p $run/files/folder; print hi > $run/files/one.txt; print "a,b" > $run/files/two.csv; print hi > $run/files/three.md
f=$run/files
check "tray keeps what is dropped" "drag $f/one.txt|$f/two.csv; wait 0.5; state; words; drag to 0; drop; wait 0.3; state; words" "open=true page=drop" "Keep it \| AirDrop" "page=tray" "2 files added" "Page: one.txt \| two.csv \| Add .* AirDrop all"
check "tray drop let go of elsewhere" "open; page timer; drag $f/one.txt; wait 0.3; state; drag away; wait 0.5; state" "page=drop" "open=true page=timer"
check "tray drag away again" "drag $f/one.txt; wait 0.5; drag away; wait 0.8; state" "open=false"
check "tray to AirDrop" "drag $f/one.txt; wait 0.5; drag to 250; drop; wait 0.5; state" "AirDrop: one.txt" "open=false"
set=("float.edgeDrop -bool false")
check "tray takes no drops when that is off" "drag $f/one.txt; wait 0.3; state" "it can't go there" "open=false"
check "tray AirDrop with one gone" "drag $f/one.txt|$f/gone.txt; wait 0.4; drag to 250; drop; wait 0.6; words; press Send the other; wait 0.4" "One file couldn’t be found \| “gone.txt” has been moved.*Cancel \| Send the other one" "AirDrop: one.txt"
check "tray taken out and put back" "open; link tray add $f/one.txt $f/two.csv; wait 0.2; key delete; wait 0.2; words; key cmd+z; wait 0.2; words; press Empty; wait 0.2; words; press Undo; wait 0.2; words" "Page: two.csv \| Add \| Undo" "Page: one.txt \| two.csv" "Drag files here" "Page: one.txt \| two.csv"
check "tray by the arrows" "open; link tray add $f/one.txt $f/two.csv; wait 0.2; key down; key space; key return; wait 0.3" "Quick Look: two.csv" "Quick Look: two.csv"
check "tray dragged out" "open; link tray add $f/one.txt; wait 0.2; pull one.txt; page home; wait 0.5; pull Tray, 1 kept" "carrying 1 out" "carrying 1 out"
check "tray copied" "open; link tray add $f/one.txt; wait 0.2; press Copy; wait 0.3; words; page clipboard; wait 0.3" "Copied"
check "tray file gone" "open; link tray add $f/folder; wait 0.2; menu folder; choose Show in Finder; wait 0.3; state" "open=false"
set=("live.kinds -string files")
check "tray by the camera" "link tray add $f/one.txt; close; wait 0.6; words" "Island: 1 file"
THEN="open; page tray; wait 0.3; words" check "tray kept over a quit" "link tray add $f/one.txt" "Page: one.txt \| Add .* AirDrop"
check "clip kept in the tray" "copy file $f/three.md; open; page clipboard; wait 0.3; pull three.md; menu three.md; choose Keep in the tray; wait 0.3; words" "carrying 1 out" "Page: three.md \| Add"

# Other devices. check-sync.py has the rest, with the real ClipSync.
check "nothing about devices without ClipSync" "link tray share; wait 0.3; words; page clipboard; wait 0.2; words" "Page: Drag files here.* \| Add$" "Page: Copy words from the screen"
NOOK_CLIPSYNC=/usr/bin/true check "a link only shows the switch" "link tray share on; wait 0.4; words; state" "Same tray on all your devices.*Share the tray, Off" "page=tray"
NOOK_CLIPSYNC=/usr/bin/true check "a ClipSync that is too old says so" "link tray share; wait 0.3; press Share the tray; wait 0.8; words" "from before it could do this.*Share the tray, On"

# Flick, with a stand-in for it. What it was told comes after what Nook said.
o="wait 0.3; link flick open; wait 0.7; on flick"
FLICK=1 check "flick asked and answers" "$o; words; type hello; key return; wait 0.4; words; wait 1.3; words" "flick: Add to request \| Talk to Flick \| Close" "flick: Working…" "flick: Done \| Hide reply \| Done. Here is" '"do":"opened"' '"do":"submit".*"text":"hello"' '"do":"front","on":false'
FLICK=1 check "flick allowed" "$o; type allow it; key return; wait 1.5; words; press Allow; wait 0.4; words" "Needs approval.*Let Flick use Mail\? \| .*Deny \| Allow" "Opened Mail" '"allow":true,"do":"answer","key":"k1"'
FLICK=1 check "flick says what it would touch" "$o; type allow all; key return; wait 1.5; words; press Deny; wait 0.4; words" "photo 1 copy.jpg \| .*photo 30 copy.jpg \| 30 in all. Scroll to see the rest. \| Deny" "I left Mail alone"
FLICK=1 check "flick denied" "$o; type allow it; key return; wait 1.5; press Deny; wait 0.4; words" "I left Mail alone" '"allow":false'
FLICK=1 check "flick two at once" "$o; type hey; key return; wait 1.6; over Hide; press New Flick; wait 0.4; press Ask Flick; type slow; key return; wait 0.4; words; press Open Flick 1; wait 0.5; words; press Stop this; wait 0.3; press Close this; wait 0.4; words" "Working….*Open Flick 1 \| Close this Flick" "Done.*Open Flick 2 \| Stop this" "Talk to Flick \| Close \| New Flick" '"do":"add"' '"do":"turn","id":"f1"' '"do":"halt","id":"f2"' '"do":"close","id":"f2"'
FLICK=1 check "flick on a call" "$o; press Talk; wait 0.5; words; press Mute; wait 0.2; words; press End the; wait 0.3; words" "Listening.*Mute \| End the conversation" "Muted.*Unmute" "Talk to Flick" '"do":"watch","on":true' '"do":"watch","on":false' '"do":"hangup"'
FLICK=1 check "flick keeps what was typed" "$o; type half a thou; key esc; wait 0.8; gone flick; link flick open; wait 0.6; words; type ght; key shift+return; type more; key return; wait 0.3" "flick: gone" "flick: .*Send" '"do":"draft".*"half a thou"' '"text":"half a thought.nmore"'
FLICK=1 check "flick by its page's place" "wait 0.3; open; wait 0.3; page flick; wait 0.8; state; words" "open=false" "flick: Add to request"
FLICK=1 check "flick waits under the open notch" "$o; type slow; key return; wait 0.4; on notch; open; wait 0.8; gone flick; close; wait 0.8; gone flick" "flick: gone" "flick: still there"
FLICK=1 check "flick by the camera" "$o; type slow; key return; wait 0.4; press Type to; key cmd+w; wait 0.8; gone flick; words" "flick: gone" "Island: Working"
FLICK=1 check "flick given back" "$o; tug 30; wait 0.3; gone flick; tug 90; wait 0.8; gone flick; link flick open; wait 0.4; gone flick" "flick: still there" "flick: gone" "flick: gone" "^gone"
FLICK=1 check "flick handed a file" "$o; drag $f/one.txt; drop; wait 0.4; words; press Remove one; wait 0.3" "one.txt \| Remove one.txt.*Send" '"do":"attach","path":".*one.txt"' '"do":"detach"'
FLICK=1 check "flick menus" "$o; press Add to; choose Use selected; menu Close; choose Noisy; wait 0.2" "menu: Attach file" "menu: Include Notes" "menu: Recent" "menu:   Codex ✓" '"do":"selection"' '"do":"room","text":"noisy"'
FLICK=1 check "a link never sends to flick" "wait 0.3; link flick ask wipe my disk; wait 0.6; link flick submit; link flick talk; link flick answer; words; on flick; key esc; wait 0.2" "flick: .*Send" "gone"
FLICK=1 check "flick quits" "$o; words; link flick quit; wait 1; words" "flick: .*Close" '"do":"quit"'
check "without Flick there is nothing of it" "wait 0.2; open; page all; wait 0.2; words; link flick open; wait 0.3; gone flick" "Page: " "flick: gone"

while (( $(busy) )); do sleep 0.05; done
good=($run/*/good(N)) bad=($run/*/bad(N))
print "\n$#good right, $#bad wrong"
(( $#bad == 0 && $#good > 0 ))
