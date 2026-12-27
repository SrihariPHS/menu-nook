# Nook — guide for agents

Nook is a native macOS notch app (Swift 6, AppKit + SwiftUI, macOS 26+). It opens from the camera, or a
floating island on other displays, and you can type into it at once: an app, a timer, a to-do, a sum, a tool.
Its tools are **Timer**, **Book** (a PDF reader that keeps your place; ⌘K keeps the selected text), **Plan**
(to-dos and notes with reminders), **Clipboard**, **Music**, **Tray**, **Websites**, **Videos**, **Inbox**, **Awake**, **Stats**,
**Mirror**, **Speak** (a question to answer out loud, with an on-device coach), **Quotes**, and three apps it can connect to:
**Flick**, **ClipSync** and **Tandem**. In code and commands some keep older ids: Websites is `feeds`, Videos is `float`,
Music is `media`, Quotes is `wisdom`, Tandem is `minicast`. This file tells you how to **control**
Nook and how to **add a tool** to it.

## Control it

Everything a person can do has a command. The CLI is the app's own binary:

```bash
nook help                         # full list (install the `nook` link in Settings → Commands)
nook timer 25m tea                # start a timer; also 1h30, 90s, 3:30pm, "at 9", "in 20m"
nook timer list --json            # running timers as JSON
nook timer stop tea               # by id prefix, name, or "all"
nook timer repeat 45m stretch     # repeats until stopped
nook timer daily 9:00 standup
nook timer study chemistry 25/5x4 # focus and breaks in rounds; also studied --json, skip <name>
nook book open ~/Books/novel.pdf  # opens at the saved page
nook book add ~/Books/essay.pdf 40  # adds to the library without opening (optional start page)
nook book status --json           # title, page, progress, time left
nook book page 120
nook book next                    # also prev; shelf [list|add|remove|move <title> <1-6>] (up to 6 books)
nook plan add call mum tomorrow 4pm   # to-do; time words become a reminder
nook plan note Spanish verbs      # note
nook plan list --json             # to-dos (or: nook plan notes)
nook plan done "call mum"         # also start|revised|remove|pin|remember, by id prefix or title
nook plan today --json            # late or due today; also about [when]: remind me about what is in front of me
nook plan reminders on            # opt-in: sync with Apple Reminders; also calendar|agenda on|off, sync
nook speak now                    # ask a speaking question now; also: every 45m|off, history --json
nook wisdom now                   # show a line now; also: close, today, every 2h|off, list [books] --json
nook wisdom add Calm is a choice. -- Me   # keep a line of your own (text, then -- source)
nook menubar list                 # other menu bar apps; also: open <app>, tuck on|off, show|hide
nook mirror on                    # camera mirror tile (off by default); nook mirror open
nook mirror photo                 # saves a photo (Pictures › Nook, or Desktop in Settings)
nook clipboard list --json        # clipboard history (like Maccy); also open|search <words>|copy <n>|text|colour|clear|on|off
nook inbox write mum on my way    # gets a message ready, never sends it; also people|unread --json, add <name> <app> <number>, mail, chats
nook stats --json                 # CPU, GPU, memory, disk, network, battery, temperatures (works with Nook closed)
nook stats on                     # Stats tile (off by default); also open <tab>, bar on|off (menu bar readout), off
nook notch                        # open the notch; also close, home|sky|settings|tray|media|task|note or a tool
nook live list --json             # what shows by the camera while closed; also show|hide <kind>, side left [kind], shape, timers, dial, morph, on|off
nook live island dot               # without a notch: the island is a dip from the top, a pill or a camera dot; also always|activity|never
nook feeds instagram              # a site in a small window; also whatsapp, youtube, x, pinterest…
nook say 25m tea                  # anything you could type in the notch: a time, a link, a to-do, a tool
nook weather set Sydney           # weather on Home (off by default); also open, off, list --json
nook clean                        # lock the keyboard for a minute to wipe it; nook clean off
nook awake on 2h                  # keep the Mac awake; also off, toggle, status --json
nook tandem on                    # Tandem (your phone and other computers in Nook windows); also off, open <device>, add, disconnect, devices|status --json, unused 1h
nook flick on                     # Flick in the notch (off by default); also off, open, stop, quit, status --json, unused 1h, ask <words> (fills the box, never sends)
nook tour                         # the welcome tour
nook tips now                     # the next reminder about something not set up; also on, off (they stop by themselves after a few days)
nook tray add ~/Downloads/a.pdf   # files in the tray; also list --json, remove <name>, clear
nook tray share                   # shows the switch that shares the tray through ClipSync (a link can't turn it on); share off
nook update                       # install the newest version now, with the Flick, ClipSync and Tandem inside it; nook version --json
nook settings timer               # open a Settings window page (energy: battery, CPU and memory switches); `nook notch settings` is the open page's own few
```

Without the link: `/Applications/Nook.app/Contents/MacOS/Nook <same arguments>`.

How it works, so you can rely on it:

- **Reads** (`list`, `status`) come straight from JSON state files in
  `~/Library/Application Support/Nook/<tool>.json`. They work even when Nook isn't running.
- **Writes** are validated in the CLI, then sent to the running app as a URL,
  `nook://<tool>/<action>?arg=…&arg=…` (for example `open -g "nook://book/page?arg=120"`).
  macOS launches Nook if needed.
- Exit codes: `0` ok, `1` couldn't reach the app, `2` bad input (message on stderr).
- Settings are UserDefaults: `defaults read app.nook.Nook`. Keys are listed in
  `Sources/Nook/App/Prefs.swift` (`Pref`). Writing one with `defaults write` applies live.

## Build, test, install

```bash
swift test                    # NookCore logic: parsing, drag scales, timer maths, book model, store
scripts/build-app.sh --run    # release build → /Applications/Nook.app, signs, relaunches
scripts/make-signing-cert.sh  # once per Mac: a fixed signing identity, so macOS keeps Nook's permissions across builds
scripts/energy-check.sh 30    # CPU, idle wakeups and memory at idle (target: 0 wakeups/s)
scripts/release.sh 1.2.0 --ready   # makes a release and leaves it in build/dist to be tried; --publish sends exactly that. Mac built here, Windows by GitHub from the same version; both go to the dist branch (apps self-update)
scripts/parts.txt             # the exact Flick, ClipSync and Tandem that go inside. To bring in a newer one, change its commit and release Nook
scripts/flick.sh              # builds the Flick that goes inside (build-app.sh runs it; NOOK_PARTS=clipsync leaves Flick out)
scripts/tandem.sh             # builds the Tandem that goes inside, from TandemHost and Tandem's own source; its windows are Sources/TandemWindow
scripts/install.sh            # what friends run (curl … | bash): installs the newest build from the dist branch
scripts/notch-check.sh        # presses, swipes, types and times the real notch in an isolated copy; safe to run any time
scripts/upgrade-check.sh <old Nook.zip> <new Nook.app>  # the published Nook updates itself to a new one, in a box of its own; also bad downloads
scripts/off-check.sh          # ClipSync and Tandem: never on, on, and off after real use, measured. Fails if anything is left; --planted proves it would
scripts/comings-check.sh      # apps without a Dock icon (Flick, ClipSync) are noticed opening and closing: use AppComings, never the NSWorkspace notices
scripts/float-check.sh        # floating windows, typing, drops and the island (ONLY="pages island" for parts of it)
scripts/frame-check.sh        # frame-by-frame: the notch opening and the reader's zoom (fails on jumps, clipping, choppiness)
```

## Windows

Windows runs the same source. `Sources/Port` provides the parts of SwiftUI and AppKit Nook uses, and `WindowsHost` (Rust) does the windows,
drawing and everything else Windows has to be asked for. Change the Mac's files and both change.

```bash
NOOK_PORT=1 swift build           # the Windows version built on a Mac: run it after any change here
NOOK_PORT=1 swift test --filter PortTests   # how presses and drags are shared out on Windows
scripts/windows/words.py          # after changing what Nook says about a Mac, its keys or its apps
scripts/windows/pretend.sh        # runs it with no Windows at all; also acts out steps you give it
scripts/windows/build.ps1         # on Windows: builds build\Nook
scripts/windows/check.ps1         # on Windows: points, types, clicks, reads, quits and comes back, and keeps pictures
scripts/windows/drags.ps1         # on Windows: drags everything that can be dragged, with a picture while each is held
scripts/windows/flick.ps1         # on GitHub's PCs only: the real Nook and the real Flick together
scripts/windows/install-check.ps1 # on GitHub's PCs only: installs with the line, over itself, and takes it off again
```

- GitHub builds and checks both kinds of PC for every pull request and on `main` (`.github/workflows/windows.yml`), and keeps the app and the pictures.
  Nook is built once for each; what points and types then runs on machines of its own, side by side.
- What only Apple has is in `#if !PORT`, or a file left out in `Package.swift` with one of the same name in `Sources/Nook/Windows`.
  Leave the setting out too: never show a switch that does nothing.
- Windows can deliver a press while Nook is still inside the last one. `tell` in `WindowsHost/src/lib.rs` makes those wait; wrap anything that waits for
  an answer on purpose in `meanwhile`. Never give the keyboard back or hide a window while a button is down: `holding` and `let_go` in `window.rs`.
- Ask Windows for things by name with `Windows.call` or `Windows.ask`, and answer in `WindowsHost/src/lib.rs`.

## Layout

```
Sources/NookCore/        pure logic, no UI, fully unit-tested (start here for behaviour)
Sources/Nook/App/        settings window, connected apps, hotkeys, CLI, motion, styles
Sources/Nook/Notch/      the notch: controller, surface, Home, Look and each tool's page (Pages/)
Sources/Nook/Tools/      one folder per tool; Registry.swift lists them
Sources/Nook/Tools/_Template/TemplateTool.swift   copy this to make a new tool
Tests/NookTests/         Swift Testing suites for NookCore
docs/superpowers/        design spec and implementation plan
```

## Add a tool

1. Copy `Sources/Nook/Tools/_Template/` to `Sources/Nook/Tools/<Name>/` and rename the type and `id`.
2. Add it to `Registry.makeTools()`.
3. Build. It now has a page in the notch, a page in Settings, a place under Type anything, and its commands in `nook help`.
   Add its id to `Strip.all` and to a group in `AllToolsPage`.

The `NookTool` protocol (`Sources/Nook/Tools/Tool.swift`) needs only `id`, `name`, `symbol`,
`settings()`, `cli(_:)` and `cliUsage`. Optional: `badge`, `hasPanel` + `panel()`, `click`,
`makeDrag` (press-and-drag from the tile), `menu()` (right-click), `acceptsDrop`/`drop` (files
dropped on the tile), `perform(_:)` (commands inside the app), `start()`, `willTerminate()`.

### Rules every tool follows

- **Battery first.** Nothing may wake the CPU while Nook is idle. No polling, no repeating timers.
  Schedule one wall-clock `DispatchSourceTimer` for the next real event, with leeway. Install
  event monitors only while your UI is on screen. Views that tick (like a countdown) must live
  inside the notch or your own window, which are unmounted when closed. Check with
  `scripts/energy-check.sh`.
- **State survives quits.** Keep it in a `JSONStore` (`Sources/NookCore/Support.swift`), save on
  change (debounce rapid changes), and save in `willTerminate()`. Nook treats SIGTERM as a normal quit.
- **Memory: under 40 MB with any page open.** Check with `PARTS=memory PAGES="plan all window:home" scripts/notch-check.sh`. Three things
  cost the most. Anything drawn on the GPU from inside the app (`Canvas`, `drawingGroup`, your own Metal, an `Image(systemName:)` whose name or
  size changes) takes forty megabytes the first time, so use shapes and `Glyph`. A system `Button` takes a hundred kilobytes, so use `Press`
  for anything there are many of. And two pages at once take twice the room, so let the old one go first.
- **Motion uses the tokens in `Motion.swift`**, never raw durations: `Motion.pop` to open,
  `Motion.exit` (faster, no bounce) to close, `Motion.press` / `PressableStyle` for presses,
  `Motion.tick` for small value changes. Check `Motion.moves` before scaling or moving anything:
  with Reduced Motion on, only fades are allowed. Don't animate a shortcut used many times a day
  (the ⌥⌘B toggle is instant unless the user opts in), but closing with Esc zooms away like Quick Look.
- **Read files off the main thread first.** The first read from Documents, Desktop, Downloads or
  iCloud Drive waits on a macOS privacy prompt. Gate it with `whenReadable` (see `BookTool`).
- **Alerts** go through `Alerts` (`Sources/Nook/App/Alerts.swift`): `Alerts.glow(color)` and
  `Alerts.card(...)`. For system notifications, put `["tool": <your id>, "id": …]` in `userInfo`
  and prefix request ids with your tool id; their buttons arrive as `perform(_:)` commands, and
  you must remove only your own pending requests.
- **Check motion frame by frame.** `FrameProbe` (in `ZoomTransition.swift`) logs every display
  frame while `defaults write app.nook.Nook debugFrames -bool YES` is set; animate through one
  `Animatable` value  so the log shows what is drawn.
  Add your case to `scripts/frame-check.sh`; one or two runs are enough.
- **Interruptible motion.** Anything can be clicked again mid-animation. Use springs (they
  retarget), never keyframes for repeatable interactions; guard deferred work with the latest
  intent or a token; let overlapping enter/exit views share a ZStack so layout doesn't jump.
- **The notch moves in Core Animation, not SwiftUI.** `NotchHost` (`Notch/NotchStage.swift`) works out a
  move once and plays it as keyframes, so nothing in the app runs per frame. Each page is its own hosting
  view, kept while the notch is in use. Two things follow. Where clicks land comes from what the app has
  drawn, not from what is animating, so anything pressable must stand on `floor`. And a page must report
  its size through `PageRoot`, or the hood won't fit it. Run `scripts/notch-check.sh` after touching either.
- **What can be arranged is arranged by hand.** `Arranging` + `.arranges()` (`Notch/Arranging.swift`) is the one drag engine:
  the strip, Home's tiles, live items and the Websites page's sites. Orders are comma-separated ids in `Pref`; the sums are in `Arrange`.
  Everything changed in `SettingsPage` is undone by `LookUndo`, so add new keys to a `Part`.
- **Tools open in the notch**, through `notch.reveal(id)` or `notch.flip(id)`. Alerts and questions are pages too (`Alerts.card`,
  `NotchController.quiet`). Never show a window of your own for them.
- **One place to type.** Typing on any page goes to `AllToolsPage`, and `Finding.find` decides the answers. New things to find go there.
  The order must never depend on what loaded first: scores come from `TypedSearch`, ties from `Finding.Kind`, and a past pick from `TypedHabits`.
- **Settings live in the window** (`SettingsWindow.swift`), each on one page. The gear shows `QuickOptions`: two to five of the same settings for
  the page you are on, using the same keys. Never a setting that is only there.
- **The strip stays short.** `Strip.usual` is what a new Nook shows. A new tool goes under Type anything, not in the strip.
- **Taking something away can be undone.** Call `notch.removed("Deleted") { put it back }`, and throw files out only in its `gone:`.
- **Connected apps** (`Connected.swift`): Flick, ClipSync and Tandem come inside Nook (`Contents/Helpers`, from `scripts/parts.txt`), so they are never installed or
  updated by hand. `Updater.parts` says which are there, and an update waits while `FlickLink.busy`. ClipSync and Tandem are one switch each (`isSwitch`), and
  turning one off puts back whatever turning it on changed. Nothing a `nook://` link can reach may be the first to turn one on.
- **Other pages keep their keyboard to themselves.** Pages stay alive while hidden, so a field that takes focus by itself must use `Types`,
  which checks `\.pageID`.
- **Beside the camera** comes from `LiveCenter` (`Notch/Live.swift`): add a `LiveKind` and its case in `make(_:)`, with the next
  moment it changes by itself. Never poll for one. Name its tool in `LiveKind.of` and its switch in `asks`, and it appears in that
  tool's settings. Dragging is `LiveHand`.
- **Settings pages** are plain `Form`s; `App/SettingsKit.swift` draws them. Use `Choose`, `ChoicePicker`, `Nudge` and `Note`, put no
  "show this tool" switch or shortcut row in them (the page above has both), and add the words people search for to `SettingsIndex`. Then run `scripts/settings-labels.py`, so each label can be found by itself.
- **The first days.** What needs a permission or a choice before it is any use is a case in `Tip` (`Notch/Tips.swift`): the welcome offers it, and one
  reminder at a time follows up, on the days `FirstDays` says. The welcome is `WelcomePage` (what Nook does) and `WelcomeSetup` (setting it up).
- **The pin** is the only thing that keeps the notch open while you use other apps (`state.pinned`). Clicking inside is `state.held`, which only
  lets the pointer go further before it closes.
- **What comes out of the top** (the pulled timer, Flick's pill) hangs from `Mouth.on(screen)`: the camera, or the island on a screen
  without one, as on every PC. Never test for a camera alone, or half the screens get nothing.
- **Haptics** go through `Haptic.tick`, for things moving under the fingers. A click already taps back, so it gets none.
- **Keys in the notch.** ← and → always change page. Give a page its own ↑, ↓ and Return with
  `.pageKeys("id", move:enter:)`; without it they scroll its list.
- **Say what it is.** Labels name the thing or the action in plain words ("Choose your city", "Turn off").
  No metaphors, no jokes, nothing that needs a second read.
- **In the notch**, `notchPage()` (`Notch/Pages/ToolPages.swift`) picks a tool's page. Build it from
  `.well()`, `HoodButton`, `LensPicker`, `WellField`, `LevelLines`, `.lettered()` and `.titled()`, in
  white only: no tints, borders or shadows, and never `glassEffect` inside the notch (glass on glass
  draws a dark rim). Colour is for meaning, such as the timer's orange.
- **Never claim more than happened.** `Chats` hands a message to another app and says so; only Messages can send for Nook, and only once
  that's turned on. New places to write go in `MessageService` (`NookCore/People.swift`) with their links and what they carry.
- **Anything that runs outside Nook is off until asked for, and off means nothing is left.** Start and end programs through `Helpers`: closing their input ends
  them, so they also go if Nook stops, and one that doesn't listen is killed. Run `scripts/off-check.sh` after touching ClipSync, Tandem or `Helpers`.
  Show other apps' pages in a window of Nook's, never in a browser.
- **Tandem** (`TandemService`) runs Tandem's own host from `TandemHost` and follows it over a pipe. The Tandem app has the same settings and address: while it is
  open Nook steps aside (`stepAside`), and takes over when it quits. Its windows are a program of their own (`Sources/TandemWindow`, `TandemWindows` in Nook),
  because a web view leaves memory and wakeups behind in whatever opened it. `PARTS=tandem scripts/notch-check.sh` runs all of it with a made-up screen.
- **The tray is the shared shelf.** `SyncHost` runs ClipSync and hears its shelf; `TrayShare` (`NookCore`) compares the two and says what to add, take
  off or bring back, so it can be asked at any time and comes out right after a restart or a day apart. Change that, with a test, rather than
  sending from a page. `PARTS=share scripts/notch-check.sh` runs it with two real ClipSyncs.
- **Flick** stays its own app: it does the work, `FlickLink` follows it over a socket it opens (`Notch.swift` in Flick), and `FlickPill` draws its
  own pill coming out of the camera (`FlickPillContent`; `FlickRow` has the others beside it, and +). It has no page in the notch: `select("flick")` brings the pill out. Flick's own pill pushed up
  into the notch turns it on and grows out of where it was let go; Nook's pulled down turns it off (`FlickDock`, which listens only for
  clicks, only while Flick is open in its own window). Nothing that a
  `nook://` link can reach may send it a request, start its microphone or allow anything, because web pages can open those links.
- **Unread counts** come from `Badges.shared.look()`, on opening something or switching apps. macOS sends no event for them, and polling isn't the answer.
- **Right-click** menus are `ToolMenus` for tools and tiles, `ClipMenu` for clips, and `SendMenu` for “Send to”. Offer `Remind.about(...)` wherever there is something to come back to.
- **Icons** are the real thing: `AppArt` for installed apps and the default browser, `Brand` for sites, SF Symbols for everything else.
- **Surfaces use `.nookSurface()` / `.nookTile()`** so every look in Settings applies to your
  tool for free.
- **Meaningful choices.** Pick the best behaviour. If neither option clearly wins and both are useful,
  you can offer both with a sensible default in Settings (`ChoicePicker`, a `Choice` enum and keys in `Pref`).
- **The CLI is part of the tool.** Every action gets a command; reads support `--json`.

## Where things are decided

- Design and reasoning: `docs/superpowers/specs/2026-12-03-nook-design.md`
- Why native Swift and not Rust/Tauri/Electron: spec §1 (idle cost, translucency, haptics, size).
