#!/bin/bash
# Frame-by-frame check of the folder, each tool's panel and the book reader's zoom.
# FrameProbe logs every display frame. Run 1 also films the folder 30 times a second (which
# costs frames, so smoothness is judged on the later, unfilmed runs). Fails on:
#   folder  the window moving or resizing while you can see it, one tile half the way behind
#           another (pieces, not one motion), or never fully opening
#   panel   (clicking a tile to open, switch or close its panel) the window moving or resizing
#           sideways, or the tiles moving by half a point or more; filmed: anything drawn touching
#           the window's edge (clipped), or the top of what's drawn moving (the panel grows out of
#           its tile below the tiles, which stay put)
#           A morphing panel (the mirror) also fails if it doesn't start as its tile, never grows
#           all the way, or doesn't shrink back into the tile on close
#   subfolder (the Menu Bar folder: its apps burst out of the tile as tiles, and
#           fly back in) the window moving or getting wider (it may only grow downward), the
#           apps not starting stacked on the tile, or never fully out
#   card    (a new line swapped into the Wisdom card) filmed: the card's top moving, or clipping
#   reader  what you see dipping once the page is fully shown (flicker), brightening on close, or
#           the card leaping more than 12% of its size in one 60 Hz frame (reads as choppy)
#   all     unfilmed: more than 3 dropped frames (stutter)
# Usage: scripts/frame-check.sh [runs] [-v|--notch-only]   (default 2 runs; -v prints every frame)
#        MIRROR=1 also checks the mirror, which turns the camera on for a few seconds
# Each check's log and contact sheet are saved in a folder printed at the end.
set -uo pipefail
runs=${1:-2}
verbose=${2:-}
nook=/Applications/Nook.app/Contents/MacOS/Nook
[[ -x $nook ]] || nook=~/Applications/Nook.app/Contents/MacOS/Nook
dir="$HOME/Library/Application Support/Nook"
log="$dir/frames.log"
sheets="${TMPDIR:-/tmp/}nook-frames"
panels=(timer plan speak wisdom) # tools with a panel under the tiles
[[ ${MIRROR:-} ]] && panels+=(mirror) # morphs out of its tile. Turns the camera on, so only when asked for
subfolders=(menubar)             # folders that zoom open over the tiles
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
        want ~ /^folder/ {
            vis = $col["shown"] && $col["folder"] > 0.01
            frame = $col["x"] " " $col["top"] " " $col["w"] " " $col["h"]
            if (vis && was != "" && frame != was) { print "  window moved at " $1 " ms: " was " -> " frame; bad = 1 }
            if (vis) was = frame
            lo = 9; hi = -9; tiles = 0
            for (k = 1; k <= nt; k++) { v = $tcol[k]; if (v >= 0) { tiles++; if (v < lo) lo = v; if (v > hi) hi = v } }
            if (want == "folder open") {
                if (tiles && hi - lo > spread) spread = hi - lo
                if ($col["folder"] >= 0.99 && tiles && lo >= 0.99) full = 1
            }
        }
        want ~ /^subfolder/ {
            frame = $col["x"] " " $col["top"] " " $col["w"]
            if (was != "" && frame != was && !shifted) { print "  window shifts at " $1 " ms: " was " -> " frame; bad = shifted = 1 }
            was = frame
            s = $col["sub"]
            if (s >= 0) { if (first == "") first = s; if (s > most) most = s; if (least == "" || s < least) least = s }
        }
        want == "wisdom swap" && filmed {
            if ($col["edge"] == 1 && !clipped) { print "  clipped at " $1 " ms (content touches the window edge)"; bad = clipped = 1 }
            if ($col["ctop"] > 0) { if (top0 == "") top0 = $col["ctop"]; else if (($col["ctop"] - top0) ^ 2 > 2.25 && !drift) { printf "  card top moves at %d ms: %.0f -> %.0f\n", $1, top0, $col["ctop"]; bad = drift = 1 } }
        }
        want ~ /^panel/ {
            # Still means within half a point: one Retina pixel, the least you could see.
            if (home_y == "") { home_y = $col["tiletop"]; home_x = $col["tilex"] }
            dy = home_y - $col["tiletop"]; dx = $col["tilex"] - home_x
            if ((dy > 0.5 || dy < -0.5 || dx > 0.5 || dx < -0.5) && !moved) {
                printf "  tiles moved at %d ms: %.1f pt down, %.1f pt across\n", $1, dy, dx; bad = moved = 1
            }
            side = $col["x"] " " $col["w"]
            if (side0 == "") side0 = side; else if (side != side0 && !widened) { print "  window shifts sideways at " $1 " ms: " side0 " -> " side; bad = widened = 1 }
            if (filmed && $col["edge"] == 1 && !clipped) { print "  clipped at " $1 " ms (content touches the window edge)"; bad = clipped = 1 }
            # What is drawn may grow below the tiles (the panel, out of its tile), but its top is the
            # top of the tiles and must stay put. Sideways the box legitimately changes as the panel
            # (wider than the tiles) fades in, so only the top is judged.
            m = $col["morph"]
            if (m >= 0) { if (mfirst == "") mfirst = m; if (m > mmost) mmost = m; if (mleast == "" || m < mleast) mleast = m }
            if (filmed && $col["ctop"] > 0) { top = $col["ctop"]; drawn++ }
            if (drawn == 1) top0 = top
            if (drawn > 1 && !drift && (top - top0 > 1.5 || top0 - top > 1.5)) {
                printf "  content top moves at %d ms: %.0f -> %.0f\n", $1, top0, top; bad = drift = 1
            }
        }
        want ~ /close$/ && want !~ /^(folder|panel)/ && $4 > prev + 0.005 && prev != "" { print "  brightens at " $1 " ms"; bad = 1 }
        want ~ /open$/ && want !~ /^(folder|panel)/ { if ($4 >= 0.999) full = 1; if (full && $4 < 0.99) { print "  flicker at " $1 " ms: seen " $4; bad = 1 } }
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
            if (want ~ /^(folder )?open$/ && !full) { print "  never fully open"; bad = 1 }
            if (want == "subfolder open" && (first == "" || first > 0.5)) { print "  apps don'"'"'t start on their tile (start at " first ")"; bad = 1 }
            if (want == "subfolder open" && most < 0.99) { print "  never fully open"; bad = 1 }
            if (want == "subfolder close" && (least == "" || least > 0.6)) { print "  apps don'"'"'t fly back into their tile (smallest " least ")"; bad = 1 }
            # A morphing panel (the mirror) must start as its tile, grow all the way, and shrink back into it.
            if (want == "panel open" && mfirst != "" && (mfirst > 0.15 || mmost < 0.99)) { printf "  morph runs %.2f..%.2f, not tile to mirror\n", mfirst, mmost; bad = 1 }
            if (want == "panel close" && mleast != "" && mleast > 0.2) { printf "  morph stops at %.2f, short of its tile\n", mleast; bad = 1 }
            if (mfirst != "") extra = sprintf(", morph %.2f..%.2f", want ~ /open/ ? mfirst : mleast, mmost)
            if (want ~ /^subfolder/) extra = sprintf(", out %.2f..%.2f", want ~ /open/ ? first : least, most)
            if (want == "folder open" && spread > 0.5) { printf "  tiles drift apart: %.2f between first and last\n", spread; bad = 1 }
            if (!filmed && late > 3) { print "  stutters: " late " dropped frames"; bad = 1 }
            if (maxleap > 0.12) { printf "  choppy: the card leaps %.0f%% of its size in one frame\n", maxleap * 100; bad = 1 }
            if (extra == "") extra = want == "folder open" ? sprintf(", spread %.2f", spread) : maxleap ? sprintf(", max leap %.0f%%", maxleap * 100) : ""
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
"$nook" folder close >/dev/null 2>&1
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
    step "folder" "folder open" "folder-open"
    for p in "${panels[@]}"; do
        step "folder $p" "panel open" "$p-open"
        step "folder $p" "panel close" "$p-close"
    done
    for f in "${subfolders[@]}"; do
        step "folder $f" "subfolder open" "$f-open"
        step "folder $f" "subfolder close" "$f-close"
    done
    step "folder plan" "panel open" "plan-open"
    step "folder timer" "panel open" "switch-plan-to-timer"
    step "folder timer" "panel close" "timer-close"
    step "folder close" "folder close" "folder-close"
    sleep 0.3
    step "folder plan" "folder open" "open-into-plan"
    step "folder close" "folder close" "close-from-plan"
    "$nook" wisdom now >/dev/null; sleep 1
    step "wisdom now" "wisdom swap" "wisdom-swap"
    step "wisdom now" "wisdom swap" "wisdom-swap-again"
    "$nook" wisdom close >/dev/null; sleep 0.5
    [[ $book ]] || continue
    step "book show" open reader-open
    step "book close" close reader-close
done
echo "contact sheets: $sheets"
exit $fail
