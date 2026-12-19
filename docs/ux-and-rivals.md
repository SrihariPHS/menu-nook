# Nook beside its paid rivals

December 2026. What other notch and launcher apps charge for, what Nook does, what was hard to use, and what to do next.
Features and prices come from each app's own page or the review linked, not from using the paid versions.

## The short version

Nook already does more than most of them. That was its problem too: 17 icons in a row, three places with settings, and
shortcuts you had to know about. The apps people praise do fewer things in view. NotchNook, the closest in size, is
[called cluttered in its own reviews](https://setapp.com/apps/notchnook/customer-reviews), along with lag and getting stuck open.

So this round took things away: one way in, one place to type, one settings window, five tools in view.

## The rivals

| App | Price | What people pay for | Nook |
|---|---|---|---|
| [NotchNook Pro](https://lo.cafe/notchnook) | Monthly or lifetime, 2 Macs | 30+ features, synced lyrics, meeting join buttons, tray, file conversion, approving coding agents | Has most. No lyrics, join button or conversion |
| [Droppy](https://getdroppy.app) | Once, 2 Macs | 53 switchable parts, tray, clipboard, lock screen, agents, an iPhone app that syncs the clipboard | Phone clipboard now, without an app. No lock screen |
| [Alcove](https://tryalcove.com) | Once | Polish: live activities, volume and brightness, lock screen | Has live items, volume and brightness |
| [Boring Notch](https://github.com/TheBoredTeam/boring.notch) | Free, open source | The most popular one: music with synced lyrics and a moving waveform, calendar with Join, choosing where sound plays, a file shelf, a mirror | Now has Join and choosing where sound plays. No lyrics or waveform. Ideas only, no code: its licence (GPL) would then cover Nook |
| [DynamicLake](https://www.dynamiclake.com) | Paid | Music, calls, notifications, files, Bluetooth | Has all but calls and other apps' notifications |
| [Bartender Pro](https://www.macrumors.com/2026/05/12/bartender-pro/) | $15 a year, $20 once, $80 lifetime | Menu bar tidying, now with widgets, clipboard, agents and a command bar. Only three sections, each with a shortcut | Hides menu bar icons, but Bartender is better at that one job |
| [NotchNest](https://apps.apple.com/app/id6747612321) | Paid upgrade | Clipboard, lyrics, notes that sync with Reminders, a pull-down timer | Has all but lyrics |
| [Notchly and others](https://notchly.vercel.app/blog/best-macbook-notch-apps) | About $5 to $15 once | A dozen modules | Has the same ground covered |
| [Raycast Pro](https://www.raycast.com/pricing) | $10 a month | The best typing on a Mac: apps, snippets, extensions, AI | Now opens apps, tools, sites, timers, to-dos and sums. No extensions or snippets |
| [Supaste](https://supaste.com), [Paste](https://pasteapp.io) | $15 once, or a subscription | A richer clipboard, boards, sync | Has history, search by the words in pictures, several at once. No boards |
| [iStat Menus](https://bjango.com/mac/istatmenus/) | Paid | Deep system monitoring | Has the everyday part |
| [Session](https://www.stayinsession.com) | Subscription | Focus timer with statistics and blocking | Has rounds, breaks and time studied. No blocking |

Nobody else in the list joins a launcher, a timer you pull down, a reader, websites in windows, writing to people and your
other computers in one place. That is the thing to say about Nook, in one sentence: **point at the camera and type.**

## What was hard, and what changed

| What was hard | Why | Now |
|---|---|---|
| Two front doors | The menu bar folder and the notch held the same tools, and some paths still led to the old one | The folder is gone. Every path ends in the notch |
| A wall of icons | 17 in a row, without names | Five with names. The rest by typing, or under headings |
| Settings in three places | The notch, a window and right-click menus disagreed about what was where | One window has everything. The gear shows a few for the page you are on |
| Shortcuts you had to know | They were only listed in Settings | ⌘ shows numbers on the strip, each tool's hint and gear show its shortcut |
| Typing sometimes did nothing | After pointing, the keyboard still belonged to the app behind | It can be typed into as soon as it opens, unless you are mid-sentence somewhere else |
| Names that needed explaining | Quick View, Float, Wisdom | Websites, Videos, Quotes |
| What shows by the camera couldn't be opened | Pointing at a question, a timer or a file opened Home instead, and long words were cut off | Each side is as wide as what is in it, and pointing at it opens it. The camera still opens Nook |
| Deleting had no way back | Only the tray and to-dos had one | One Undo, everywhere, and ⌘Z |

## Doing what you expect

Each row was followed through the code, and the ones marked *tested* are pressed for real by `scripts/notch-check.sh`.

| You do | It does |
|---|---|
| Type `whatsapp` | WhatsApp is first. The app if you have it, its website in a window if not. *Tested* |
| Scroll the clipboard | Only looks, unless you turn copying on. *Tested* |
| Close a half-typed message | The draft is there when you come back, and after quitting. *Tested* |
| Start a timer and shut the Mac | It ends at a time of day, so sleep doesn't stretch it |
| Click a notification | Opens what it was about. A timer for a to-do used to stop at the list. Fixed |
| Hide a floating window | Stays hidden, also after a restart |
| Turn a tool off | It leaves, its schedule stops, and what it ran in the background stops |
| Drag in five files and share | All five, or it says which are missing and asks. *Tested* |
| Check unread mail | Says when it last checked, and whether Mail was busy or not allowed |
| Change a setting | Applies at once and is kept |
| Switch pages quickly | Ends on the page you asked for. *Tested* |
| Take something away by accident | Undo, or ⌘Z. New. *Tested* |

## Worth doing next

In order of how often an ordinary person would notice.

1. **Copy straight from a phone's share sheet.** The phone page needs a tap to copy, because browsers insist. An Android tile and share
   target in the Tandem app would remove it. An iPhone can do the same with a Shortcut.
2. **Text you type a lot.** Type `addr` and Return to paste your address. It fits the one box that is already there.
3. **Lyrics** beside the camera. Three rivals lead with it.
4. **Change a file's format** from the tray: HEIC to JPG, a video to a smaller one.
5. **Show what coding agents are doing**, as Flick does now. Useful to developers, invisible to everyone else.

Not worth doing: a widget shop, lock screen widgets (macOS has them), or more tools in the strip.
