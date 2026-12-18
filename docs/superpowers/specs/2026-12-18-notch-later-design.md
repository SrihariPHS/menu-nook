# Notch, later: battery and AirPods, next meeting, lock screen, notifications

Status: **not started, on hold.** Decided on 2026-12-18: not part of Phase 1. This is written so one
agent can pick up a single section and build it without the history. Build one section per branch.
Ask before starting, and don't open a pull request unless asked.

## Rules for every section

- Read `AGENTS.md` first. Off by default, offered in the welcome tour, and nothing exists while off:
  no observer, window or timer.
- Event-driven only. If macOS offers no event for something, stop and say so. Never poll.
- The notch carries no tint, border or shadow. Use `HoodButton`, `.well()`, `.lettered()`,
  `LevelLines`. Enter and leave with the `Motion` tokens; fades only under Reduced Motion.
- The pattern to copy is `Sources/Nook/Notch/Levels.swift`: it listens, shows readouts either side of
  the camera, then removes itself. Share that window; only one thing shows there at a time.
- Order when several want the camera: what you just did (volume) > an alert > a timer or song.
- Done means: logic in `NookCore` with tests, a Settings switch, a `nook` command with `--json` for
  reads, `swift test` green, captures on light and dark, and `scripts/energy-check.sh 30` no worse than
  with the switch off.

## 1. Battery and AirPods alerts

**For:** knowing you're about to run out, without watching a number.

- Show when: charger connected or removed, 20% and 10% on battery, fully charged, and AirPods connecting.
- Battery: `IOPSNotificationCreateRunLoopSource`, read with `IOPSCopyPowerSourcesInfo`. The Stats
  readers (`Tools/Stats/Readers.swift`) already parse both; reuse them.
- AirPods: `IOBluetoothDevice.register(forConnectNotifications:selector:)`. Levels for each bud are not
  public API. Use what the Stats Bluetooth reader already finds; if there's no level, show the name alone.
- Look: symbol left of the camera, percentage right, for 2.5 s. 10% stays until clicked or plugged in.
- Logic to test: crossing a threshold fires once, and not again until the level has risen 3% above it or
  power has been connected. Waking from sleep must not replay alerts.
- Settings: Off / Low battery only / All. Command: `nook alerts battery off|low|all`.

## 2. Next meeting, with Join

**For:** getting into a call on time with one click.

- Data: `PlanLinks` already reads today's events with EventKit permission and listens for
  `EKEventStoreChanged`. Extend it; don't make a second store.
- Find the link in `event.url`, then `location`, then `notes`. Accept https links on a fixed list of hosts:
  zoom.us, meet.google.com, teams.microsoft.com, teams.live.com, webex.com, whereby.com and facetime.apple.com.
  Match the host or a subdomain exactly; `zoom.us.example.com` must fail. Put this in `NookCore` and test it.
- One `DispatchSourceTimer` for the next meeting's lead time (default 5 min), rescheduled when the calendar
  changes or the Mac wakes. Skip all-day, declined and cancelled events.
- Look: minutes left of the camera, **Join** right. Opening the notch shows the title in the Next tile.
  Titles stay off the closed notch, so a shared screen doesn't give them away.
- Never join by itself. Command: `nook meeting [--json]`, `nook meeting join`.

## 3. Lock screen widgets

**For:** a timer or song you can see without unlocking.

What exists today (checked 18 December 2026):

- iPhone and iPad have lock screen widgets. I found no public API that puts a third-party widget on
  a Mac's lock screen, and no statement from Apple either way.
- Apps that do it ([WidgetScreen](https://widgetscreen.app/),
  [BetterMacWidgets](https://bettermacwidgets.de/lock-screen-widgets)) draw their own window above the
  lock screen with private SkyLight calls. It works, and any macOS update can break it.
- macOS 27.3 is reported to let Mac apps show
  [Live Activities in the menu bar](https://www.ideaxecution.com/live-activities-macos-27-3-menu-bar-app/).
  Not confirmed with Apple's own documentation, and it needs a widget extension.

**When this is picked up:** report back before building. Check first whether 27.3's Live Activities reach the
lock screen; prefer them if so. If only private API works, it is a decision to ask about, not to take: it can
break with any macOS update and could expose private content. The other way round it is a WidgetKit widget for the
desktop and Notification Centre, showing the timer and the next to-do. Widgets and Live Activities both need an app
extension, so an Xcode project and an app group, which the Swift package build doesn't have today. Cost that first.

- Whatever appears on a locked Mac must hide titles and names by default.
- Nothing may tick behind a sleeping display.

## 4. Other apps' notifications

**For:** seeing a message in the notch.

- There's no public API to read another app's notifications. The known ways are reading the Notification
  Centre database (needs Full Disk Access and is undocumented) or watching banners through Accessibility.
- Accessibility is the only acceptable route: an `AXObserver` on the NotificationCenter process for
  `kAXWindowCreatedNotification`. Nook already asks for Accessibility for the Menu Bar tool.
- Prototype first and report: does it fire reliably, and what does it cost at idle? If it misses banners or
  needs polling, stop.
- Choose apps one at a time (none chosen at first). Keep text in memory only, never in a file or log, and show
  just the app and sender until you open the notch. Respect Focus. macOS still shows its own banner.
