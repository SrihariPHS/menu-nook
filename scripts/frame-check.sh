#!/bin/bash
# Frame-by-frame check of the notch opening and the book reader's zoom.
# FrameProbe logs every display frame. Run 1 also films the reader 30 times a second (which
# costs frames, so smoothness is judged on the later, unfilmed runs). Fails on:
#   notch   its top or width changing while it opens, going backwards, or skipping to the end
#   reader  what you see dipping once the page is fully shown (flicker), brightening on close, or
#           the card leaping more than 12% of its size in one 60 Hz frame (reads as choppy)
#   all     unfilmed: more than 3 dropped frames (stutter)
# How pages change inside the notch is measured by scripts/notch-check.sh (PARTS=motion).
# Usage: scripts/frame-check.sh [runs] [-v|--notch-only]   (default 2 runs; -v prints every frame)
# Each check's log and contact sheet are saved in a folder printed at the end.
set -uo pipefail
runs=${1:-2}
verbose=${2:-}
nook=/Applications/Nook.app/Contents/MacOS/Nook
[[ -x $nook ]] || nook=~/Applications/Nook.app/Contents/MacOS/Nook
dir="$HOME/Library/Application Support/Nook"
log="$dir/frames.log"
sheets="${TMPDIR:-/tmp/}nook-frames"
mkdir -p "$sheets"
defaults write app.nook.Nook debugFrames -bool YES
trap 'defaults delete app.nook.Nook debugFrames 2>/dev/null; defaults delete app.nook.Nook debugNoFilm 2>/dev/null' EXIT
# Frames only tick, and animations only run, while the display is lit: keep it awake meanwhile.
caffeinate -u -t 5 & caffeinate -d -w $$ &
sleep 2

check() {  # $1 = label the log must start with, $2 = name for the contact sheet
    [[ $verbose == -v ]] && cat "$log"
    [[ -f $dir/frames.png ]] && mv "$dir/frames.png" "$sheets/$2.png"
    [[ -f $log ]] && cp "$log" "$sheets/$2.log"
    awk -v want="$1" -v name="$2" -v filmed="$filmed" -F'\t' '
        NR == 1 { if ($0 != "# " want) { print "  no " want " frames (closed early?)"; bad = 1; exit } next }
        NR == 2 { for (i = 1; i <= NF; i++) { col[$i] = i; if ($i ~ /^t[0-9]+$/) tcol[++nt] = i } next }
        { n++; if (t != "" && $1 - t > 25) late++; t = $1 }
        want == "notch open" {
            p = $col["progress"]
            if (n == 1) { top = $col["top"]; width = $col["width"] }
            if ($col["top"] != top || $col["width"] != width || p < previous - 0.02) bad = 1  # a soft landing may settle back a touch
            if (p > 0 && p < 0.99) intermediate++
            previous = p
            motion = $col["motion"]
        }
        want == "close" && $4 > prev + 0.005 && prev != "" { print "  brightens at " $1 " ms"; bad = 1 }
        want == "open" { if ($4 >= 0.999) full = 1; if (full && $4 < 0.99) { print "  flicker at " $1 " ms: seen " $4; bad = 1 } }
        want ~ /^(open|close)$/ {
            # A big page that moves too far each frame looks like a low frame rate.
            if ($3 > 0.05 && pcard > 0.05 && $1 > pt) {
                leap = ($5 - pscale) * 16.7 / ($1 - pt); if (leap < 0) leap = -leap
                if (leap > maxleap) maxleap = leap
            }
            pcard = $3; pscale = $5; pt = $1
        }
        { prev = $4 }
        END {
            if (want == "notch open" && (previous < 0.99 || (motion && intermediate < 2))) {
                print "  notch skipped expansion or did not settle"; bad = 1
            }
            if (want == "open" && !full) { print "  never fully open"; bad = 1 }
            if (!filmed && late > 3) { print "  stutters: " late " dropped frames"; bad = 1 }
            if (maxleap > 0.12) { printf "  choppy: the card leaps %.0f%% of its size in one frame\n", maxleap * 100; bad = 1 }
            extra = maxleap ? sprintf(", max leap %.0f%%", maxleap * 100) : ""
            smooth = filmed ? "filmed" : late + 0 " late"
            printf "  %-20s %d frames, %s%s%s\n", name, n, smooth, extra, bad ? "  FAIL" : "  ok"
            exit bad
        }' "$log"
}

step() {  # $1 = nook arguments, $2 = expected label, $3 = name
    rm -f "$log" "$dir/frames.png"
    "$nook" $1 >/dev/null
    sleep 1.2
    # The log is written when recording stops; give a slow one up to 3 s more.
    for _ in 1 2 3 4 5 6; do [[ -f $log ]] && break; sleep 0.5; done
    check "$2" "$3" || fail=1
}

fail=0
book=""
if [[ $verbose != --notch-only ]]; then
    "$nook" book close >/dev/null 2>&1; sleep 1
    book=$("$nook" book status 2>/dev/null | grep -qv "No book" && echo yes)
fi
for i in $(seq "$runs"); do
    filmed=$(( i == 1 ))
    if (( filmed )); then defaults delete app.nook.Nook debugNoFilm 2>/dev/null; else defaults write app.nook.Nook debugNoFilm -bool YES; fi
    echo "run $i$( (( filmed )) && echo ", filmed")"
    "$nook" notch close >/dev/null; sleep 0.4
    # Measure geometry only. Do not capture task names or parked filenames.
    filmed=0
    step "notch show" "notch open" "notch-open-$i"
    filmed=$(( i == 1 ))
    "$nook" notch close >/dev/null; sleep 0.4
    [[ $verbose == --notch-only ]] && continue
    [[ $book ]] || continue
    step "book show" open reader-open
    step "book close" close reader-close
done
echo "contact sheets: $sheets"
exit $fail
