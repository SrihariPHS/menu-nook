# Nook in Rust

The same Nook, rebuilt in Rust to be smaller and lighter. It is a work in progress, and the Swift app in `Sources/` is
still the one to use. Everything about how it should behave, look and read comes from there.

- `core/`: what Nook does, with no interface: times, to-dos, sums, books, clips and the state files. A port of `Sources/NookCore`.
- `mac/`: the app and the `nook` command, one binary, calling AppKit and Core Animation directly.

```bash
cargo test                        # the Swift tests, ported, and files written by Swift
scripts/compare-core.sh           # asks the Swift core and this one the same 100,000 things
scripts/compare-commands.sh       # runs the same commands with both apps and compares what they say
scripts/build-app.sh              # the app, in target/app; it installs nothing
scripts/check.sh                  # opens, types in, presses and closes the real notch, in a copy (OUT=folder keeps pictures)
scripts/measure.sh <Swift app>    # both apps side by side: size, launch, memory, idle
```

It keeps its files in `~/Library/Application Support/NookRust` (`NOOK_DATA` names another folder) and its settings under
`app.nook.NookRust` (`NOOK_PREFS`), so it never touches the Nook you have.

## What works

| Tool | State | |
| --- | --- | --- |
| Core | Done | All of `NookCore` but the parts listed below |
| `nook` command | Partly | Everything that reads, `nook notch`, `nook timer`, `nook plan`, `nook clipboard`, `nook tray`, `nook book`, `nook flick` and `nook say` |
| The notch | Partly | Opens by pointer, click, shortcut, swipe and command. Tested on screens with and without a camera; the gear waits for Settings |
| Home | Partly | The date and the sky. Each tool brings its tile. Arranging tiles isn't there yet |
| Typing | Partly | Apps, sums, the web, timers, study, to-dos and notes. Links and people come with their tools |
| Timer | Done | The dial, typed, pulled down from the notch, repeating, daily, study rounds, alerts, notifications, beside the camera, commands. With a camera, pulling draws a line instead of the Swift app's drop; that is untested on such a Mac. Its settings are read but have no page yet |
| Plan | Mostly | To-dos, notes, steps, reminders, alerts, “remind me about this”, notes that come back, the Home tile, typed and by command. Not yet: Apple Reminders and Calendar, and a note in a window of its own (its title can be changed in place instead) |
| Clipboard | Done | History, search, words in pictures, pins, copying several together, words or a colour from the screen, the wheel on Home, dragging out. “Send to” and floating a link come with those tools |
| Tray | Done | Files dropped on the notch or the island, kept, looked at, copied, dragged out or sent by AirDrop. The same on your other devices, through ClipSync |
| Book | Done | PDFs in a window that keeps your place: page buttons, swipes and keys, find, go to a page, bookmarks, passwords, zoom, page looks and layouts, locked open. The shelf of six, its tile on Home, swiping between books, files that move, and commands. Words you keep go to Quotes. Its settings are read but have no page yet |
| Quotes | Partly | Read by command |
| Speak | Partly | Read by command |
| Awake | Partly | Read by command |
| Videos | Partly | Read by command |
| Inbox | Partly | Read by command |
| Weather | Partly | Read by command |
| Beside the camera | Partly | A timer, a reminder, a note to go over, files in the tray, what was just copied or what Flick is doing, one at a time, and its settings read by command |
| Shared tray and ClipSync | Done | Nook runs ClipSync's own program over its pipe: copies, the shared tray, adding a phone or a computer. It uses the one inside the app (`CLIPSYNC=… scripts/build-app.sh`) or one you installed. Not here: pairing two Macs that only have Nook, and the shared folder |
| Flick | Done | Its pill comes out of the camera (protocol 2): typing, answers, what it asks, calls, several at once, files dropped on it, its menus, pulled down to hand it back and pushed up to take it in. It uses the Flick inside the app (`FLICK=… scripts/build-app.sh`) or one you installed. Checked against `scripts/flick-standin.py`, not a real Flick. Unlike Swift, an answer is copied from its menu rather than selected |
| Music, Stats, Websites, Mirror, Menu bar, Tandem, Clean | Not started | |
| Settings window, welcome, updates | Not started | |

Next: Quotes, then the rest of the tools.

## Moving between the two apps

State files are the same bytes: a file the Swift app wrote, read and written again here, comes back identical
(`core/tests/files.rs`). So copying the folder either way loses nothing.

## Where it differs on purpose

- “4 a.m.” and “4 p.m.” are times. Swift trips over the full stops. So “3pm a.m.” and “0 a.m.” are not times, where Swift
  takes the first part and leaves “a.m.” in the words.
- A number with a + in front (“+5”, “+61 412…”), “1e3”, “0x10” and “0 x3” are not lengths of time.
- A site's name is shown in small letters, and as it was typed: “münchen.de”, not “xn--mnchen-3ya.de”.
- A sum never comes to “-0”.
- A quote with a Turkish “İ” in it is compared without the loose dot Swift keeps.
- On macOS 27, “zoom.us/j/1” without “https://” isn't taken for a meeting. The system adds that there for Swift.
- The quote of the day changes at midnight where you are. In Swift it changes at midnight in Greenwich.

## Not ported yet from the core

`MenuBarLayout`, `MessagesFile`, `MailHeader` and `CastStream` belong to tools that aren't here yet. `QRCode` is for Windows and
`LauncherState` is no longer used.

## Rules

No polling and no wakeups at idle, under 40 MB with a page open, no web view or GPU canvas for Nook's own interface. `unsafe` only
where the system is called, in small wrappers that say why they are sound. `cargo fmt`, `cargo clippy -- -D warnings` and
the tests stay clean.

Dependencies: `serde` and `serde_json` for the state files, `jiff` for time zones and daylight saving, and the `objc2` crates, which are
Apple's own headers.
