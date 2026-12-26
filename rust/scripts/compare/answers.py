"""Compare every field, including the last one, even if both programs stop early."""
from pathlib import Path
import sys

folder = Path(sys.argv[1])
names = "time leading plan study quick pasted entry sum score minutes handle unread url style clean meeting".split()


def rows(file, widths):
    lines = (folder / file).read_text().splitlines()
    if len(lines) != len(widths):
        sys.exit(f"{file}: expected {len(widths)} rows, got {len(lines)}")
    result = []
    for i, line in enumerate(lines):
        fields = line.split("\t")
        if len(fields) != widths[i]:
            sys.exit(f"{file}:{i+1}: expected {widths[i]} columns, got {len(fields)}")
        result.append(fields)
    return result


# Only the cases in the README. Each entry pins the question and both answers.
meant = {
    ("time", "1e3", "d60000=1796366400125", "-"),
    ("leading", "1e3", "d60000|", "-"),
    ("quick", "1e3", "timer d60000 ", "todo 1e3@-"),
    ("time", "0x10", "d960=1796307360125", "-"),
    ("leading", "0x10", "d960|", "-"),
    ("quick", "0x10", "timer d960 ", "todo 0x10@-"),
    ("leading", "+61 412 345 678", "d3660|412 345 678", "-"),
}

# The same time can be found in a Plan title and in a quick to-do.
def clock(line, swift, rust, quick=True):
    meant.add(("plan", line, swift, rust))
    if quick:
        meant.add(("quick", line, "todo " + swift, "todo " + rust))


clock("4 a.m. Sam noon 25/5x4", "4 a.m. Sam noon 25/5x4@-", "Sam noon 25/5x4@1796317200000")
clock("Lee 5 a.m.", "Lee 5 a.m.@-", "Lee@1796320800000")
clock("fri 3:30 a.m.", "a.m.@1796358600000", "fri 3:30 a.m.@1796315400000")
clock("3:30 a.m. 20 x3", "a.m. 20 x3@1796315400000", "20 x3@1796315400000", quick=False)
clock("to 5 a.m. 10:5", "to 5 a.m. 10:5@-", "to 10:5@1796320800000")
clock("25m 10:5 todo 10:05 a.m. and", "25m 10:5 todo a.m. and@1796339100000", "25m 10:5 todo and@1796339100000", quick=False)
clock("note 5 a.m. the", "note 5 a.m. the@-", "note the@1796320800000", quick=False)
clock("4 a.m. tonight 25/5x4", "4 a.m. 25/5x4@1796374800000", "25/5x4@1796317200000")
clock("essay? 3:30 a.m. 10:5 Mum for,", "essay? a.m. 10:5 Mum for@1796315400000", "essay? 10:5 Mum for@1796315400000")
clock("10:05 a.m. hr by", "a.m. hr by@1796339100000", "hr by@1796339100000", quick=False)
clock("25m 4 a.m.", "25m 4 a.m.@-", "25m@1796317200000", quick=False)
clock("pages, pages, x.com 5 a.m.", "pages, pages, x.com 5 a.m.@-", "pages, pages, x.com@1796320800000")
clock("5 a.m. the Sam", "5 a.m. the Sam@-", "the Sam@1796320800000")

for line in (Path(__file__).parent / "differences.tsv").read_text().splitlines()[1:]:
    meant.add(tuple(line.split("\t")))

questions = rows("lines", [1] * 6539)
widths = [len(names)] * len(questions)
a, b = rows("a", widths), rows("b", widths)
kept = wrong = 0
for i, (line,) in enumerate(questions):
    for j, name in enumerate(names):
        x, y = a[i][j], b[i][j]
        if x == y:
            continue
        if (name, line, x, y) in meant:
            kept += 1
        else:
            wrong += 1
            print(f"{i+1} {name} {line!r}: Swift {x!r}, Rust {y!r}")

# Speaking prompts, quotations, daily choices, dates, weather and formatting.
widths = [6] * 63 + [3] * 396 + [1] * (400 + 900 + 100 + 537)
ta, tb = rows("ta", widths), rows("tb", widths)
for i, row in enumerate(ta):
    if row != tb[i]:
        wrong += 1
        print(f"tables:{i+1}: Swift {row!r}, Rust {tb[i]!r}")
print(f"{len(a)} lines, {len(a)*len(names)} answers, {len(ta)} rows of tables, {kept} different on purpose, {wrong} unexpected")
sys.exit(bool(wrong))
