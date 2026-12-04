# Nook

A small folder in your Mac's menu bar. Click it and it opens into tool tiles:

<p align="center"><img src="docs/images/plan.jpg" width="520" alt="Nook open on Plan, with to-dos under the tool tiles"></p>

- **Timer**: press on the tile and drag down to set it. Repeating and daily timers too.
- **Book**: a Quick Look–style PDF reader that keeps your place and tells you how long is left.
- **Plan**: quick to-dos and notes with reminders. A to-do's Start runs a timer named after it.
- **Speak**: now and then, a big open question to answer out loud. An on-device coach polishes
  your answer in a calm, sure voice.
- **Wisdom**: a quiet line on a schedule, drawn from timeless classics, the books you're reading
  and lines you keep. Kept lines go to Plan as notes to remember.

Nook is native Swift (AppKit + SwiftUI) with Liquid Glass. It costs nothing while idle: no polling
and no timers ticking in the background. Everything runs on your Mac. The coach and the wisdom
judge use Apple's on-device model where available.

<p align="center">
  <img src="docs/images/timer.jpg" width="32%" alt="Timer with two running timers">
  <img src="docs/images/wisdom.jpg" width="32%" alt="Wisdom panel">
  <img src="docs/images/folder.jpg" width="32%" alt="The folder's tool tiles">
</p>
<p align="center"><img src="docs/images/wisdom-card.jpg" width="440" alt="A Wisdom card below the menu bar"></p>

Shown in the Expressive look; Liquid Glass and Hybrid are a click away in Settings.

## Install

Needs macOS 26 and Swift 6.2 or later (Xcode 26).

```bash
scripts/build-app.sh --run   # builds, signs ad hoc, installs to ~/Applications/Nook.app, launches
```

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
scripts/frame-check.sh      # frame-by-frame motion check (folder, panels, cards, reader zoom)
scripts/energy-check.sh 30  # idle CPU and wakeups
```
