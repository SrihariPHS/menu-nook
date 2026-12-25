#!/usr/bin/env python3
"""Reads what scripts/off-check.sh measured, says it plainly, and fails if off is not off."""
import glob
import json
import os
import statistics
import sys

planted = "--planted" in sys.argv
folder = sys.argv[-1]


def load(name):
    found = []
    for path in sorted(glob.glob(os.path.join(folder, name + "-*.log"))):
        for line in open(path, errors="replace"):
            if line.startswith("MEASURED "):
                found.append(json.loads(line[9:]))
    return found


def total(run, what):
    return sum(row[what] for row in run["rows"])


# Per minute, and how much more than "never on" still counts as the same: what the same idle Nook differs by between runs.
KINDS = [("cpu", "CPU time", "ms a minute", 10), ("wakes", "wakeups", "a minute", 12), ("energy", "energy", "mJ a minute", 15), ("memory", "memory", "MB", 12)]


def wrong(after, never):
    said = []
    for run in after:
        if run["programs"]:
            said.append("still running: " + ", ".join(run["programs"]))
        if run["ports"]:
            said.append("still open: " + ", ".join(run["ports"]))
        for key, name, unit, room in KINDS:
            most = max(total(r, key) for r in never) + room
            if total(run, key) > most:
                said.append(f"{name} {total(run, key):.1f} {unit}, and never on is at most {most - room:.1f}")
    return said


never = load("never")
if not never:
    sys.exit("Nothing was measured.")
if any(r["programs"] or r["ports"] for r in never):
    sys.exit(f"Never on isn't clean itself: {never}")

if planted:
    missed = 0
    for name in ("process", "orphan", "port", "advert", "timer", "slow timer", "memory", "window"):
        runs = load(name)
        said = wrong(runs, never)
        missed += not said
        print(f"left behind on purpose, a {name}: " + ("NOTICED: " + "; ".join(said) if said else "MISSED"))
    sys.exit(1 if missed else 0)

print(f"{'':12}{'never on':>22}{'on, waiting':>22}{'off after use':>22}")
for key, name, unit, _ in KINDS:
    cells = []
    for state in ("never", "on", "after"):
        v = [total(r, key) for r in load(state)]
        cells.append(f"{statistics.median(v):.1f} ({min(v):.1f} to {max(v):.1f})")
    print(f"{name:12}" + "".join(f"{c:>22}" for c in cells) + f"  {unit}")
for state in ("never", "on", "after"):
    runs = load(state)
    print(f"{state}: programs {sorted({p for r in runs for p in r['programs']}) or 'none'}, ports {len({p for r in runs for p in r['ports']}) or 'none'}, runs {len(runs)}")
for run in load("after"):
    print(f"  seed {run['seed']}: {', '.join(run['story'])} -> " + ", ".join(f"{total(run, k):.1f} {u}" for k, _, u, _ in KINDS))
on = load("on")
for name in sorted({row["name"] for r in on for row in r["rows"]}):
    rows = [row for r in on for row in r["rows"] if row["name"] == name]
    print(f"  on, {name}: " + ", ".join(f"{statistics.median(row[k] for row in rows):.1f} {u}" for k, _, u, _ in KINDS))
said = wrong(load("after"), never)
said += [f"{r['phase']} seed {r['seed']}: {r['failed']} went wrong on the way" for r in never + on + load("after") if r["failed"]]
if not load("after") or not on:
    said.append("a state was never measured")
print("OFF IS OFF" if not said else "NOT OFF: " + "; ".join(said))
sys.exit(1 if said else 0)
