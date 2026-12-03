#!/bin/bash
# Frame-by-frame check of the book reader's zoom in and out (needs a current book).
# Logs every display frame through FrameProbe and fails on flicker: on open, what you see
# must never dip once the page is fully shown; on close, it must only ever fade.
# Usage: scripts/frame-check.sh [runs]   (prints each frame with -v as the 2nd argument)
set -uo pipefail
runs=${1:-2}
nook=~/Applications/Nook.app/Contents/MacOS/Nook
log="$HOME/Library/Application Support/Nook/frames.log"
defaults write app.nook.Nook debugFrames -bool YES
trap 'defaults delete app.nook.Nook debugFrames 2>/dev/null' EXIT

check() {  # $1 = open|close
    [[ ${2:-} == -v ]] && cat "$log"
    awk -v want="$1" '
        NR == 1 && $2 != want { print "  no " want " frames logged"; bad = 1; exit }
        NR <= 2 { next }
        { n++; if (prev_t != "" && $1 - prev_t > 25) gaps++; prev_t = $1 }
        want == "open" && $4 >= 0.999 { full = 1 }
        want == "open" && full && $4 < 0.99 { print "  flicker at " $1 " ms: seen " $4; bad = 1 }
        want == "close" && prev != "" && $4 > prev + 0.005 { print "  brightens at " $1 " ms: " prev " -> " $4; bad = 1 }
        { prev = $4 }
        END {
            if (want == "open" && !full) { print "  never fully shown"; bad = 1 }
            printf "  %-5s %d frames, %d late%s\n", want, n, gaps, bad ? "  FAIL" : "  ok"
            exit bad
        }' "$log"
}

"$nook" book close >/dev/null 2>&1; sleep 1
fail=0
for i in $(seq "$runs"); do
    echo "run $i"
    "$nook" book show >/dev/null || { echo "  no book to open"; exit 2; }
    sleep 1.2; check open "${2:-}" || fail=1
    "$nook" book close >/dev/null
    sleep 1.2; check close "${2:-}" || fail=1
done
exit $fail
