#!/bin/zsh
# Runs the same commands with the Swift Nook and the Rust one, on the same files, and compares what they say, on which
# stream, and how they end. Both work in a folder of their own; nothing you have is read, and nothing is sent to an app.
#   SWIFT=/path/to/Nook.app/Contents/MacOS/Nook rust/scripts/compare-commands.sh
set -euo pipefail
rust=${0:A:h:h}; w=$rust/target/compare; home=$w/home; data="$home/Library/Application Support/Nook"
swift=${SWIFT:-/Applications/Nook.app/Contents/MacOS/Nook}
[[ -x $w/swift ]] || $rust/scripts/compare-core.sh > /dev/null
(cd $rust && cargo build -q -p nook)
# Settings are found by an app's identifier or, outside an app, by the program's name. Under a name of its own it has none, where
# the app itself would read yours and answer from those.
trap "defaults delete NookCompareSwift 2> /dev/null" EXIT
rm -rf $w/bare; mkdir -p $w/bare; cp $swift $w/bare/NookCompareSwift; swift=$w/bare/NookCompareSwift
rm -rf $home; mkdir -p $data $home/empty $home/Library/Preferences; $w/swift fixtures $data $(date +%s).25
python3 - $swift $rust/target/debug/Nook $home $data <<'P'
import re, subprocess, sys, os, shlex, time, concurrent.futures as f
swift, rust, home, data = sys.argv[1:]
reads = '''timer list|timer list --json|timer|timer ls|timer studied|timer studied --json|timer x|timer start|timer repeat|timer daily x|timer stop nobody
book|book --json|book status|book list|book list --json|book shelf|book shelf --json|book shelf list|book shelf move Dune 9|book shelf add zzz|book shelf fly|book open|book open /nope.pdf|book open /etc/hosts|book add /nope.pdf|book page x|book page 0|book next|book fly
plan|plan --json|plan notes|plan notes --json|plan list notes|plan today|plan today --json|plan add|plan done nothing-like-it|plan remind|plan remind verbs blah|plan fly
speak|speak --json|speak history|speak history --json|speak every|speak every 1m|speak fly
wisdom|wisdom --json|wisdom today|wisdom list|wisdom list --json|wisdom list books|wisdom list books --json|wisdom add|wisdom every 10s|wisdom fly
clipboard list|clipboard list --json|clipboard search a|clipboard search nothing-here|clipboard search ABC|clipboard copy 99|clipboard copy
awake status|awake status --json|awake --json|awake
float list|float list --json|float status
inbox people|inbox people --json|inbox write zed|inbox add Mum|inbox add Mum fax 12|inbox add Mum whatsapp x
tray|tray --json|tray list|tray add|tray add /nope|tray remove|tray remove nothing-here|tray share fly|tray fly
live|live --json|live list|live fly|live show fly|live shape round|live island 400|live side up
weather list|weather list --json|weather fly|weather set
fly|fly --json'''
todo = [shlex.split(c) for row in reads.split('\n') for c in row.split('|')]
def run(who, args, folder, home):
    env = {**os.environ, 'CFFIXED_USER_HOME': home, 'HOME': home, 'NOOK_DATA': folder, 'NOOK_PREFS': 'app.nook.compare'}
    r = subprocess.run([who, *args], capture_output=True, text=True, env=env, timeout=20)
    # Swift writes 0.022 as 0.021999999999999999: the same number.
    out = re.sub(r'\d+\.\d{12,}', lambda m: str(float(m[0])), r.stdout)
    return r.returncode, out, r.stderr
def both(job):
    args, folder, h = job
    for _ in range(4):  # what counts down in seconds may tick between the two
        a, b = run(swift, args, folder, h), run(rust, args, folder, h)
        if a == b: return None
    return args, a, b
none = home + '/empty/Library/Application Support/Nook'; os.makedirs(none, exist_ok=True)
jobs = [(t, data, home) for t in todo] + [(t, none, home + '/empty') for t in todo]
with f.ThreadPoolExecutor(3) as pool: bad = [x for x in pool.map(both, jobs) if x]
for args, a, b in bad:
    print('nook', *args); print('  swift', *map(repr, a)); print('  rust ', *map(repr, b))
print(f'{len(jobs)} commands, {len(bad)} differ')
sys.exit(bool(bad))
P
