#!/usr/bin/env python3
"""Writes Sources/Nook/App/SettingsLabels.swift: every setting's own label and the Settings page it is on, so
searching Settings (and Type anything) finds the setting itself, not only its page.

Run it after adding or renaming a setting: scripts/settings-labels.py
It reads the labels straight from the pages' code (Toggle, Choose, ChoicePicker, Nudge, Picker, Section…), so they
can never drift from what the window shows.
"""
import os
import re

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SRC = os.path.join(ROOT, "Sources", "Nook")
OUT = os.path.join(SRC, "App", "SettingsLabels.swift")

LABEL = re.compile(r'\b(Toggle|Choose|ChoicePicker|Nudge|Picker|Stepper|LabeledContent|Rest|Section|EditRow|ToggleRow|Row)\("([^"\\]{3,80})"')
STRUCT = re.compile(r'^(?:private |fileprivate )?struct (\w+)\b', re.M)
# The window's own pages, by the view that draws them (SettingsWindow's switch).
PAGES = {
    "ArrangeHome": "home", "WeatherSection": "home",
    "ArrangeTools": "tools", "ToolGrid": "tools",
    "ClosedSettings": "camera",
    "LookSettings": "look", "MovementSection": "look",
    "OpeningSettings": "opening", "ScreensSection": "opening",
    "ShortcutsPage": "shortcuts", "GeneralPage": "general", "AdvancedPage": "energy",
    "ClipSyncSettings": "clipsync",
}


def structs(paths):
    """Each struct's own text, by name."""
    out = {}
    for path in paths:
        text = open(path, encoding="utf-8").read()
        marks = list(STRUCT.finditer(text))
        for i, m in enumerate(marks):
            end = marks[i + 1].start() if i + 1 < len(marks) else len(text)
            out[m.group(1)] = text[m.start():end]
    return out


def labels(name, bodies, seen):
    """Its labels and those of the views of its own it uses."""
    if name in seen or name not in bodies:
        return []
    seen.add(name)
    body = bodies[name]
    found = [m.group(2) for m in LABEL.finditer(body)]
    for other in bodies:
        if other != name and re.search(r'\b' + other + r'\b\s*[({]', body):
            found += labels(other, bodies, seen)
    return found


def swift_files(folder):
    return [os.path.join(d, f) for d, _, fs in os.walk(folder) for f in fs if f.endswith(".swift")]


entries = []  # (label, section)
app = structs(swift_files(os.path.join(SRC, "App")))
for view, section in PAGES.items():
    entries += [(label, section) for label in labels(view, app, set())]

tools = os.path.join(SRC, "Tools")
for folder in sorted(os.listdir(tools)):
    if folder.startswith("_"):
        continue
    files = swift_files(os.path.join(tools, folder))
    bodies = structs(files)
    for path in files:
        text = open(path, encoding="utf-8").read()
        tool = re.search(r'let id = "(\w+)"', text)
        page = re.search(r'func settings\(\) -> AnyView \{ AnyView\((\w+)\(', text)
        if tool and page:
            entries += [(label, tool.group(1)) for label in labels(page.group(1), bodies, set())]

unique, seen = [], set()
for label, section in entries:
    if (label.lower(), section) not in seen:
        seen.add((label.lower(), section))
        unique.append((label, section))


def quoted(s):
    return '"' + s.replace('"', '\\"') + '"'


with open(OUT, "w", encoding="utf-8") as out:
    out.write("// Written by scripts/settings-labels.py from the settings pages' own labels. Run it after adding a setting.\n\n")
    out.write("extension SettingsIndex {\n    /// Every setting by the words beside it, and the page it is on.\n    static let labels: [SettingsIndex] = [\n")
    for label, section in unique:
        out.write(f"        .init(title: {quoted(label)}, words: \"\", section: {quoted(section)}, isSetting: true),\n")
    out.write("    ]\n}\n")
print(f"{len(unique)} settings written to {os.path.relpath(OUT, ROOT)}")
