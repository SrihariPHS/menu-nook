# Nook

[**Download Nook Beta 2 for Mac**](https://github.com/SrihariPHS/menu-nook/releases/download/beta-2/Nook-Mac-arm64.zip) · Apple silicon, macOS 26 or later

Extract the ZIP, quit the previous copy and move Nook.app to Applications. This build is locally signed and not notarized. macOS may block it. For the optional Flick integration, enable Flick in Nook and approve the connection in Flick.

## Windows Beta 2

[**Download Nook for Windows x64 (.exe)**](https://github.com/SrihariPHS/menu-nook/releases/download/beta-2/Nook-Setup-x64.exe) · [Portable ZIP](https://github.com/SrihariPHS/menu-nook/releases/download/beta-2/Nook-Windows.zip) · [Guide](Windows/README.md)

1. Run the installer and choose **Finish**. It installs for your account and adds Nook to Start. Python is included.
2. Click the island at the top of your screen. Type **5m** and press Enter to start a timer. Escape folds the island.
3. Optional — install [Flick Beta 2](https://github.com/SrihariPHS/Flick/releases/tag/beta-2) to send drafts to Flick for review.

This unsigned beta includes a subset of Mac features and has not been tested on a physical Windows PC. Nook works independently of Flick.

## Mac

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
  These features run locally. Web windows connect to the sites you open. ClipSync and MiniCast use the network when you start a session.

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
- **Apps** stays hidden until you add shortcuts or enable it in Settings → Apps. Your saved
  app list is preserved when you hide the folder. With the Apps tile enabled,
  click it and your apps spring out of it as tiles, like an iOS folder. Or give an app its own
  tile, with its own icon, a translucent one, a symbol from the library, or your own SVG or PNG.
- **Menu Bar** groups icons into shown, hidden and always hidden sections. Settings → Menu Bar
  controls whether opening the folder reveals icons, how long to hover and when to hide them
  again. Moving icons and opening another app’s menu require macOS Accessibility access.
- **Notch & Island** opens a single row of shortcuts when you hover over the camera
  or island. Move away to dismiss it. Click the camera or island for keyboard control.
  - **Tools** expands the row into the directory, with Today, Media and Tray along
    the bottom. Right-click a tool there to add it to Home or move it to another slot.
  - Right-click the camera area to open **Settings → Notch & Island**. Choose Instant,
    Quick or Deliberate hover, switch to click only, or hide Nook’s menu bar icon.
    Right-click **Tools** or the island for Settings, the full folder and Quit.
    With Quick Actions focused, **⌘,** opens Notch & Island settings.
    If you use the Menu Bar organizer, Option-click the camera or island to reveal
    all icons. Option-click again to tuck them away.
    If there’s no camera target or permanent island, Nook restores the icon.
  - By default clicking the menu bar icon opens Quick Actions and Shift-click opens
    the full folder. Swap these in Settings → Menu Bar. Saved choices still apply.
  - On a Mac with a camera cutout, the countdown or playback control sits in the menu
    bar beside the camera. macOS chooses the slot. Click the ring or time to expand or click
    the play/pause symbol to control playback or the timer. Option-click also toggles it.
  - Displays without a notch use a floating island. In **Settings → Notch & Island**,
    choose to show it during activity, always or never. You can also choose a floating
    island on a notched display. Titles stay private by default.
  - Pin **Today**, **Media**, **Tray**, **New task** or **New note** under
    **Settings → Notch & Island → Home shortcuts**. You can also right-click a result
    in All Tools and choose **Add to Home**. Type “task” or “note” and press Return
    to start writing. Switch between Task and Note to keep separate drafts until you quit.
    In **Today**, click **Start** to time the next task or the circle to mark it done.
  - Use **⌘1–5** to switch between Home, Today, Media, Tray and All Tools. Use the
    arrow keys and Return to choose a tool, and Escape to go back from its detail panel.
  - Start typing on Home or All Tools, or use **⌘F**, to find a tool. Try “phone”,
    “mail” or “YouTube”. Use ↑ and ↓ to choose a result, Return to open it and Esc to
    clear the search. Search stays on this Mac.
  - Click **Timer** for 5, 15 and 25 minute presets, type a duration such as `3m` or an
    end time such as `3:30pm`, or pull down on Timer. Open **Float** or press ⌘L to
    enter a link or a YouTube search. Drop a link or movie to open it directly.
  - When using a shortcut, move between tools with ← and → and press Return to open.
    Escape goes back or closes the panel. Hover leaves typing focus in the current app.
  - If both a timer and video are active, switch between them using the player or timer
    symbol. Skip 10 seconds or drag the playback timeline to seek. Home shrinks back
    to one row when there’s no active timer or video.
- **Float** plays YouTube, video links and local media. Paste with ⌘V, choose Open file or
  pick a video on YouTube. Drag the picture to move it. Click or press Space to play or pause.
  J and L jump ten seconds, arrow keys jump five seconds and M toggles mute. Drag the timeline
  to preview a time, then release to seek. Open **…** for speed, captions, window options and
  the full page. Use ⌘L to change links.
  - Click Nook, then press **⌘V** to open a copied link. This works in Quick Actions
    and the folder. Text fields keep their normal paste behaviour.
  - Drop a link or movie onto the camera cutout, island or Nook icon. Timer gestures,
    window moves, mixed file selections and ordinary documents leave Float closed.
    Choose **Float File…** to preview a document or open local media. To collect files,
    open **Tray** before dragging them in. The tray keeps references until you quit.
    Use the arrows or the file count to switch files. Delete removes a reference.
    **⌘Z** undoes the last removal or clear without changing the original files.
  - As you move a video or page, a corner preview shows where it will land. Hold **⌥ Option**
    to place it freely or **⌘ Command** to snap even with automatic snapping off. Option
    wins if both are held. **Esc** cancels. You can also pick **Move to Corner** under **…**.
  - Open an SRT or VTT file for a local video. Settings → Float places captions over the picture,
    below it or in a separate window. Web captions and playback depend on the site.
  - Hidden windows pause media by default. URLs and window positions are saved locally. Change
    restoration in Settings → Float.
- **X** opens directly with one click or **⌥↑**. Option-click for Pinterest or choose
  Pinterest as the default in Settings → X. Right-click the tile to manage both. Each site
  remembers its own frame. Drag the header to move it, click the down arrow to scroll and use
  **…** for speed or phone layout. A click, keystroke or manual scroll takes over.
  - To sign in inside Nook, choose **Settings → X → Sign in to X** and use the email, username or phone option on X.
    For Google, choose **Use browser**. Browser sessions stay separate from Nook. The Google popup cannot replace your timeline.
  - In Settings → X, change the shortcut for your preferred feed. Settings → Shortcuts offers one-click
    suggestions for Inbox and Float too. A shortcut in use is flagged.
  - Use Settings → X to exclude words, phrases, @accounts or reposts on X. Toggle the
    filter from the page menu. Filtering changes the local display and depends on X’s page layout.
- **Inbox** reads up to eight recent Apple Mail headers when you choose Check Mail. Select
  Stream alerts to look for English live announcements among up to 40 recent subjects instead.
  This needs Automation permission. No message bodies are requested. Previews clear on close.
  Gmail accounts configured in Mail work here too. Web shortcuts open Gmail, X notifications,
  YouTube subscriptions and Twitch live. Sign-in may require your browser.
- **Awake** keeps the Mac awake for a chosen duration, until a time, or while a rule matches.
  The panel shows the active reason, end time and any low-battery limit.
  Closed-lid operation is optional. Review the system-wide permission in Settings → Awake before
  setting it up. Regular sessions work without installing the closed-lid helper.
- **Clipboard → ClipSync** pairs two Macs. With clipboard history enabled, choose Create code
  in Nook on one Mac and Join on the other. Nook uses the code to encrypt the connection.
  While paired, new text and image copies overwrite the other clipboard and can enter its local
  history. Existing history, files and copies marked as concealed or transient stay out of sync.
  Disconnect when finished. Sharing stops at screen sleep or quit.
  - Original ClipSync compatibility mode is unencrypted. Use it only on a trusted private network.
- **Settings → MiniCast** opens a view-only H.264 stream from a MiniCast Host on another Mac.
  Enter the host’s private IPv4 address and token. Use a trusted network or an encrypted tunnel.
  The original protocol sends video and the token in cleartext. Close the viewer to disconnect.
  Choose **Open Tandem** to set up phone or Mac sharing. **All Devices in Browser**
  opens the local Tandem home. Choose **Add a device → Phone** there for a phone remote.
  Enable Show MiniCast in the folder for a shortcut. The separate host app controls screen sharing.
  - The standalone app controls remain available in Settings. The CLI status commands below
    report those companion processes, independently of pairing or viewing inside Nook.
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

## Keyboard setup

Use the arrow keys to highlight folder tiles and Return or Space to open one.
Settings → General → Quick setup links to Book, Float, X & Pinterest and Shortcuts. In Book, choose a PDF
and click **Try shortcut** to preview the keyboard animation. The same shortcut opens and
closes the reader. Nook preserves an existing custom shortcut and respects Reduce Motion.

## Control it from the terminal

The app includes a CLI for scripts and coding assistants.

```bash
nook timer 25m tea
nook book open ~/Books/novel.pdf
nook plan add call mum tomorrow 4pm
nook wisdom now
nook notch
nook notch tray                 # also today, media, task or note
nook notch close
nook feeds x
nook feeds pinterest
nook inbox open
nook float video ~/Movies/talk.mp4
nook float subtitles ~/Movies/talk.srt
nook float list --json
nook float corner top-right 1  # top-left, top-right, bottom-left or bottom-right
nook awake status --json
nook clipboard sync --json    # reports ClipSync status without reading clipboard history
nook minicast status --json
nook minicast tandem-status --json
nook minicast open-tandem
nook minicast devices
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
scripts/float-check.sh      # offline windows, media, sample mail and loopback transfers, needs ffmpeg and a desktop
scripts/frame-check.sh      # frame-by-frame motion check (folder, panels, app folders, cards, reader zoom)
scripts/energy-check.sh 30  # idle CPU and wakeups
```
