#!/usr/bin/env python3
"""Finds every line in Nook that names a Mac, so Windows can say the same thing in its own words.

Writes Sources/Port/PortUI/HereData.swift. Only words Nook wrote are listed, so nothing of yours is ever changed.
Run it after changing what Nook says (`scripts/windows/words.py`); `--check` says whether it's up to date."""
import pathlib, re, sys

root = pathlib.Path(__file__).resolve().parents[2]
left_out = set(re.findall(r'"([A-Z][^"]*\.swift)"', (root / 'Package.swift').read_text()))
named = re.compile(r"\bMacs?\b|macOS|System Settings|\bFinder\b|[Mm]enu bar|\bTrash\b|AirDrop|Quick Look|\bDock\b|[⌘⌥⌃⇧]|\bCommand\b|\bOption\b|Apple Mail|\b(?:in|from|read) Mail\b|\bMail isn|Open Mail\b|\bReturn\b|Holding keys back|Maccy|(?i:beside|by|below|under|left of|down from|onto|up to|on|than) the camera\b|The camera stays fixed")
skip = re.compile(r"Mozilla/|/System/|^Commands$|Command Line Tools")

def literals(s):
    """Each string literal's own words, split where something is put in."""
    i, n = 0, len(s)
    while i < n:
        if s.startswith('//', i):
            i = s.find('\n', i)
            if i < 0: return
        elif s.startswith('"""', i):
            i = s.find('"""', i + 3) + 3
            if i < 3: return
        elif s[i] == '"':
            parts, now, i = [], '', i + 1
            while i < n and s[i] != '"':
                if s[i] == '\\':
                    c = s[i + 1]
                    if c == '(':
                        depth, i = 1, i + 2
                        inner = i
                        while depth and i < n:
                            if s[i] == '"':
                                # A string inside: its words count too.
                                j = i + 1
                                while s[j] != '"': j += 2 if s[j] == '\\' else 1
                                i = j
                            depth += (s[i] == '(') - (s[i] == ')')
                            i += 1
                        yield from literals(s[inner:i - 1])
                        parts.append(now); now = ''
                        continue
                    if c == 'u':
                        e = s.index('}', i); now += chr(int(s[i + 3:e], 16)); i = e + 1; continue
                    now += {'n': '\n', 't': '\t', '0': '\0'}.get(c, c); i += 2; continue
                now += s[i]; i += 1
            i += 1
            yield tuple(parts + [now])
        else:
            i += 1

whole, pieces = set(), set()
for f in sorted((root / 'Sources').rglob('*.swift')):
    p = f.relative_to(root / 'Sources').as_posix()
    if not p.startswith(('Nook/', 'NookCore/')) or any(p.endswith('Nook/' + x) or p == 'Nook/' + x for x in left_out): continue
    for l in literals(f.read_text()):
        if not any(named.search(x) for x in l) or any(skip.search(x) for x in l): continue
        # A key on its own is only words where nothing else could be meant.
        (whole.add(l[0]) if len(l) == 1 else pieces.add(l))

def q(s): return '"' + s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\t', '\\t').replace('\0', '\\0') + '"'
out = '// Made by scripts/windows/words.py. What Nook says that names a Mac.\nenum HereData {\n    nonisolated static let whole: Set<String> = [\n'
out += ''.join(f'        {q(s)},\n' for s in sorted(whole))
out += '    ]\n    /// Lines with something put in, by the words around it.\n    nonisolated static let pieces: [[String]] = [\n'
out += ''.join('        [' + ', '.join(q(x) for x in l) + '],\n' for l in sorted(pieces) if sum(map(len, l)) > 3 or any(re.search('[⌘⌥⌃⇧]', x) for x in l))
out += '    ]\n}\n'
to = root / 'Sources/Port/PortUI/HereData.swift'
if '--check' in sys.argv:
    sys.exit(0 if to.exists() and to.read_text() == out else 'Run scripts/windows/words.py')
to.write_text(out)
print(len(whole), 'lines and', len(pieces), 'with something put in')
