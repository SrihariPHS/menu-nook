# Nook

> [!IMPORTANT]
> **Nook is a portfolio project.** I built it to show how I design and engineer a native Mac app
> from start to finish: product idea, interaction design, motion, performance, testing and
> releases. It's a real app that I use every day, and you're welcome to install it. It is not a
> commercial product, though: it comes with no warranty or support promises, and features change
> as I experiment.

## What this project shows

- **Native macOS engineering.** Swift 6 with strict concurrency checking, AppKit and SwiftUI
  working together, Liquid Glass, a menu bar status item, global hotkeys, notifications,
  Accessibility and the camera.
- **Motion design held to a standard.** Spring-based, interruptible animations built from shared
  motion tokens, with Reduced Motion respected. A frame-by-frame check (`scripts/frame-check.sh`)
  films each transition and fails on jumps, clipping or dropped frames.
- **Battery first.** No polling and no repeating timers. Each tool schedules only its next real
  event, so Nook sits at 0% CPU with no wakeups while idle (`scripts/energy-check.sh`).
- **Tested core logic.** Parsing, timer maths, the book model and storage live in a UI-free
  `NookCore` module covered by Swift Testing suites.
- **Built to be driven by scripts and AI agents.** Every action has a CLI command, reads support
  `--json`, and [AGENTS.md](AGENTS.md) explains how to control Nook and add a tool.
- **A full release pipeline.** A stable self-signed code-signing identity, GitHub releases, a
  one-line installer and in-app self-updates.
- **Connected, opt-in.** Two-way sync with Apple Reminders and Calendar through EventKit. It's
  driven only by change notifications, and the merge rules are pure and unit-tested.
- **On-device AI.** Apple's on-device model coaches spoken answers and picks lines of wisdom.
  Nothing leaves the Mac.

## What it is

A small folder in your Mac's menu bar. Click it and it opens into tool tiles:

<p align="center"><img src="docs/images/plan.jpg" width="520" alt="Nook open on Plan, with to-dos under the tool tiles"></p>

- **Timer**: press on the tile and drag down to set it. Repeating and daily timers too.
- **Book**: a Quick Look–style PDF reader that keeps your place and tells you how long is left.
  Reading a few? Swipe two fingers across the Book tile to switch between up to six books on
  your shelf (put them in your order in Settings).
- **Plan**: quick to-dos and notes with reminders. A to-do's Start runs a timer named after it.
  Optional, off until you turn it on: to-dos sync both ways with a “Nook” list in Apple
  Reminders (so they're on your phone), timed ones go on a “Nook” calendar, and Plan can show
  what's left of today's calendar.
- **Speak**: now and then, a big open question to answer out loud. An on-device coach polishes
  your answer in a calm, sure voice.
- **Wisdom**: a quiet line on a schedule (every minute to every few hours), drawn from timeless
  classics, the books you're reading and lines you keep. Kept lines go to Plan as notes to remember.
- **Apps**: add any app, file or folder so it opens from the menu bar. The Apps tile is a folder:
  click it and your apps spring out of it as tiles, like an iOS folder. Or give an app its own
  tile, with its own icon, a translucent one, a symbol from the library, or your own SVG or PNG.
- **Menu Bar**: a folder of your other menu bar apps, opening the same way; click one for its
  menu, even while its icon is tucked. Turn on Tucking and Nook gathers every icon behind its
  divider, so the menu bar stays clear (needs Accessibility: it ⌘-drags each icon once, so the
  pointer flicks for a moment). Right-click an app's tile for Always Show or Tuck Away.
- **Mirror** (off until you turn it on): a camera preview that grows out of its tile, to check how you
  look. Shows you as others see you on a call (or flipped, in Settings). The small save button keeps a
  photo; drag the photo, or the mirror itself, anywhere to drop one there.

Two-finger swipe between pages of tiles if you turn Pages on, and a short guided tour on first launch.

Nook is native Swift (AppKit + SwiftUI) and translucent. It costs nothing while idle: no polling
and no timers ticking in the background. Everything runs on your Mac. The coach and the wisdom
judge use Apple's on-device model where available. Settings › Advanced shows what Nook is using
and everything that can wake it, with a switch for each, plus a stiller menu bar ring, relaxed
timing, and Apple Intelligence off.

<p align="center">
  <img src="docs/images/apps.jpg" width="48%" alt="The Apps folder open, its apps as tiles">
  <img src="docs/images/menubar.jpg" width="48%" alt="The Menu Bar folder open, with Tucking on">
</p>
<p align="center">
  <img src="docs/images/timer.jpg" width="40%" alt="Timer with running timers">
  <img src="docs/images/folder.jpg" width="40%" alt="The folder's tool tiles">
</p>
<p align="center"><img src="docs/images/wisdom-card.jpg" width="440" alt="A Wisdom card below the menu bar"></p>

## Install

Needs macOS 26. Paste this into Terminal (it's also how you update by hand):

```bash
curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash
```

Nook then keeps itself up to date: it checks GitHub once a day, installs the new version and
restarts (Settings → General → Updates, or `nook update`).

**Downloaded Nook.zip in a browser instead?** macOS says Nook "may be harmful" or can't be
opened, because it isn't notarized by Apple (that needs a paid Apple Developer account). The line
above avoids this. Otherwise: move Nook.app into Applications, open it once, then go to System
Settings → Privacy & Security, scroll down and click **Open Anyway** next to Nook, then confirm.
Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Nook.app`.

To build it yourself (Xcode 26): `scripts/build-app.sh --run`. To publish a new version for
everyone: `scripts/release.sh 1.2.0 "What changed"`.

## Control it from the terminal

Everything has a command, so scripts and AI agents can drive it too:

```bash
nook timer 25m tea
nook book open ~/Books/novel.pdf
nook plan add call mum tomorrow 4pm
nook wisdom now
nook help
```

Install the `nook` link in Settings → Agents. [AGENTS.md](AGENTS.md) covers the full command
list, how the app works and how to add a tool of your own.

## Develop

```bash
swift test                  # core logic
scripts/frame-check.sh      # frame-by-frame motion check (folder, panels, app folders, cards, reader zoom)
scripts/energy-check.sh 30  # idle CPU and wakeups
```
