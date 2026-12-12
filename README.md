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
- **Battery use.** Timers schedule their next event. Clipboard history, Stats, media playback
  and open websites can run periodically. Measure the current setup with `scripts/energy-check.sh`.
- **Tested core logic.** Parsing, timer maths, the book model and storage live in a UI-free
  `NookCore` module covered by Swift Testing suites.
- **Built to be driven by scripts and AI agents.** The built-in CLI supports
  `--json`, and [AGENTS.md](AGENTS.md) explains how to control Nook and add a tool.
- **A full release pipeline.** A stable self-signed code-signing identity, a one-line
  installer, in-app self-updates and a changelog, with no zip to download.
- **Connected, opt-in.** Two-way sync with Apple Reminders and Calendar through EventKit. It's
  driven only by change notifications, and the merge rules are pure and unit-tested.
- **On-device AI.** Apple's on-device model coaches spoken answers and picks lines of wisdom.
  These features run locally. Pages in Float connect to the sites you open.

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
- **Menu Bar** groups icons into shown, hidden and always hidden sections. Settings → Menu Bar
  controls whether opening the folder reveals icons, how long to hover and when to hide them
  again. Moving icons and opening another app’s menu require macOS Accessibility access.
- **Float** keeps a page or a video in a resizable window. Pick Float and paste a link with
  ⌘V or Control-V. Type search terms and press Return to search. Drag a video or the handle at
  the top of a page to move it. Use the pin to keep it on top. The link icon or ⌘L edits the link.
  - Click a video or press Space to play or pause. J and L jump ten seconds, arrow keys jump
    five seconds, and M toggles mute. Move the pointer over the video to show the timeline.
  - Use the captions menu for local SRT or VTT files. In Settings → Float, place captions
    over the video, below it, or in a separate window. Web captions depend on the site.
    If a site needs sign-in or its own controls, switch to the full page.
  - Open windows, including URLs, are stored locally. Use Settings → Float to change restoration.
- **Awake** keeps the Mac awake for a chosen duration, until a time, or while a rule matches.
  Closed-lid operation is optional. Review the system-wide permission in Settings → Awake before
  setting it up. Regular sessions work without installing the closed-lid helper.
- **ClipSync and MiniCast Host** are separate Mac apps. Settings → Clipboard and Settings →
  MiniCast offer optional shortcuts to launch them or open their menus. Their settings control
  sharing, pairing and permissions. “Running” only describes the app process. Use ClipSync
  on a trusted network because its transfers are unencrypted.
- **Mirror** (off until you turn it on): a camera preview that grows out of its tile, to check how you
  look. Shows you as others see you on a call (or flipped, in Settings). The small save button keeps a
  photo; drag the photo, or the mirror itself, anywhere to drop one there.

Two-finger swipe between pages of tiles if you turn Pages on, and a short guided tour on first launch.

Settings → Advanced shows background activity and controls for energy use and Apple Intelligence.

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

That command is the only way to get Nook: there's nothing to download from GitHub, because macOS
warns that a browser-downloaded app "may be harmful" unless Apple has notarized it. What changed in
each version is in [CHANGELOG.md](CHANGELOG.md).

To build it yourself (Xcode 26): `scripts/build-app.sh --run`. To publish a new version for
everyone: `scripts/release.sh 1.2.0 "What changed"`.

## Control it from the terminal

The app includes a CLI for scripts and coding assistants.

```bash
nook timer 25m tea
nook book open ~/Books/novel.pdf
nook plan add call mum tomorrow 4pm
nook wisdom now
nook float open x.com
nook float video ~/Movies/talk.mp4
nook float subtitles ~/Movies/talk.srt
nook float list --json
nook awake status --json
nook clipboard sync --json    # reports ClipSync status without reading clipboard history
nook minicast status --json
nook help
```

Install the `nook` link in Settings → Agents. [AGENTS.md](AGENTS.md) describes the app architecture
and how to add a tool. Run `nook help` for the current commands.

## Develop

Open this folder, the one containing `Package.swift`, in your editor or coding assistant.
The Swift package is self-contained. No previous chat or provider-specific workspace is required.
Start with `Sources/Nook/Tools/Registry.swift` for the tool list. The floating window, web and native
players, and controls live in `Sources/Nook/Tools/Float`. State and parsing live in `Sources/NookCore`.
The app stores user data separately in `~/Library/Application Support/Nook`.

Build locally with `scripts/build-app.sh --no-install` to make `build/Nook.app`. The `--run`
option replaces the installed app and restarts it. The installation command above fetches the
published version and can replace local work in Applications.

```bash
swift test                  # core logic
scripts/float-check.sh      # native and WebKit playback in a temporary copy, needs ffmpeg and a desktop
scripts/frame-check.sh      # frame-by-frame motion check (folder, panels, app folders, cards, reader zoom)
scripts/energy-check.sh 30  # idle CPU and wakeups
```
