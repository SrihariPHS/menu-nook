# Nook

A small folder in your Mac's menu bar. Click it and it opens into tool tiles:

<p align="center"><img src="docs/images/plan.jpg" width="520" alt="Nook open on Plan, with to-dos under the tool tiles"></p>

- **Timer**: press on the tile and drag down to set it. Repeating and daily timers too.
- **Book**: a Quick Look–style PDF reader that keeps your place and tells you how long is left.
- **Plan**: quick to-dos and notes with reminders. A to-do's Start runs a timer named after it.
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
judge use Apple's on-device model where available.

<p align="center">
  <img src="docs/images/timer.jpg" width="32%" alt="Timer with two running timers">
  <img src="docs/images/wisdom.jpg" width="32%" alt="Wisdom panel">
  <img src="docs/images/folder.jpg" width="32%" alt="The folder's tool tiles">
</p>
<p align="center"><img src="docs/images/wisdom-card.jpg" width="440" alt="A Wisdom card below the menu bar"></p>

## Install

Needs macOS 26. Paste this into Terminal (it's also how you update by hand):

```bash
curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash
```

Nook then keeps itself up to date: it checks GitHub once a day, installs the new version and
restarts (Settings → General → Updates, or `nook update`).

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
