# Changelog

Install or update: `curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash`

## Next

- A link in a web page can no longer have your last copy pasted. With Clipboard set to paste, it could be typed into whatever was in front.
- A picture you keep in the tray, or have a reminder about, stays when the clipboard history lets go of it.
- If Nook's own list of what is in the tray is lost, the shared files come back from your other devices instead of being taken off them.
- A daily timer rings once, even when another timer rings a moment before it.

## 2.1.0 · 2026-12-26

Flick, ClipSync and Tandem are part of Nook on a Mac now: one download, one version, one update. (On Windows, Flick and ClipSync.)

- On a Mac, Tandem is built in. Turn it on and your other computers and Android phones open in windows of Nook's, to see and use, and they can use this Mac if you say yes. There is nothing else to install here; the other device needs Tandem, or Nook on another Mac, and both need Tailscale.
- Off means off. With ClipSync and Tandem off, no program of theirs is running and no port is open, and Nook wakes no more often than if you had never turned them on. That is measured, after using them in many different ways, by a check that fails if anything is left behind.
- ClipSync and Tandem are one switch each, in Settings and on their pages. Turning one off puts back what turning it on changed.
- While someone sees this Mac's screen through Tandem, their name is beside the camera with a button to disconnect them. A new device that asks to come in shows a card.
- If you have the Tandem app too, they share devices and settings, and never get in each other's way.
- Nook keeps up when it holds a lot. With 500 to-dos, Plan opens in about a fifth of the time and takes far less memory. Typing and searching the clipboard answer sooner with long lists and long copies.
- A large picture copied on another device no longer freezes Nook while it arrives.
- On Windows, a copy is kept even if another program is using the clipboard at that moment.
- Flick comes inside Nook on Apple silicon Macs. Connect it in Settings and it opens; there is nothing else to install, and it is updated when Nook is. An update waits while Flick is working and opens it again afterwards. If you have Flick by itself, it keeps working, or press "Use the one in Nook".
- Flick in the notch looks and works like Flick's own pill: the same rows, controls and approvals, steps as they happen, and + for another Flick beside it. Each keeps its own words and its own work, and a mark shows when one is done or needs you.
- The same tray on all your devices. Open the tray, press "Share with your devices" and turn it on: a file you put in is on your other computers and on your phone's page, and theirs appear in yours, with who they came from. Take one out and it goes everywhere; undo brings it back. Files go straight between your devices, encrypted, up to 1 GB each.
- ClipSync works away from home over Tailscale. Nook finds the computer that is showing a code, on your network or on Tailscale, and the phone's code has an "Anywhere" choice.
- Joining another computer keeps what you were paired with until the new one has said yes, so a wrong code costs nothing.
- `nook tray` lists, adds and takes out files, and `nook version --json` says which Flick and ClipSync are inside.
- Opening Flick opens it in the notch when Nook is showing it, and starts Nook if it's closed. There is only ever one pill, and without Nook, Flick opens as it always has.
- Nook for Windows comes with Flick and ClipSync too, and Flick there now works in Nook as on a Mac, several at once included. It never did before: Nook couldn't see that Flick was open.
- Nook for Windows no longer stops when something is pulled out of it, and closing the notch in the middle of a drag no longer ends the drag.
- On Windows, the space around the open notch no longer blocks clicks on what is behind it, and a file taken out of the tray can be put down there.
- Nook for Windows no longer stands still while a program's icon loads, and speaks its announcements only when a screen reader is on.
- Nook for Windows updates itself with the Mac's, and is in Installed apps, where it can be taken off.
- The gooey pull works on every screen, and on Windows. Pull a timer down and the drop hangs from the island, whichever shape it is, stretches and lets go, as it does from a camera. Without a camera there was only a thin line. Taken off the dial, it is a drop of the timer's orange, on a Mac too, instead of a blue line. You can pull the closed island down as well.
- Flick's pill comes out of the island on a screen without a camera, and settles below it.
- What you copy on one computer is on your others even if they were asleep: the last ten copies of the day arrive when they wake, in the order they were made, and the newest is ready to paste.
- ClipSync keeps going while Nook is open. It used to stop for good after four hours without a copy, and nothing said so. It starts again by itself if it stops, and you can still have it rest under Settings.
- The Clipboard page says when no other computer is connected and connects one from there. A computer showing a code is offered to your others by name.
- Settings says "Not finished" or "No device yet" for an app that isn't set up, instead of "Connected", and brings Flick's own setup to the front when it still needs you.
- Speaking questions and quotes through the day are off until you turn them on. If you never touched those settings, they stop with this update: turn them on again on the Speak and Quotes pages. If you had chosen them yourself, they carry on.
- `nook speak now` and `nook wisdom open` switch the tool on when it is off. On a new Nook they did nothing.
- Searching Settings puts a setting with that name before pages that only mention it.
- Return takes the best answer when the pointer happens to be lying where another one turns up, on Type anything and on the Clipboard page. It could search the web instead of opening the tool you typed.
- Text copied straight after a picture stays the newest, in the list and on your other devices. The picture used to end up on top.
- Nook no longer crashes when the clipboard is hidden while ClipSync is still sharing it.
- After an update, Nook makes sure it has really opened again.

## 2.0.0 · 2026-12-20

A rebuilt Nook. It opens from the camera, or from a Dynamic Island on a Mac without a notch, and you can type into it at once: an app, a timer, a to-do, a sum, a tool. There's also Nook for Windows (beta) at github.com/SrihariPHS/menu-nook/releases.

- On a Mac without a notch, the island now sits in the menu bar like a Dynamic Island. Choose its shape: a dip where the top edge bends down a little, a pill, or a small camera dot. It grows to show a timer or what's playing, and Nook opens out of it. Black at the top easing into clear glass, with no glow, rim or shadow (`nook live island dip|pill|dot`).
- Esc closes the notch straight away, even when it opened just by pointing at it and another app has the keyboard, and even for a quote that stays up. Two fingers up closes it, now on by default.
- Going to a smaller page no longer closes the notch from under a pointer that hasn't moved.
- AirDrop asks macOS for access to the folder first, and says what it couldn't send instead of beeping.
- Inbox opens on Mail, your newest emails first; writing to people is the second tab.
- The weather sky no longer leaves a bare strip down its left edge.
- Push Flick’s own pill up into the notch and it moves into Nook, growing out of where you let go. Pull it down out of the notch and Flick goes back to its own window. Flick in the notch now takes Flick’s own light look.
- Search forgives slips: a missing or swapped letter ("timre", "clipbaord"), endings ("timers") and letters in order ("clpbrd"). Settings search finds each setting by its own label and says which page it is on. Good guesses come first, and a sentence still becomes a to-do.
- Nook hands memory back to macOS as soon as it lets go of a page, and the island's timer changes once a minute unless you chose seconds.
- A much longer welcome that shows each tool working: getting around, timers, to-dos and undo, notes that help you remember, the clipboard, what shows beside the camera, dropping files, and every other tool with a switch to turn it on.
- An opened note says plainly what Help me remember does: when the note comes back, and the days after that. Fewer buttons on an opened note or to-do, and none of them break across lines.
- Closing the book reader no longer hands the keyboard to the notch or a floating video: it stays with the app you were in.
- Starting a timer brings it into view, lights it for a moment and says when it ends.
- The weather's moving sky no longer jumps or shows an edge when you press Details, and a sky that is no longer needed stops being drawn.
- The menu bar folder is gone. Everything opens from the notch, or the floating island on other screens.
- Type as soon as Nook opens, like a launcher: an app, a website, a tool, a timer, a reminder or a sum. It shows what it will do first, the best answer is at the top, and it remembers what you pick.
- A short strip: Timer, Plan, Clipboard, Book and Music, with names. Everything else is under “Type anything”, by what it's for. Change the strip in Settings.
- The gear opens the settings for the page you're on, right there: its shortcut, what shows beside the camera, and the few things people change. “All settings” has the rest, in one window with a sidebar.
- Music shows the real app's icon, has the volume, and can be only Spotify or only Music.
- Point at what shows beside the camera and that opens: a question, a timer, files waiting. Each side is only as wide as what is in it, so words aren't cut off.
- Join a call from your calendar: beside the camera, in Plan, or type “join”.
- Choose where sound plays, on the Music page or by typing the name of your speakers or headphones.
- Undo, or ⌘Z, brings back a clip, a timer, a person, a book or finished to-dos you took away.
- Connected apps: Flick, ClipSync and Tandem still work by themselves. Nook can install Flick and ClipSync, or ask once to connect one you already have.
- Copy between your Mac and your phone on the same network with ClipSync. Scan a code; there's nothing to install on the phone, and ClipSync now comes inside Nook, so there's nothing to install or update on the Mac either.
- A new welcome. It shows each thing working, with the shortcut that opens it, and what Nook is really using on your Mac. Then you set it up: your tools, a Home you can arrange by hand, shortcuts, your city, mail, calendar and the apps it works with.
- When macOS wants you to allow something, Nook opens the right list and gives you its icon to drag in.
- Drag a tool along the strip to put it where you want it. Book before Clipboard, say.
- A timer pulled from the camera hangs from it and leans after your hand. Pull too far and it snaps, and whatever was open goes away while you pull.
- A setting you can't change says why, in red.
- For the first few days Nook reminds you, one at a time, about things you haven't set up. Turn it off from the reminder, in Settings or with `nook tips off`.
- Plan is one page: to-dos on the left, notes on the right, and you can type either at once. Finished to-dos are out of the way, the quote is gone, and today's calendar is in the same list.
- Weather is easier to read: now on the left, what to expect in a sentence, the hours ahead, and a row for each day.
- All your running timers are on Home and the Timer page, each with pause and stop.
- The notch closes in one smooth movement into the camera. Choose how far the pointer goes before it closes, and how long it waits.
- The pin keeps Nook open while you use other apps. Clicking inside no longer turns it on by itself.
- Choosing which menu bar icons are shown or hidden works on macOS 27, and starts with everything shown. Press the eye on an icon in the Menu bar page to hide it; a small arrow stays in the menu bar to bring hidden icons back. Hidden icons stay listed, stay hidden when their app restarts, and an app that opens while icons are hidden keeps its icon in view.
- Play Spotify or Music without opening its window, from Home or the Music page. If Nook opened it, it quits again once it has been paused for a while.
- Copying words or a colour from the screen gets out of the way of macOS's permission question, and offers to open Nook again once you've allowed it.
- Nook uses far less memory: about 12 MB when it starts, under 40 MB with any page or Settings open, and half the processor time when you swipe. A PDF takes more while it is open and gives it back when you close it.
- One thing gives way to the next cleanly, without both sets of words showing at once.
- The first click always counts, lists included, whatever app is in front.
- Quick View is now called Websites, Float is Videos, and Wisdom is Quotes. Old names still find them.
- Websites such as WhatsApp no longer bring up a keychain password box.
- Clicking a finished timer's notification goes to the to-do it was for.
- Flick comes out of the notch as its own small pill, below the camera or to its left: what it's doing, what it heard, its answer, and a line to type on. Off until you turn it on, and Flick looks the way it always has when you turn it off.
- Tandem is built in. Your phone and other computers open in their own Nook windows instead of a browser. It uses no battery until you turn it on or choose a device, and turns itself off after 5 minutes unused.
- ClipSync 2: share copies with Macs, Windows and Linux through one computer, encrypted. Sharing turns itself off after 4 hours without a copy.
- Write to people from Inbox. Add someone once with the app you use for them, then click and type. Nook keeps what you typed until you send it, and opens the right chat in Messages, WhatsApp, Telegram, Teams, Instagram, Messenger or your email.
- Unread counts for your chat apps, and your newest Messages with quick replies if you turn that on.
- “Remind me about this” for the page, file, message or clip in front of you, at a time or when you're next in that app. The to-do takes you back to it.
- Study, in Timer: rounds of focus with breaks, and how long you studied today. Quotes and questions wait while you focus.
- Clipboard finds pictures by the words in them, copies several together or in another case, shows one app's clips, copies words or a colour from the screen, and can paste straight into the app you're in.
- Right-click works on Home, the strip, clips, files, mail and pages, and Nook is under Services in other apps.
- Sites in Quick View can attach and download files, ask questions and make calls.
- Real icons: each site's own mark, each app's own icon, and the browser you actually use.
- Drag anything beside the camera: along the row to reorder it, to the other side or below to keep it there, or away to hide it, with Undo. It swells under the pointer, and opens out with its button and a × to hide it.
- Each tool's settings say whether it shows beside the camera, and where.
- Speaking questions are answered in the notch. Half an answer is still there after you close it, and a question you miss waits as a dot for an hour.
- Timers that finish and reminders that are due come down from the notch, one at a time, and give you your page back. Every shortcut, menu and command opens tools in the notch.
- Home's tiles can be any size: pull an edge or the corner for small, wide, tall or square ones, or click one for ready-made sizes.
- A new settings window: Notch, Tools, Shortcuts and General, with search.
- Less work while you use it: turning the timer dial takes about a third of the effort it did, the sky rests once it has settled, pages you leave are let go, the book you closed gives back its memory, websites hidden for ten minutes give back their memory, and clipboard checks all but stop while you're away.
- Inbox asks Mail for unread messages rather than looking through the newest eight, keeps each list's answer apart, and says whether Mail is busy, not allowed or not set up.
- Type “whatsapp”, “youtube” or any other site's name in the notch to open it, or “messages” for Messages. Right-click WhatsApp, Telegram, Discord or Messenger to open its own app instead.
- Hiding one timer by the camera no longer stops the next ones from showing.
- AirDrop says when a file is missing, and the Mirror can't start after you've left it.
- Scrolling through clips on Home only looks, on new Macs. Where it copies, there is an Undo.
- Sharing the clipboard with another Mac is one switch in Clipboard's settings, off until you turn it on.
- Timers, music, a video, plugging in, to-dos nearly due and words to remember drip out beside the camera while the notch is closed, as dots, pills or part of the notch. Pick which timers show, what their dots say, how they come out, their size and colour.
- Also beside the camera: your next calendar event, where sound goes when headphones connect, and clipboard sharing while it is on. Files in the tray and what you copy can be added.
- Two-finger swipes turn pages from the menu bar and over the camera too, the timer dial turns before you have clicked anything, and a long swipe on Book keeps one speed and can pass several books.
- The notch is set up in the notch: drag tiles and tools into place, pull an edge to resize, drag off to remove, with looks to save, a shortcut for every tool and Undo for all of it.
- Home can also hold the next days' weather, Music, Quick View, Awake, Tray, Stats and a quote.
- X is now Quick View: Instagram, WhatsApp, YouTube, X, Pinterest and nine more, or any page you add, each in its own small window.
- Spotify sits beside Music, whether or not its app is installed.
- A video dropped on the camera plays in its own window straight away.
- A new welcome in the notch replaces the tour. Tandem and ClipSync start off on new Macs.
- Clicks no longer rattle the trackpad. Taps are only for things moving under your fingers.
- Type “remember ephemeral: short-lived” and Nook brings it back after 1, 3, 7, 14 and 30 days.
- The notch is rebuilt: black at the camera melting into clear glass, with Home, a page for every tool and a strip to move between them.
- Set a timer on a glass dial, type anything into the open notch, and drop files on it to float, park or AirDrop them.
- The notch opens and closes faster, and both speeds, the wait before each and swipe-to-close are yours to set.
- Clicks land everywhere on the notch, it stays out of the way of other apps' menus, and swipes keep working when the pointer stays still.
- Weather covers the week: pick tomorrow or any day for its hours, rain, wind, UV, sunrise and sunset.
- Arrow keys work as soon as the pointer is in the notch: left and right change page, up and down move within it, Return acts.
- Your clipboard is on Home. Scroll through it and stop on a clip to copy it. Choose how many clips to keep, from 10 to 1,000.
- Plainer words throughout, and Awake is down to how long and whether the screen stays on.
- New: weather on Home, volume and brightness by the camera, Clean, and a choice of Pour or Bloom to open.
- Awake, Inbox, Timer, Plan, Speak and Clipboard have new pages. Saver and Apps are gone.

- Type in Quick Actions or press ⌘F to search tools and saved app shortcuts. Search understands terms like phone, mail and video.

- Keep the active countdown or playback control in the Mac menu bar beside a physical notch, leaving browser tabs clear.
- Click Nook and press ⌘V to float a link. Automatic drops accept web links and movies. Use Tray or Float File… for other files.
- Added Home, Today, Media, Tray and All Tools to Quick Actions, with ⌘1–5 navigation and a return path from tool details.
- Made Apps optional, clarified Awake sessions and overnight schedules, and added a Tandem handoff from MiniCast.

- Quick Actions expands from the camera or a floating island on displays without a notch. The island can stay visible, appear for timers and videos or stay hidden. Pause and resume in one click.
- Start a timer from a preset, type an end time, pull down to set one or enter a Float link without opening another panel. Use the video timeline and ten-second skips in Quick Actions.
- The folder uses a single dark glass surface with colourful icons. Choose Quick Actions or the folder for the primary menu bar click. Shift-click opens the other one.
- X now uses the same tint and sizing as the other symbols. Open it directly with ⌥↑ or Option-click for the other feed.
- Drop links and movies on the camera cutout or Nook icon. Hold Option to move freely, Command to preview the nearest corner or Escape to cancel.
- Fixed clipped playback speed controls and kept the address field, captions and site controls usable in narrow windows.
- Added keyboard tile navigation, a live appearance preview and clearer menu bar setup. Folder panels open from the selected tile and respect Reduce Motion.

- Fixed a crash during web window resizing. X recovers saved Google popup pages and offers a direct sign-in route.
- Added Quick setup, separate X and Inbox shortcuts, shortcut conflict feedback and a Book keyboard animation preview.

- Float opens links, local media and web videos in movable windows. It adds custom playback controls, a compact layout, and adjustable subtitles.
- Menu Bar adds sections, hover timing and automatic hiding. Awake adds timed sessions, schedules, app rules and battery limits.
- Float keeps the page header above the website, rounds the player corners and groups speed and captions in one menu. Scrubbing previews a time before seeking.
- Feeds remembers X and Pinterest windows, supports hands-free scrolling and lets you hide words, accounts or reposts on X.
- Inbox previews Apple Mail headers and stream announcements on request, with shortcuts for Gmail, X, Twitch and YouTube.
- ClipSync pairs two Nook installations for encrypted text and image transfers. MiniCast adds a view-only player for the original host. Legacy ClipSync and MiniCast require a trusted network.
- Settings takes focus when opened from the menu bar. Wisdom and other cards clip their backgrounds to their rounded edges.
- Added an offline playback check and expanded tests for window placement, links, subtitles and schedules.

## 1.5.3 · 2026-12-05

Install and updates come from a command now, with no app download on the Releases page, so macOS never shows the "may be harmful" warning.

## 1.5.2 · 2026-12-05

Fixes updates failing with "You don't have permission to save the file Nook in the folder d": when Nook runs from a read-only copy (opened from Downloads or a disk image), the update now installs into Applications and restarts from there.

## 1.5.1 · 2026-12-05

Saver lists menu bar apps and Nook, shows energy in mW, and costs far less CPU while open. Clicking the top of the menu bar icon now closes the folder.

## 1.5.0 · 2026-12-05

Stats: CPU, GPU, memory, disk, network, battery, temperatures and Bluetooth in a new opt-in tile, with a menu bar readout. Saver: battery-only rules, runaway-app watch, pause all background apps, Low Power Mode on battery only, energy sorting, daily tally. Both can be turned on in the welcome tour.

## 1.4.7 · 2026-12-05

Moving the pointer away closes the folder again, even with Nook's Settings window open behind your other apps.

## 1.4.6 · 2026-12-05

New Saver tool (off until you turn it on in Settings › Saver): see which apps use the most memory and CPU, pause an app in the background (zero CPU, wakes when you switch to it), unload Safari's heaviest pages to free their memory, quit apps you've left unused, and switch Low Power Mode, Spotlight indexing and Power Nap.

## 1.4.5 · 2026-12-05

New Clipboard tool: everything you copy, searchable, hover to see all of it and which app it came from. Plan: copy a note (right-click or the Copy button). The folder no longer closes when deleting or collapsing makes it shrink under your pointer. Long notes draw faster.

## 1.4.4 · 2026-12-04

Speak's coach now turns your idea into a saying: cleaned, sharpened and lifted to a principle, in two to four quotable lines. The questions step is off by default (Settings › Speak).

## 1.4.3 · 2026-12-04

Speak asks four quick questions, each with sayings to pick from, one at a time. The polished answer builds on the sayings you picked and always backs your point.

## 1.4.2 · 2026-12-04

Speak asks what you meant (with choices) before polishing, and keeps the rewrite close to your own words. Wisdom has 396 classic lines instead of 27, so lines stop repeating.

## 1.4.1 · 2026-12-04

Settings › Advanced: see what Nook uses and switch off anything that can wake it. The menu bar ring no longer redraws for Speak and Wisdom schedules, so idle wakeups are now zero.

## 1.4.0 · 2026-12-04

Plan can sync with Apple Reminders and Calendar (opt-in, in Settings or the tour). Swipe two fingers across the Book tile to switch between up to six books.

## 1.3.3 · 2026-12-04

Clicking Nook's menu bar icon while the folder is open now just closes it.

## 1.3.2 · 2026-12-04

Tucking gathers every menu bar icon behind Nook; tucked apps stay in the Menu Bar folder. App folders close into their tile cleanly.

## 1.3.1 · 2026-12-04

Nook now lives in /Applications and is signed with a fixed identity, so macOS keeps its Accessibility and camera permissions across updates (grant them once more after this one). Open at login follows Nook when it moves.

## 1.3.0 · 2026-12-04

The Mirror grows out of its tile, shows you as a call does (flip it in Settings), and saves photos: a small save button, or drag the photo or the mirror itself anywhere. Dictating no longer hides Nook's menu bar icon while icons are tucked, and opening Nook no longer flashes the tuck divider.

## 1.2.0 · 2026-12-04

Apps and Menu Bar open like iOS folders without the box: the apps spring out of the tile as tiles. Opening a tool's panel never shifts the folder. After an update or restart, Nook reopens where you were, and a half-typed to-do is kept.

## 1.1.2 · 2026-12-04

App folders zoom open out of their tile like iOS, with no shifting. Tucking menu bar icons works on macOS 27: ⌘-drag icons left of the ‹ next to Nook.

## 1.1.1 · 2026-12-04

Apps and Menu Bar open like folders.

## 1.1.0 · 2026-12-04

Apps and menu bar folders, tuck-away menu bar icons, an opt-in camera mirror, swipeable pages, a first-run tour and automatic updates.
