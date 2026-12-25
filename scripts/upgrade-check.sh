#!/bin/zsh
# Takes the Nook people have now to a new one, the way it really happens: the published app finds the update, downloads it, swaps itself
# and opens again. Then the same from the new one to the one after, with ClipSync and Tandem on. Also what it does when the download is
# cut short, isn't what was promised, or isn't there at all.
#   scripts/upgrade-check.sh <Nook.zip people have> <the new Nook.app>
#   ROUNDS=8 scripts/upgrade-check.sh …      then eight more updates in a row, each closed and opened again first, as people do
#   SIGN="Nook Developer" …                  signed as the real one is; otherwise by nobody
#   ID=app.nook.UpgradeCheck2 …               a name of its own, to run beside another. macOS remembers names, so use the same few again
# Both are copies with another name, a home of their own and an update server on this Mac. They can't open your Nook, Flick, ClipSync
# or Tandem data: macOS stops them (sandbox-exec), whatever they try. Two minutes or so. Nothing opens over your work.
set -euo pipefail
old=${1:?Usage: scripts/upgrade-check.sh <old Nook.zip> <new Nook.app>} new=${2:?}
old=${old:A} new=${new:A} here=${0:A:h}
w=$(mktemp -d ${TMPDIR:-/tmp}/nook-upgrade.XXXXXX); w=${w:A}; id=${ID:-app.nook.UpgradeCheck} sign=${SIGN:--} bad=0 good=0
# macOS says some of its paths with /private in front and some without.
ours() { pgrep -f "${w#/private}/" 2>/dev/null || true }
read port tandem sync <<< $(python3 -I -c 'import socket; a=[socket.socket() for _ in "123"]; [s.bind(("127.0.0.1", 0)) for s in a]; print(*[s.getsockname()[1] for s in a])')
done_() { local p; kill ${server:-} 2>/dev/null || true; for p in $(ours); do kill $p 2>/dev/null || true; done; for i in {1..30}; do [[ -z $(ours) ]] && break; perl -e 'select(undef,undef,undef,.2)'; done; for p in $(ours); do kill -9 $p 2>/dev/null || true; done; defaults delete $id >/dev/null 2>&1 || true; [[ -n ${KEEP:-} ]] && print "Kept: $w" || rm -rf "${w:?}"; }
trap done_ EXIT; trap 'exit 130' INT TERM
# Settings go by the name of the app, so these are its own too, and are taken away afterwards.
pref() { defaults "$@" }
check() { if [[ $2 == 1 ]]; then (( ++good )); print "ok   $1"; else (( ++bad )); print "FAIL $1 ${3:-}"; fi }
until_() { local n=$1; shift; for i in {1..$((n * 5))}; do "$@" && return 0; perl -e 'select(undef,undef,undef,.2)'; done; return 1 }
print "In ${w:t}, from $(date +%T)"   # to find it in macOS's log
# One that was stopped halfway may have left its settings.
defaults delete $id >/dev/null 2>&1 || true
mkdir -p $w/home/Library/{"Application Support",Preferences} $w/serve $w/apps $w/sync $w/tandem
real=$HOME/Library/"Application Support"
print "(version 1)(allow default)(deny file-read* file-write* (subpath \"$real/Nook\") (subpath \"$real/Flick\") (subpath \"$real/ClipSync-v2\") (subpath \"$real/Tandem 2\") (literal \"$HOME/Library/Preferences/app.nook.Nook.plist\"))" > $w/walls
print '#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include <mach-o/dyld.h>
int main(int n, char **a) { char me[4096]; unsigned s = sizeof me; _NSGetExecutablePath(me, &s); strcpy(strrchr(me, 47) + 1, "Nook");
setenv("CFFIXED_USER_HOME", W "/home", 1); setenv("CLIPSYNC_DIR", W "/sync", 1); setenv("TANDEM_DATA_DIR", W "/tandem", 1); setenv("TANDEM_FILES_DIR", W "/files", 1); setenv("TANDEM_PORT", TANDEM, 1); setenv("FLICK_NOTCH_SOCKET", W "/no-flick", 1);
char **v = calloc(n + 5, sizeof *v); v[0] = "sandbox-exec"; v[1] = "-f"; v[2] = W "/walls"; v[3] = me; for (int i = 1; i < n; i++) v[3 + i] = a[i]; execv("/usr/bin/sandbox-exec", v); return 71; }' > $w/guard.c
clang -DW="\"$w\"" -DTANDEM="\"$tandem\"" -o $w/guard $w/guard.c
# A copy under another name that asks this Mac for updates. Its programs and pages are as they were.
copy() { local from=$1 to=$2 version=${3:-}; ditto $from $to; local plist=$to/Contents/Info.plist
  plutil -replace CFBundleIdentifier -string $id $plist; plutil -replace CFBundleExecutable -string Guard $plist; plutil -remove CFBundleURLTypes $plist; plutil -remove NSServices $plist
  plutil -replace NSAppTransportSecurity -json '{"NSAllowsArbitraryLoads":true}' $plist; [[ -n $version ]] && plutil -replace CFBundleShortVersionString -string $version $plist
  cp $w/guard $to/Contents/MacOS/Guard
  python3 -I - $to/Contents/MacOS/Nook $port <<'P'
import sys
p, port = sys.argv[1:]; b = open(p, "rb").read(); was = b"https://raw.githubusercontent.com/SrihariPHS/menu-nook/dist/"
now = b"http://127.0.0.1:" + port.encode() + b"/"; now += b"x" * (len(was) - len(now) - 1) + b"/"
n = b.count(was); assert n and len(now) == len(was), "no update address found in it"; b = b.replace(was, now)
# Your own Tandem may be open, and then a Nook leaves the work to it. This one never sees it.
open(p, "wb").write(b.replace(b"com.srihari.tandem.desktop", b"app.nook.no-such-tandem-ap"))
P
  codesign --force --sign $sign $to/Contents/MacOS/Nook 2>/dev/null; codesign --force --sign $sign $to 2>/dev/null; codesign --verify --deep --strict $to; }
version() { plutil -extract CFBundleShortVersionString raw $1/Contents/Info.plist }
offer() { rm -f $w/serve/*(N); print $1 > $w/serve/VERSION; [[ -n ${2:-} ]] && ditto -c -k --keepParent $2 $w/serve/Nook.zip; return 0 }
python3 -I -c '
import http.server, os, sys
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        f = os.path.join(sys.argv[1], "serve", os.path.basename(self.path)); open(sys.argv[1] + "/asked", "a").write(os.path.basename(self.path) + "\n")
        if not os.path.exists(f): self.send_response(404); self.end_headers(); return
        d = open(f, "rb").read(); self.send_response(200); self.send_header("Content-Length", str(len(d))); self.end_headers()
        self.wfile.write(d[:len(d) // 3] if os.path.exists(sys.argv[1] + "/cut") and f.endswith("zip") else d)
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[2])), H).serve_forever()' $w $port & server=$!; disown
until_ 5 nc -z 127.0.0.1 $port 2>/dev/null || { print "The update server didn't start."; exit 1; }

app=$w/apps/Nook.app
mkdir $w/old; ditto -x -k $old $w/old; was=$(version $w/old/Nook.app) now=$(version $new); [[ $now != $was ]] || now=$was.1
copy $w/old/Nook.app $app; mkdir $w/1 $w/2; copy $new $w/1/Nook.app $now; copy $new $w/2/Nook.app $now.1
nook() { $app/Contents/MacOS/Guard "$@" 2>/dev/null }
tell() { open -g -a $app "nook://$1" }
pid() { pgrep -f "^(/private)?${app#/private}/Contents/MacOS/Nook" | head -1 }
up() { [[ -n $(pid) ]] }
pref write $id onboarded -bool YES; pref write $id updates.lastCheck -float 9999999999; pref write $id clipboard.show -bool NO; pref write $id notch.scale -float 1.07; pref write $id tandem.unused -int 15; pref write $id speak.schedule -bool YES
open -g $app; until_ 15 up || { print "The old Nook didn't open."; exit 1; }; perl -e 'sleep 2'
lsof -p $(pid) 2>/dev/null | grep -q "$real/Nook/" && { print "It has your data open. Stopped."; exit 1; }
print "%PDF-1.4
1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj 2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj 3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 400]>>endobj
trailer<</Root 1 0 R>>" > $w/home/Essay.pdf
# Something of everything, put in by the old Nook itself.
for c in "plan/add?arg=call&arg=mum&arg=tomorrow&arg=4pm" "plan/add?arg=caf%C3%A9%20%E6%97%A5%E6%9C%AC%20%F0%9F%91%A9%E2%80%8D%F0%9F%91%A7" "plan/note?arg=Spanish%20verbs" "timer/start?arg=3h&arg=tea" "timer/daily?arg=9:00&arg=standup" "wisdom/add?arg=Calm%20is%20a%20choice.&arg=--&arg=Me" "book/add?arg=$w/home/Essay.pdf"; do tell $c; perl -e 'select(undef,undef,undef,.4)'; done; perl -e 'sleep 2'
lists() { for c in "plan list" "plan notes" "timer list" "wisdom list" "book shelf list"; do print "== $c"; nook ${=c} --json; done }
# What counts down is left out, and nothing else.
settled() { python3 -I -c '
import json, re, sys
for part in sys.stdin.read().split("== ")[1:]:
    name, _, body = part.partition("\n")
    try: v = json.loads(body)
    except ValueError: v = body.strip()
    def tidy(x): return {k: tidy(y) for k, y in x.items() if k not in ("remaining", "left", "remainingSeconds")} if isinstance(x, dict) else [tidy(y) for y in x] if isinstance(x, list) else x
    print(name, json.dumps(tidy(v), sort_keys=True, ensure_ascii=False))' }
lists > $w/raw1; settled < $w/raw1 > $w/before
check "the $was people have runs, with something in it" $([[ $(wc -c < $w/before) -gt 400 && $(grep -c "Spanish verbs" $w/before) -ge 1 && $(grep -c tea $w/before) -ge 1 ]] && print 1 || print 0) "$(<$w/before)"
same() { lists > $w/raw2; settled < $w/raw2 > $w/after; cmp -s $w/before $w/after }
whole() { [[ $(version $app) == $1 ]] && up && codesign --verify --strict $app 2>/dev/null }

# Updates that go wrong change nothing.
first=$(pid)
try() { : > $w/asked; tell update/; until_ 20 grep -q ${1:-Nook.zip} $w/asked || true; perl -e 'sleep 4' }
offer $now; try; check "the download isn't there: still $was, still open" $(whole $was && [[ $(pid) == $first ]] && same && print 1 || print 0)
offer $now $w/1/Nook.app; touch $w/cut; try; rm $w/cut; check "it is cut short: still $was, still open" $(whole $was && [[ $(pid) == $first ]] && same && print 1 || print 0)
offer 9.9.9 $w/1/Nook.app; try; check "it isn't the version that was promised: still $was" $(whole $was && [[ $(pid) == $first ]] && print 1 || print 0)
offer $was; try VERSION; check "nothing newer: nothing happens" $(whole $was && [[ $(pid) == $first ]] && print 1 || print 0)

# The real one, from a Nook that has been closed and opened a few times, as everybody's has.
quit() { local p=$(pid); [[ -n $p ]] || return 0; kill $p; until_ 10 eval "! kill -0 $p 2>/dev/null" }
for i in 1 2 3; do quit; open -g $app; until_ 15 up || true; perl -e 'sleep 2'; done; first=$(pid)
offer $now $w/1/Nook.app; tell update/
new_one() { local p=$(pid); [[ -n $p && $p != $first && $(version $app) == $now ]] }
zmodload zsh/datetime; t=$EPOCHREALTIME
until_ 40 new_one && ok=1 || ok=0; check "$was updates itself to $now and opens again" $ok "$(version $app)"; printf "     in %.1f s\n" $(( EPOCHREALTIME - t )); perl -e 'sleep 3'
check "one Nook, whole" $(whole $now && [[ $(pgrep -f "^(/private)?${app#/private}/Contents/MacOS/Nook" | wc -l) -eq 1 ]] && print 1 || print 0)
# Quotes through the day came by themselves until 2.0, and are asked for now. Nobody chose them here, so that timer goes, and nothing else.
# The questions were chosen, so they stay.
python3 -I - $w/before $was <<'P'
import json, sys
p, was = sys.argv[1:]; out = []
for line in open(p, encoding="utf8"):
    if line.startswith("timer list ") and was.startswith("2.0"):
        t = json.loads(line[11:]); left = [x for x in t if x["name"] != "A line of wisdom"]; assert len(left) == len(t) - 1 and any(x["name"] == "Speaking practice" for x in t), t
        line = "timer list " + json.dumps(left, sort_keys=True, ensure_ascii=False) + "\n"
    out.append(line)
open(p, "w", encoding="utf8").writelines(out)
P
check "everything in it is as it was" $(same && print 1 || print 0) "$(diff $w/before $w/after | cut -c1-600)"
check "the settings too" $([[ $(pref read $id notch.scale) == 1.07 && $(pref read $id tandem.unused) == 15 && $(pref read $id clipboard.show) == 0 ]] && print 1 || print 0)
helpers() { pgrep $@ -f "${app#/private}/Contents/Helpers/" || true }
kids() { helpers | wc -l | tr -d ' ' }
check "nothing of Flick, ClipSync or Tandem runs until it is turned on" $([[ $(kids) == 0 ]] && ! lsof -nP -a -p $(pid) -i 2>/dev/null | grep -q LISTEN && print 1 || print 0) "$(helpers -l)"

# On, and then the update after this one.
$app/Contents/Helpers/clipsync version >/dev/null 2>&1 || true
CLIPSYNC_DIR=$w/sync $app/Contents/Helpers/clipsync init Mine 127.0.0.1:$sync >/dev/null 2>&1 || true
quit; check "quitting leaves nothing" $([[ $(kids) == 0 ]] && print 1 || print 0)
pref write $id tandem.on -bool YES; pref write $id clipsync.on -bool YES; pref write $id clipboard.show -bool YES; pref write $id clipboard.watch switching
open -g $app; who() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["id"], d.get("adminToken") or d.get("admin_token"))' $w/tandem/tandem.json }
two() { [[ $(kids) == 2 ]] && nc -z 127.0.0.1 $tandem 2>/dev/null }
until_ 20 two && ok=1 || ok=0; check "both on: a program each" $ok "$(helpers -l)"
first=$(pid); before=$(helpers | sort | xargs); mac=$(who); now=$now.1
offer $now $w/2/Nook.app; tell update/; until_ 40 new_one && until_ 20 two && ok=1 || ok=0
check "updated to $now with both on, and both are on again" $ok "$(version $app) $(helpers -l)"
check "as new programs, the old ones gone" $([[ -z $(comm -12 <(print -l ${=before} | sort) <(helpers | sort)) ]] && print 1 || print 0)
check "Tandem is the same Mac to your other devices" $([[ -n $mac && $(who) == $mac ]] && print 1 || print 0)
check "and everything is still there" $(same && print 1 || print 0) "$(diff $w/before $w/after | cut -c1-600)"
quit; until_ 8 eval '[[ $(kids) == 0 ]]' && ok=1 || ok=0; check "quit: no program is left" $ok
# 2.0.0 went round in circles here until it crashed, each time it opened: the clipboard hidden while its copies were still being shared.
pref write $id clipsync.on -bool YES; pref write $id clipboard.show -bool NO; open -g $app; until_ 15 up || true; first=$(pid); perl -e 'sleep 5'
check "opened with the clipboard hidden but shared: it stays open, and the sharing ends" $([[ -n $first && $(pid) == $first && -z $(pgrep -f "${app#/private}/Contents/Helpers/clipsync") ]] && print 1 || print 0) "$first $(pid) $(helpers -l)"
quit; until_ 8 eval '[[ $(kids) == 0 ]]' || true
# macOS keeps a list of the apps it knows, and won't open one it listed half swapped. Each round has to open by itself, the first time.
pref write $id clipboard.show -bool YES; missed=() slow=0
for i in {1..${ROUNDS:-0}}; do (( ${ROUNDS:-0} )) || break
  open -g $app; until_ 15 up || true; perl -e 'sleep 2'; first=$(pid); now=$now.1; rm -rf $w/r; mkdir $w/r; copy $new $w/r/Nook.app $now; offer $now $w/r/Nook.app; t=$EPOCHREALTIME; tell update/
  if until_ 30 new_one; then (( EPOCHREALTIME - t < 6 )) || (( ++slow )); else missed+=$i; fi; perl -e 'sleep 3'; quit; done
(( ${ROUNDS:-0} )) && check "$ROUNDS more updates in a row, each opened by itself" $([[ -z $missed && $slow == 0 ]] && print 1 || print 0) "not opened: ${missed:-none}, only on another try: $slow"
print "ok $good  failed $bad"; (( bad == 0 ))
