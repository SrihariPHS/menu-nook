#!/usr/bin/env python3
"""Two computers sharing copies and the tray: Nook in Rust on one side, ClipSync's own program on the other.

    rust/scripts/check-sync.py <clipsync>      after scripts/check.sh has built the checking copy

Both keep their pairings in a folder of their own and only listen on this Mac, so nobody's real ClipSync, clipboard or
devices are touched."""

import json, os, queue, shutil, subprocess, sys, tempfile, threading, time

tool = os.path.abspath(sys.argv[1])
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
run = tempfile.mkdtemp()
mine = f"app.nook.check.sync.{os.getpid()}"
good, bad = 0, 0


def check(name, ok, said=""):
    global good, bad
    good, bad = good + bool(ok), bad + (not ok)
    print(("ok    " if ok else "WRONG ") + name + ("" if ok else f": {said}"), flush=True)


class Lines:
    """What a program says, a line at a time, with somewhere to wait for one."""

    def __init__(self, p):
        self.all, self.at, self.new = [], 0, queue.Queue()
        threading.Thread(target=lambda: [self.new.put(l.rstrip("\n")) for l in p.stdout], daemon=True).start()

    def until(self, yes, seconds=8):
        end = time.time() + seconds
        while True:
            while self.at < len(self.all):
                self.at += 1
                if yes(self.all[self.at - 1]):
                    return self.all[self.at - 1]
            left = end - time.time()
            if left <= 0:
                return None
            try:
                self.all.append(self.new.get(timeout=left))
            except queue.Empty:
                return None


# Set up already, so it never listens where others could reach it.
def ready(name, port):
    env = dict(os.environ, CLIPSYNC_DIR=f"{run}/{name}")
    subprocess.run([tool, "init", name, f"127.0.0.1:{port}"], env=env, check=True, capture_output=True)
    return env


here, there = ready("Desk", 43991), ready("Laptop", 43992)
other = subprocess.Popen([tool, "host"], env=there, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
far = Lines(other)


def tell(**what):
    other.stdin.write(json.dumps(what) + "\n")
    other.stdin.flush()


def event(kind, more=lambda d: True, seconds=8):
    def yes(line):
        d = json.loads(line)
        return d.get("event") == kind and more(d)

    line = far.until(yes, seconds)
    return json.loads(line) if line else None


os.makedirs(f"{run}/files")
for f in ("from-desk.txt", "from-laptop.txt"):
    with open(f"{run}/files/{f}", "w") as o:
        o.write(f"{f}\n" * 50)

steps = f"""open; page clipboard; wait 0.4; press Copy to your phone; wait 0.3; words; press Connect; wait 1.5; words
press Add a phone; wait 1; words; shot {run}/phone.png; press Done; wait 0.3
press Add a computer; wait 0.8; words; wait 3.5; words
copy words from the desk; wait 1.5; copied; wait 0.2; words
link tray add {run}/files/from-desk.txt; wait 0.3; press Share with; wait 0.3; press Share the tray, Off; wait 2.5; words
wait 2.5; words; key down; key delete; wait 1.5; words
press Share the tray, On; wait 0.6; words; shot {run}/tray.png; link clipboard off; wait 0.6"""
env = dict(here, NOOK_CLIPSYNC=tool, NOOK_DATA=f"{run}/data", NOOK_PREFS=mine, NOOK_STEPS=steps.replace("\n", "; ") + "; quit")
nook = subprocess.Popen([f"{root}/target/debug/Nook"], env=env, stdout=subprocess.PIPE, text=True)
near = Lines(nook)
page = lambda *all: near.until(lambda l: l.startswith("Page: ") and all[0] in l) or ""

try:
    check("asks before connecting", page("Connect ClipSync to copy here"))
    check("connects", page("Nothing to share with yet"))
    check("shows a code for a phone", page("Code to scan with your phone"))
    words = page("On the other computer")
    parts = words.split(" | ")
    code = parts[parts.index("Code") + 1] if "Code" in parts else ""
    where = parts[parts.index("Code") + 3] if code else ""
    check("shows a code for a computer", code and where, words)
    tell(do="join", replace=True, name="Laptop", address="127.0.0.1:43991", code=code)
    check("the other computer joins", event("joined"), far.all[-3:])
    check("and is in the list", page("Laptop | Connected"), near.all[-3:])
    got = event("clip")
    check("words go there", got and got["text"] == "from the desk", got)
    tell(do="clip", text="from the laptop")
    check("words come here", near.until(lambda l: l == "on the clipboard: from the laptop"), near.all[-3:])
    check("and into the history", "from the laptop" in page("last 200"), near.all[-2:])
    tell(do="set", id="local", what="files", on=True)
    got = event("shelf", lambda d: any(i["here"] for i in d["items"]), 10)
    check("a file goes there", got and got["items"][0]["name"] == "from-desk.txt", got)
    tell(do="shelf-add", paths=[f"{run}/files/from-laptop.txt"])
    words = near.until(lambda l: l.startswith("Page: ") and "from-laptop.txt, From Laptop" in l) or ""
    check("a file comes here, and says from whom", words, near.all[-2:])
    got = event("shelf", lambda d: len(d["items"]) == 1, 10)
    check("taken out here, it goes there too", got, far.all[-2:])
    check("the original stays", all(os.path.exists(f"{run}/files/{f}") for f in ("from-desk.txt", "from-laptop.txt")))
    check("sharing can be turned off", page("Share the tray, Off"), near.all[-2:])
    check("Nook leaves properly", nook.wait(12) == 0)
    time.sleep(0.5)
    left = subprocess.run(["pgrep", "-f", f"{tool} host"], capture_output=True, text=True).stdout.split()
    check("and so does its ClipSync", str(other.pid) in left and len(left) == 1, left)
finally:
    if os.environ.get("OUT"):
        os.makedirs(os.environ["OUT"], exist_ok=True)
        for f in ("phone.png", "tray.png"):
            if os.path.exists(f"{run}/{f}"):
                shutil.copy(f"{run}/{f}", os.environ["OUT"])
    if bad:
        print("\n".join("        " + l for l in near.all))
    nook.kill()
    other.stdin.close()
    other.wait(5)
    subprocess.run(["defaults", "delete", mine], capture_output=True)
    shutil.rmtree(run, ignore_errors=True)
print(f"\n{good} right, {bad} wrong")
sys.exit(bad > 0)
