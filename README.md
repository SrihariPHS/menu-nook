# Nook

[**Download Nook for Mac**](https://github.com/SrihariPHS/menu-nook/releases/download/beta-3/Nook-Mac.zip) · macOS 26 or later · or `curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash`

Extract the ZIP, quit the previous copy and move Nook.app to Applications. This build is locally signed and not notarized. macOS may block it. For the optional Flick integration, enable Flick in Nook and approve the connection in Flick.

## Native Windows build in development

The [native Windows app](WindowsNative) opens to Home, following the Mac layout. The date sits beside Timer, Book, Plan and Clipboard. The top strip opens tools, the gear changes shape and position, and the pin keeps Nook open. Start typing to search. Press Esc to go back.

These changes are in the native source. The downloadable Beta 3 below is the earlier Python app.

## Windows Beta 3

[**Download Nook for Windows x64 (.exe)**](https://github.com/SrihariPHS/menu-nook/releases/download/beta-3/Nook-Setup-x64.exe) · [Portable ZIP](https://github.com/SrihariPHS/menu-nook/releases/download/beta-3/Nook-Windows.zip) · [Guide](Windows/README.md)

Or paste this into PowerShell: `irm https://raw.githubusercontent.com/SrihariPHS/menu-nook/beta-3/Windows/install.ps1 | iex`

1. Run the installer and choose **Finish**. It installs for your account, adds Nook to Start and opens when you sign in. Python is included.
2. Click the island at the top of your screen, or press **Ctrl+Alt+Space** anywhere, and type: **25m tea**, **17*23**, a few letters of an app, or a to-do. Esc folds it.
3. Optional: install [Flick for Windows](https://github.com/SrihariPHS/Flick/releases) to send drafts to Flick for review.

This unsigned beta has a subset of the Mac's tools and hasn't been tried on a physical Windows PC yet. Nook works without Flick.


> [!IMPORTANT]
> **Nook is a portfolio project.** I built it to show how I design and engineer a native Mac app
> from start to finish: product idea, interaction design, motion, performance, testing and
> releases. It's a real app that I use every day, and you're welcome to install it. It is not a
> commercial product, though: it comes with no warranty or support promises, and features change
> as I experiment.

## What this project shows

- **Native macOS engineering.** Swift 6 with strict concurrency checking, AppKit and SwiftUI
  working together, Liquid Glass, global hotkeys, notifications,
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
- **On-device AI.** Apple's on-device model coaches spoken answers and picks quotes from your books.
  These features run locally. Web windows connect to the sites you open. ClipSync, Tandem and MiniCast use the network when you start a session, and Flick sends what you ask to your own Codex or Claude account.

## What it is

Nook lives behind the camera. Point at it and it opens; move away and it closes. Displays without
a notch get a small floating island instead.

<p align="center"><img src="docs/images/home.jpg" width="760" alt="Nook open on Home, with the weather, a timer dial, a book, the next to-do and the clipboard"></p>

- **Type anything.** As soon as it opens you can type, and it shows what it will do before you press Return:
  - a name opens an app, a website or one of Nook's tools: `whatsapp`, `calendar`, `stats`
  - a time starts a timer: `25m tea`, `1h30`, `3:30pm call`
  - a day or a time makes a reminder: `call mum tomorrow 4pm`
  - a sum gives the answer: `20% of 85`
  - anything else can be kept as a to-do or looked up on the web
  - the same letters always give the same answer, and what you picked last time comes first. That is
    kept on this Mac.
- **The strip** underneath holds the few tools you use every day. The rest are one word away, or under
  **Type anything**, by what they are for.
- **The gear** has the few settings people change for the page you are on: its shortcut, what shows beside the
  camera, which music app. **All settings** goes to the rest of them, in one window.
- **Undo** (⌘Z) brings back a clip, a timer, a person, a book or a to-do you took away, until Nook closes.

<p align="center">
  <img src="docs/images/typing.jpg" width="49%" alt="Typing cal finds Calculator, Calendar and Plan">
  <img src="docs/images/gear.jpg" width="40%" alt="Music's own settings, in the notch">
</p>

- **Timer**: turn the dial, pull down from the camera, or type it. Repeating and daily timers too.
- **Book**: a Quick Look–style PDF reader that keeps your place and tells you how long is left.
  Reading a few? Keep up to six on your shelf and put them in your order in Settings.
- **Plan**: quick to-dos and notes with reminders. A to-do's Start runs a timer named after it.
  Optional, off until you turn it on: to-dos sync both ways with a “Nook” list in Apple
  Reminders (so they're on your phone), timed ones go on a “Nook” calendar, and Plan can show
  what's left of today's calendar.
  - To-dos and notes are side by side. What is late or due today, and your calendar, come first; finished ones are behind one button.
  - **Remind me about this** keeps a page, file, message or anything you copied with a time, or with
    “when I'm next in Safari”, and opens it again from the to-do. Type `remind me about this tomorrow 4pm`,
    give it a shortcut, or right-click. With Accessibility allowed Nook takes the page or file itself; without it, the app.
- **Study** is a way to use Timer: choose how long to focus, how many rounds and the break, and say what
  you're studying. `study chemistry 25/5x4` works too. Quotes and speaking questions wait while you focus.
- **Speak**: now and then, a big open question to answer out loud. An on-device coach polishes
  your answer in a calm, sure voice.
- **Quotes**: a quiet line on a schedule (every minute to every few hours), drawn from timeless
  classics, the books you're reading and lines you keep. Kept lines go to Plan as notes to remember.
- **Menu bar icons** (off) hides other apps' icons until you want them. Moving icons and opening another app's
  menu need macOS Accessibility access.
- **The notch** is where everything lives. Click the camera (or hover, if you prefer) and it pours
  open: black at the camera, melting into clear glass.
  - **Home** shows the weather and date, a timer dial, the book you're in, your next to-do and your
    clipboard. Scroll through the clipboard and stop on a clip to copy it. Turn the dial by dragging or with two fingers; pull down from it to take a timer
    away in your hand.
  - **⌘1–9** goes to a place in the strip (hold ⌘ to see the numbers), two fingers
    sideways or **←** and **→** move along, **↑** and **↓** move within a page, Return acts and Esc goes back.
  - **Drag files, videos or links to the camera** to play them in their own window, park them in the tray or AirDrop them.
  - **While it's closed**, timers, a video, what's playing, the battery when you plug in, a to-do
    that's nearly due and words you're remembering drip out beside the camera. Show them as dots, as
    pills or as part of the notch, to the right, to the left or below. Point at one for the rest of it
    and a button. Drag one along the row, to the other side, or away to hide it (and Undo). Each tool's
    settings have its switch. Choose one timer, all of them, or only the ones you pick.
  - Arrange Home and the strip by dragging, in Settings. Drag a lower corner of the notch to resize it.
  - **Weather** shows now, the hours ahead and the next seven days. Click a day, or press ↑ and ↓, for its
    hours and details. It comes from Open-Meteo and is off until you choose a city. It's fetched when you open
    the notch, never in the background.
- **Videos** plays YouTube, video links and local media. Paste with ⌘V, choose Open file or
  pick a video on YouTube. Drag the picture to move it. Click or press Space to play or pause.
  J and L jump ten seconds, arrow keys jump five seconds and M toggles mute. Drag the timeline
  to preview a time, then release to seek. Open **…** for speed, captions, window options and
  the full page. Use ⌘L to change links.
  - With Nook open, press **⌘V** to play a copied link. Text fields keep their normal paste behaviour.
  - Drop a link or movie onto the camera or island. With files you choose: play it, Tray or
    AirDrop. The tray keeps references across restarts. Delete removes one and **⌘Z** brings it back;
    the original files never change.
  - As you move a video or page, a corner preview shows where it will land. Hold **⌥ Option**
    to place it freely or **⌘ Command** to snap even with automatic snapping off. Option
    wins if both are held. **Esc** cancels. You can also pick **Move to Corner** under **…**.
  - Open an SRT or VTT file for a local video. Settings → Videos places captions over the picture,
    below it or in a separate window. Web captions and playback depend on the site.
  - Hidden windows pause media by default. URLs and window positions are saved locally. Change
    restoration in Settings → Videos.
  - On a page, Attach opens the file picker, downloads go to Downloads, and calls ask before using the camera or microphone.
- **Websites** opens Instagram, WhatsApp, YouTube, X, Pinterest, TikTok, Reddit, Threads, Facebook,
  Messenger, Telegram, Discord, LinkedIn, Snapchat or any page you add in its own small window. Press
  Edit to add, remove and drag them into order. **⌥↑** opens the first. Each site
  remembers its own frame. Drag the header to move it, click the down arrow to scroll and use
  **…** for speed or phone layout. A click, keystroke or manual scroll takes over.
  - To sign in inside Nook, right-click X and choose **Sign in to X** and use the email, username or phone option on X.
    For Google, choose **Use browser**. Browser sessions stay separate from Nook. The Google popup cannot replace your timeline.
  - Give any tool a shortcut with the gear on its page, or in Settings → Shortcuts. A shortcut in use is flagged.
  - Use Settings → Websites to exclude words, phrases, @accounts or reposts on X. Toggle the
    filter from the page menu. Filtering changes the local display and depends on X’s page layout.
- **Inbox** is for writing to people. Add someone once, with the app you use for them, then click them and type.
  What you typed stays until you send it, even if Nook quits. Add files with the paperclip or from a right-click.
  - What happens next depends on the app, and the button always says which:

    | | Opens the right chat | Your words | Files | Unread |
    |---|---|---|---|---|
    | Messages | yes | ready to send, or sent from Nook if you turn that on | yes | yes |
    | WhatsApp, Telegram, Teams | yes | put in the box, you press Send | copied, to paste | yes, while the app is open |
    | Instagram, Messenger | yes | copied, to paste | copied, to paste | from when you last looked |
    | Email | yes, in your mail app or Gmail | ready to send | through Apple Mail | Apple Mail |
    | Discord, Slack and others | from the chat's own link | copied, to paste | copied, to paste | yes, while the app is open |

    Only Messages lets another app read or send. Nook never says “sent” when it only opened something.
  - Unread counts are the numbers on the apps' Dock icons, read when you open the notch. No website is kept open for them.
  - **Show my newest conversations** (off) lists them from Messages, with quick replies. macOS asks for Full Disk Access.
  - **Mail** shows the eight newest headers from Apple Mail, or the eight newest unread ones, when you choose
    Check Mail. Going live looks for live announcements among 40 recent subjects. No message bodies are requested,
    and the list is forgotten after ten minutes. Gmail accounts set up in Mail work here too.
- **Clipboard** keeps what you copy, to search and copy again. Pictures are found by the words in them, read on this Mac.
  ⌘-click several to copy them together, copy as UPPER CASE, lower case or on one line, show only one app's, copy words or a
  colour from anywhere on the screen, and paste the last nine with ⌃⌘1 to ⌃⌘9 if you turn that on.
- **Right-click** anything: a tile, a tool in the strip, a clip, a file, a message, a page. In other apps, select words or files,
  right-click and look under **Services** for Remind Me About This, Add to Plan, Send to Someone and Keep in Nook's Tray.
- **Awake** keeps the Mac awake for a chosen duration, until a time, or while a rule matches.
  The panel shows the active reason, end time and any low-battery limit.
  Closed-lid operation is optional. Review the system-wide permission in Settings → Awake before
  setting it up. Regular sessions work without installing the closed-lid helper.
- **Music** shows what is playing in Music or Spotify, with the volume. Use the gear to show only one of them.
- **ClipSync** shares what you copy, and the files in your tray, with your phone and other computers. Connect it under Connected apps.
  - **The same tray everywhere.** Open the tray, press **Share with your devices** and turn it on. A file you put in is on your other
    computers and your phone's page too, and what they add appears in yours. Taking one out takes it out everywhere, ⌘Z
    brings it back, and the original never moves. Files go straight between your devices, as large as you like. Folders stay where they are.
  - **At home and away.** On the same network there is nothing to set up. With [Tailscale](https://tailscale.com) on both, it works from
    anywhere: Nook finds a computer that is showing a code on either, and the phone's code has an **Anywhere** choice.
  - **A phone** needs nothing installed. Scan the code with its camera and a page opens with the newest copy on it, and
    sends back what you paste there. It shows the shared tray as well: save a file, or add a photo. Phone and Mac have to be on the same
    network or the same Tailscale, and a phone only lets a page use its clipboard when you tap.
  - Macs, Windows and Linux computers join with a one-time code. Copies are encrypted, and ones marked as private
    by password managers are never sent.
  - Sharing copies turns itself off after 4 hours without one; with the tray shared it stays on, so files can arrive. Two Macs running Nook can also pair directly.
- **Tandem** shows your phone or another computer in its own Nook window, with no browser. It is off, and uses no battery,
  until you turn it on or choose a device. It turns itself off after 5 minutes without a screen open; choose 15 minutes, 1 hour, 4 hours
  or never in its settings. **Add a device** sets up another one. Needs the separate Tandem app.
  If Tandem starts when you log in, **Only when I need it** changes that.
- **Flick** controls this Mac by talking or typing. Connect it under **Connected apps** and its pill comes out of the notch
  when you call it or it has something to say: ask, talk, attach a file, see what it's doing, stop it. It is only as big as
  what it has to say, and goes back in when it's done. Press + for another Flick beside it, and each keeps its own words and its
  own work. Choose below the camera or to its left. Return never answers its
  questions. Turn it off and Flick goes back to its own
  window. It comes inside Nook on Apple silicon Macs, so there is nothing else to install. If you already have
  [Flick](https://github.com/SrihariPHS/Flick) by itself, Nook uses it while it is open, or press **Use the one in Nook**.
- The older MiniCast viewer (view only, for a MiniCast Host on another Mac) is at the bottom of Tandem's settings.
  - The standalone app controls remain available in Settings. The CLI status commands below
    report those companion processes, independently of pairing or viewing inside Nook.
- **Clean** locks the keyboard for a minute so you can wipe it. The trackpad still works.
- **Mirror** (off until you turn it on): a camera preview that grows out of its tile, to check how you
  look. Shows you as others see you on a call (or flipped, in Settings). The small save button keeps a
  photo; drag the photo, or the mirror itself, anywhere to drop one there.

**Connected apps.** Flick, ClipSync and Tandem each work by themselves. Flick and ClipSync come inside Nook, so there is nothing
to install: one download, one version, one update. They do nothing until you connect them. An update waits if Flick is
in the middle of something, and opens it again afterwards. If Nook finds one you installed yourself it asks once whether to connect it. Disconnecting
leaves the app as it was.

Settings (⌘,) is one window with a sidebar and a search. Every setting is there.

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

**⌥⌘N** opens Nook ready to type. Any tool can have a shortcut of its own: press the gear on its page.
A shortcut another app already uses is flagged.

## Control it from the terminal

The app includes a CLI for scripts and coding assistants.

```bash
nook timer 25m tea
nook book open ~/Books/novel.pdf
nook plan add call mum tomorrow 4pm
nook wisdom now
nook notch
nook notch tray                 # also home, sky, look, media, task, note or any tool
nook say 25m tea                # anything you could type in the notch
nook weather set Sydney
nook weather list               # the week ahead; --json for everything
nook notch close
nook tray add ~/Downloads/ticket.pdf  # also list --json, remove ticket, clear
nook tray share                 # the switch and your devices; share off stops it
nook feeds instagram            # or whatsapp, youtube, x, pinterest, tiktok, reddit…
nook live timers all            # what shows by the camera; also list, show, hide, shape, side, dial, morph
nook live side left video       # just the one; or "side left" for all of them
nook notch settings             # settings for the page you are on; nook settings opens the window
nook inbox write mum on my way  # gets it ready; nothing is sent until you send it
nook inbox unread               # counts from the apps that are open
nook plan about tomorrow 4pm    # remind me about what's in front of me
nook plan today
nook timer study chemistry 25/5x4
nook clipboard text             # copy words from the screen; also colour, search <words>
nook float video ~/Movies/talk.mp4
nook float subtitles ~/Movies/talk.srt
nook float list --json
nook float corner top-right 1  # top-left, top-right, bottom-left or bottom-right
nook awake status --json
nook clipboard sync --json    # reports ClipSync status without reading clipboard history
nook clipboard sync on        # connect to the computer Nook is paired with; also off
nook tandem on                # also off, status --json, devices --json, add, app
nook tandem open "Pixel"      # that phone or computer in its own window
nook tandem unused 1h         # turn off after this long without use; 5m, never
nook flick on                 # show Flick in the notch; off, status --json, stop, quit, unused 1h
nook flick ask open my downloads  # fills Flick's box; you press Return
nook version --json           # Nook, and the Flick and ClipSync inside it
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
scripts/frame-check.sh      # frame-by-frame motion check (notch, cards, reader zoom)
scripts/energy-check.sh 30  # idle CPU and wakeups
```
