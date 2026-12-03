# Nook — design spec

Date: 2026-12-03 · Status: approved in brainstorming, pending final spec review

Nook is a native macOS menu bar "folder" that pops open into small tools. It ships with two
tools, a drag-to-set **Timer** and a Quick Look–style PDF **Book** reader, and is built so
agents can add more tools and drive the running app from the terminal. Hard goals, in order:
near-zero battery use, feels instant and polished, easy for agents to extend and control.

## 1. Platform and build

| Decision | Choice | Why |
|---|---|---|
| Language/UI | Swift 6.4, SwiftUI inside AppKit windows | Drawing/animation run in system frameworks (Core Animation runs out of process), so no language can be lighter than calling them directly. Rust would reach the same frameworks through bindings, without SwiftUI springs. Web stacks (Tauri/Electron) keep a browser engine resident. |
| Minimum OS | macOS 26 (dev machine: macOS 27.2, M5 MacBook Air) | Needed for Liquid Glass APIs (`glassEffect`, `GlassEffectContainer`). |
| Project | Swift Package + `scripts/build-app.sh` | All plain text (no `project.pbxproj`), agent-editable; `swift build` / `swift test` from CLI. Script wraps the binary into `Nook.app` with `Info.plist` (`LSUIElement`, `nook://` URL scheme), ad-hoc signs it, installs to `~/Applications`. |
| Dependencies | None (third-party) | Every feature below is covered by AppKit, SwiftUI, PDFKit, Carbon hotkeys, UserNotifications, ServiceManagement. |
| Concurrency | Swift 6 strict, UI state `@MainActor @Observable` | Data-race safety; all state is UI-bound and tiny. |

## 2. Architecture

```
Nook/
  AGENTS.md              how to add a tool + full CLI reference
  Package.swift
  Sources/Nook/
    App/                 entry, status item, folder panel, settings window, hotkeys,
                         motion + glass tokens, state store, URL/CLI router
    Tools/
      Tool.swift         the NookTool contract
      Registry.swift     `static let all: [any NookTool] = [TimerTool(), BookTool()]`
      Timer/  Book/  _Template/
  Tests/NookTests/
  scripts/build-app.sh  scripts/energy-check.sh
```

**NookTool contract** — each tool provides:
- identity: `id` (e.g. `"timer"`), display name, SF Symbol;
- its folder tile (SwiftUI) and what click, drag and right-click do on it;
- a settings page (SwiftUI) shown in the Settings sidebar;
- CLI commands: `handle(command:args:) -> output` used by both `nook://` links and `nook`;
- its own state file under `~/Library/Application Support/Nook/<id>.json`.

Adding a tool = copy `Tools/_Template`, rename, add one line to `Registry.swift`. It then
appears in the folder, Settings and `nook help` with no other edits.

**Persistence**: settings in `UserDefaults` (readable via `defaults read`); tool state as small
JSON files written atomically, only when state changes (debounced where it changes rapidly).

## 3. Menu bar and folder

- One `NSStatusItem` (AppKit; SwiftUI `MenuBarExtra` cannot do press-drag or right-click).
- Click → the **folder**: a borderless, non-activating `NSPanel` hosting SwiftUI with a Liquid
  Glass surface. It morphs out of a small glass blob under the icon and the tool tiles spring
  out with a stagger. Esc, clicking the icon again, or clicking outside closes it (outside-click
  monitor exists only while open). The panel is destroyed on close.
- Folder content: tool tiles (row by default; grid option), then running timers list when any.
- Icon state: plain folder when idle; a progress ring for the soonest-ending timer when one
  runs (Gestimer's complaint: idle and running looked identical). Optional `12m` / `12:04` text.
- Setting: pin any tool out as its own menu bar icon (off by default). A pinned timer icon
  supports the same drag/right-click as its tile.

## 4. Motion and look

Default appearance **Liquid Glass** with "bouncy but damped, sleek" springs. Appearance
setting also offers **Hybrid** (glass + Material 3 Expressive tinted tiles and shape morphs)
and **Expressive** (solid tonal surfaces, bouncier springs).

Motion tokens (SwiftUI `.spring(duration:bounce:)`; all interruptible/retargetable):

| Token | Spring | Use |
|---|---|---|
| `pop` | 0.42 s, bounce 0.22 | folder open, pill → timer row |
| `tile` | 0.38 s, bounce 0.25, 30 ms stagger; from scale 0.6, y −8, opacity 0 | tiles appearing |
| `exit` | 0.24 s, bounce 0 | any close/dismiss (exits faster than entrances) |
| `press` | 0.16 s, bounce 0; scale 0.96 | pressed tiles/buttons |
| `zoom` | 0.45 s, bounce 0.15; close uses `exit` | book open from tile/icon |
| `tick` | 0.12 s, bounce 0.3; scale 1.06 (1.14 on round numbers) | timer pill on each step |

Motion setting: **Bouncy** (above) / **Calm** (all bounces ≤ 0.08) / **Reduced** (opacity
crossfades, 0.15 s). System Reduce Motion forces Reduced. Rules: tracked elements follow the
pointer 1:1 with no animation; nothing shifts layout when it appears; transforms and opacity
only.

## 5. Timer tool

**Drag to set (tile or pinned icon).** Press and drag down; an overlay window (click-through,
exists only during the drag) draws a line from the tile and a glass pill at the pointer.

Progressive scale (default), 39 steps after an 8 pt dead zone:

| Range | Step |
|---|---|
| 5 s – 55 s | 5 s |
| 1 m – 10 m | 1 m |
| 15 m – 60 m | 5 m |
| 1 h 15 – 3 h | 15 m |

Default 9 pt per step (≈ 351 pt full range); "Drag sensitivity" setting 6–14 pt. Inside the
dead zone, or back over the tile, the pill reads "Cancel". Esc cancels. Release starts the
timer; the pill springs into a row in the timers list with an inline name field that fades out
after 3 s if untouched.

Alternate scales (setting): **Precision by sideways** (down = time; horizontal offset picks
seconds / minutes / 15-minute steps) and **Linear** (full drag = chosen max, default 60 m).

Haptics via `NSHapticFeedbackManager` (felt only with a finger on a Force Touch trackpad, which
is the case mid-drag): light tick per step, stronger at 1 m, 5 m, 15 m, 30 m, 1 h, 2 h, 3 h.
Setting: Off / Subtle / Strong; every step or round numbers only.

**Click tile** → timers view in the folder: each timer shows a progress ring, name, time left,
pause/resume, +1 m, rename, stop; a type box; recent durations as chips.

**Type box grammar** (also used by Repeat/At-a-time and `nook timer`):
- duration: number + unit, units combinable: `90s`, `25m`, `1h`, `1h30`, `1h30m`, `2h5m10s`;
  a bare number means minutes (`25` = 25 m);
- clock time → next occurrence today/tomorrow: `3:30pm`, `3pm`, `15:30`, optional `at ` prefix.
  `h:mm` without am/pm and hour ≤ 12 means the next occurrence of that time (morning or
  afternoon, whichever comes first).
- invalid input shakes the box and shows a one-line hint; nothing starts.

**Right-click tile** → menu: *Repeat every* ▸ 15 m · 30 m · 1 h · 2 h · Custom… (type) ·
*At a time…* (type) · *Daily at…* (type) · *Recent* ▸ · *Stop all*. Repeating timers restart
automatically when they finish and show a ↻ badge.

**Firing.** A timer stores its absolute end date (or remaining time while paused), never a
countdown. One one-shot `DispatchSourceTimer` per pending fire (small leeway) plus a
`UNNotificationRequest` scheduled for the same moment as a backup if the app isn't running.
On launch/wake, timers are reloaded and rescheduled; any that passed while the app was dead
fire once, immediately, marked "finished at 3:12 PM".

**Finish alerts** (each a setting): notification banner with Snooze (length setting, default
5 m) / Restart / Done — on; sound (system sound picker) — on; screen-edge glow (colour
setting; click-through window per screen, Core Animation pulses ×3, then destroyed) — on;
overlay card (centered glass card until dismissed) — off.

**Multiple timers** setting (on): each drag adds one. Off: a new timer replaces the running one.

**Battery.** Nothing ticks between start and finish. The menu bar ring redraws only when its
visible arc would change (≈ 100 redraws per timer, with ≥ 10 % tolerance); `mm:ss` text, if
enabled, updates at 1 Hz with tolerance only while a timer runs; the timers list in the folder
updates only while the folder is open.

## 6. Book tool (PDF)

**Open.** Click the tile or press ⌥⌘B (recordable). The reader zooms out of the tile, or the
menu bar icon when opened by hotkey/CLI (Quick Look style; content layer scales with the `zoom`
spring, window shadow enabled once settled), at the exact page, in-page scroll position and
zoom where you left off.

**Window.** Resizable glass panel, thin title bar: title, `212 / 604`, progress bar, Lock, Aa
(page look and layout), full-screen. Remembers frame.

**Close.** Esc, ⌥⌘B again, or clicking another app (unless locked). Zooms back into its origin.
The panel, `PDFView` and `PDFDocument` are released on close.

**Lock.** Stays open when focus moves, floats above all apps and Spaces including full-screen
apps. Ghost option: while locked and the pointer is outside, fade to a set opacity (tracking
area, event-driven). Lock state is remembered.

**Library.** Right-click tile → recent books (each keeps its own position), *Open PDF…*;
dropping a PDF on the tile sets it. Files are tracked by URL bookmark data, so moving or
renaming a PDF keeps its record.

**Reading.** ← → space page, ⌘+ / ⌘− zoom, ⌘F find, G go-to-page, ⌘D bookmark page, bookmarks
list in Aa. Progress % and "time left" from measured reading pace (seconds per page while the
reader is visible). Page look: Original / Dark (inverted with hue rotated 180° so images keep
natural colour) / Sepia. Layout: continuous / single page / two-page.

**Never loses your place.** Position (page index, point in page, scale) is saved 1 s after
scrolling stops, on page change, on close, and on quit (`applicationWillTerminate`). A force
quit loses at most ~1 s.

**Reader style** setting: Quick Look (default) / Side drawer (slides in from the right edge) /
Focus (centered, dims the rest of the screen).

**Battery.** PDFKit renders visible pages only; nothing runs while closed.

## 7. Settings window

`NSWindow` hosting a SwiftUI sidebar layout (chosen over the SwiftUI `Settings` scene, which is
awkward to bring forward from a menu bar–only app). Opening it temporarily makes the app a
regular app so the window comes to the front; closing it returns to menu bar only.

Sections: **General** (launch at login via `SMAppService`, pin tools, folder row/grid) ·
**Appearance** (style, motion, accent colour, tile size) · **Timer** · **Book** · **Shortcuts**
(recorder; defaults ⌥⌘B book, ⌥⌘T quick-type timer; folder unassigned) · **Agents** (install
button symlinks `/usr/local/bin/nook` → the app binary; if that folder isn't writable it uses
`~/.local/bin/nook` and shows the PATH line to add; example commands; link to AGENTS.md) ·
**About**.

Hotkeys use Carbon `RegisterEventHotKey`: no Accessibility permission, no polling. A
modifier-only "tap ⌘⌥" trigger is not offered by default (needs Accessibility and wakes on every
modifier press); it can be added as an opt-in later.

## 8. Agent control

The same binary is the CLI: run with arguments (via the `nook` symlink) it acts as a client and
exits. Writes go through `nook://` URLs opened in the background (macOS delivers them to the
running app or launches it); reads come from the JSON state files. No server, nothing listening.

```
nook timer <duration|time> [name]      nook book open <path.pdf>
nook timer list [--json]               nook book toggle
nook timer pause|resume|stop <id|all>  nook book status [--json]
nook timer repeat <interval> [name]    nook book page <n>
nook folder                            nook settings
nook help
```

Human-readable output by default, `--json` for agents; non-zero exit code with a one-line error
on bad input. `AGENTS.md` documents this and the add-a-tool steps.

## 9. Error handling

- Unparseable timer input: shake + hint (UI), exit 2 + message (CLI). Nothing starts.
- Notification permission denied: in-app alerts still work; Settings shows a one-line note with
  a button to open System Settings.
- PDF missing/unresolvable bookmark: tile shows the book greyed with "Locate…"; record kept.
- Encrypted PDF: prompt for its password in the reader (PDFKit unlock); not stored.
- Corrupt state JSON: renamed to `<id>.corrupt-<date>.json`, tool starts empty, one notice.
- Hotkey already taken by another app: recorder shows "In use" and keeps the old binding.

## 10. Testing

1. **Unit tests** (`swift test`): type-box parser (durations, clock times, invalid input);
   progressive / sideways / linear scale mapping and step boundaries; next-fire logic for
   repeat, daily, paused, sleep gaps and DST changes; JSON round-trips for timers and book
   records; CLI argument → URL command parsing.
2. **Energy check** (`scripts/energy-check.sh`): samples `top` (CPU %, idle wakeups) for 30 s in
   each state — idle, timer running (ring only), folder open, book open — and fails if idle
   wakeups average > 0.1/s or idle CPU average > 0.1 %.
3. **Feel loop**: build → launch → drive the real app with computer use (open folder, drag
   timers to several values, cancel, right-click repeat, open/close/lock/resize the book,
   switch styles and motion modes) → screenshots → check against: nothing jumps, interruptible,
   exits faster than entrances, press feedback, no layout shift, 1:1 tracking, Reduce Motion
   respected, dark and light → fix → repeat until a full pass finds nothing.
4. **Restart test**: kill the app mid-timer and mid-book; relaunch; timer fires on time, book
   reopens at the same position.

## 11. Build order

1. Shell: status item, folder panel, glass + motion tokens, Settings window, tool registry,
   URL router + CLI, AGENTS.md, `_Template`.
2. Timer tool.
3. Book tool.
4. Polish loop + energy checks until clean.

## Out of scope (for now)

EPUB, App Intents/Shortcuts actions, modifier-only hotkey, iCloud sync, timer history export.

## 12. Changes made while building (2026-12-04)

What shipped differs from the sections above in these places. The code is the reference.

- **Motion tokens tightened** to keep UI springs near 300 ms (Emil Kowalski): `pop` 0.34 s/0.2,
  `tile` 0.30 s/0.22 with 25 ms stagger, `exit` 0.20 s/0, `press` 0.14 s, `zoom` 0.40 s/0.12,
  `layout` 0.30 s/0.1. Source: `Sources/Nook/App/Motion.swift`.
- **Keyboard opens are instant.** The book hotkey and Esc/⌘W skip the zoom by default
  (Settings → Book → "Animate when opened from the keyboard"). Clicking the tile always zooms.
- **Folder panel is kept, not destroyed.** It is ordered out with its content unmounted, so the
  countdown views stop and the idle cost is the same, without rebuild latency.
- **Zoom flight uses a stand-in window.** A window can't draw outside its frame, so the flight
  from the tile (or menu bar icon on close) runs in a short-lived click-through window holding
  the visible pages as layers, then crossfades to the real reader.
- **Reader keeps the document for 2 minutes after closing**, then releases it (PDFKit's page
  cache is ~150 MB for a large window). Reopening within 2 minutes is instant.
- **Reader shortcuts:** ⌘F find, ⌘G / ⇧⌘G next/previous, ⌥⌘G go to page, ⌘D bookmark, ⌘L lock,
  ⌃⌘F expand, ⌘W or Esc close, ⌘0 fit, ⌘= / ⌘− zoom.
- **Reading pace** counts time per page across sessions; closing the reader doesn't count as
  finishing a page.
- **Status item menus open on press** and then hand the button a mouse-up, so the button never
  stays in event-tracking mode (which would block `nook://` commands and typing).
- **Measured energy** (`scripts/energy-check.sh`, M5 MacBook Air): idle with two timers running,
  0 % CPU and 0–0.33 wakeups/s; reader open and idle, 0.33 wakeups/s.
- **Esc and ⌘W zoom the reader away** like Quick Look. Only the ⌥⌘B toggle stays instant by
  default, because it's the one summoned many times a day.
- **First reads happen off the main thread.** macOS holds the first read from Documents, Desktop,
  Downloads or iCloud Drive until the person answers a privacy prompt. Nook does that first read on a
  background thread, holds later book commands in order, and only then touches the file on the main
  thread, so the menu bar and timers keep working while the prompt is up.
