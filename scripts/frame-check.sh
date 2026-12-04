#!/bin/bash
# Frame-by-frame check of the folder opening and the book reader's zoom (the reader only if
# there is a current book). FrameProbe logs every display frame; this fails on:
#   folder  the window moving or resizing while you can see it, one tile half the way behind
#           another (pieces, not one motion), or never fully opening
#   reader  what you see dipping once the page is fully shown (flicker), or brightening on close
# Usage: scripts/frame-check.sh [runs] [-v]   (-v prints every frame)
set -uo pipefail
runs=${1:-2}
verbose=${2:-}
nook=~/Applications/Nook.app/Contents/MacOS/Nook
log="$HOME/Library/Application Support/Nook/frames.log"
defaults write app.nook.Nook debugFrames -bool YES
trap 'defaults delete app.nook.Nook debugFrames 2>/dev/null' EXIT

check() {  # $1 = label the log must start with
    [[ $verbose == -v ]] && cat "$log"
    awk -v want="$1" -F'\t' '
        NR == 1 { if ($0 != "# " want) { print "  no " want " frames (closed early?)"; bad = 1; exit } next }
        NR == 2 { for (i = 1; i <= NF; i++) col[$i] = i; next }
        { n++; if (t != "" && $1 - t > 25) late++; t = $1 }
        want ~ /^folder/ {
            vis = $col["shown"] && $col["folder"] > 0.01
            frame = $col["x"] " " $col["top"] " " $col["w"] " " $col["h"]
            if (vis && was != "" && frame != was) { print "  window moved at " $1 " ms: " was " -> " frame; bad = 1 }
            if (vis) was = frame
            lo = 9; hi = -9; tiles = 0
            for (i = col["folder"] + 1; i <= NF; i++) if ($i >= 0) { tiles++; if ($i < lo) lo = $i; if ($i > hi) hi = $i }
            if (want == "folder open") {
                if (tiles && hi - lo > spread) spread = hi - lo
                if ($col["folder"] >= 0.99 && tiles && lo >= 0.99) full = 1
            }
        }
        want ~ /close$/ && want !~ /^folder/ && $4 > prev + 0.005 && prev != "" { print "  brightens at " $1 " ms"; bad = 1 }
        want ~ /open$/ && want !~ /^folder/ { if ($4 >= 0.999) full = 1; if (full && $4 < 0.99) { print "  flicker at " $1 " ms: seen " $4; bad = 1 } }
        { prev = $4 }
        END {
            if (want ~ /open$/ && !full) { print "  never fully open"; bad = 1 }
            if (want == "folder open" && spread > 0.5) { printf "  tiles drift apart: %.2f between first and last\n", spread; bad = 1 }
            extra = want == "folder open" ? sprintf(", spread %.2f", spread) : ""
            printf "  %-12s %d frames, %d late%s%s\n", want, n, late, extra, bad ? "  FAIL" : "  ok"
            exit bad
        }' "$log"
}

fail=0
"$nook" folder close >/dev/null 2>&1
"$nook" book close >/dev/null 2>&1; sleep 1
book=$("$nook" book status 2>/dev/null | grep -qv "No book" && echo yes)
for i in $(seq "$runs"); do
    echo "run $i"
    rm -f "$log"; "$nook" folder >/dev/null; sleep 1.2; check "folder open" || fail=1
    rm -f "$log"; "$nook" folder close >/dev/null; sleep 1.2; check "folder close" || fail=1
    [[ $book ]] || continue
    rm -f "$log"; "$nook" book show >/dev/null; sleep 1.2; check open || fail=1
    rm -f "$log"; "$nook" book close >/dev/null; sleep 1.2; check close || fail=1
done
exit $fail
