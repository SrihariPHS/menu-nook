# What Nook asks of Tandem

A request to pass to Tandem. Nook has not changed any Tandem code.

**Who does what.** Tandem finds, pairs and talks to devices, holds every permission on the phone, and
decides what may leave it. Nook only draws: a row of devices, a battery, a message beside the camera,
a box to reply in. Nook never talks to a phone, never runs adb, and never keeps Tandem's keys.

**Off until asked for, on both sides.** Tandem has a switch, "Share with Nook on this Mac". Nook has
"Show my phone in the notch". Nothing below happens unless both are on, and turning either off stops
it at once. With Tandem missing or off, Nook looks exactly as it does today.

## What is there now

Read from Tandem's source and its installed app on 19 December 2026.

| | Now | Missing |
|---|---|---|
| Devices | `tandem-node devices` prints JSON: `id`, `kind` (screen, phone), `name`, `os`, `via`, `self`, `status` | whether each one is reachable now |
| Opening one | the list at `http://localhost:48480` | a link to one device |
| Battery | `tandemctl companion …` and adb, when asked | a value without starting adb; a change event |
| Notifications | `PhoneNotificationListener.active()` returns package, title, text, time when asked | a push when one arrives or goes, a stable key, replies |
| Sharing | not exposed | started and ended |

## What Nook does by itself now

- **Off means off.** Nook starts Tandem's node when someone turns it on or chooses a device, and stops it after 15 minutes
  without a screen open (or 1 hour, 4 hours, never). If a login job exists, Nook uses `launchctl` on that job, the same way
  Tandem's own Computer Access switch does, and leaves it disabled for the next login. It never stops it while another
  device is connected.
- **No browser.** A device opens in a Nook window that loads Tandem's own page from `localhost`, hides everything but the
  picture, and calls `openViewer(device)`. The window takes the screen's shape; a phone's buttons sit in its title bar.

That works without any change to Tandem, but it leans on names inside `app.js` (`info`, `openViewer`, `viewer`, `fit`,
`setSize`, `send`, `MSG.nav`). Section 1 would make it safe.

## 1. Small things that would help most

1. **A page for one device:** `http://localhost:48480/?device=<id>&embed=1` shows only the picture, with no bars, and posts
   `{"size":[w,h]}` and `{"state":"live|connecting|failed","message":"…"}` to `window.webkit?.messageHandlers?.tandem` when it exists.
   `?add=1&embed=1` does the same for adding a device. Nook then needs none of those names.
2. **A quieter node.** It wakes the Mac about 2.6 times a second with nothing connected (27,249 wake-ups in 2 h 54 min on
   19 December). With nothing open it should wait on its sockets and wake for nothing.
3. **Leave adb as it was.** The node starts adb to look for phones and adb then stays. Stop it on exit if the node started it.
4. **`tandem-node devices` on another port:** it always asks 48480. Read the port from `-web` or the config.
5. **Links, for other apps:** register `tandem://device/<id>`, `tandem://devices` and `tandem://settings/nook`. `<id>` is the `id` from
   `tandem-node devices`, percent-encoded. A link only opens or shows. It must never pair, share, send or change a setting, because any
   web page can open one.

## 2. One stream of events

A Unix socket at `~/Library/Application Support/Tandem/nook.sock`, file mode `0600`, served by the Tandem app while the
switch is on. Newline-separated JSON, UTF-8. Nook connects when its own switch is on, then sleeps until
something arrives: no polling on either side. Why a socket: `DistributedNotificationCenter` can be read
by every app, and the web port is also reachable from other devices.

Check who connects before sending anything: take the peer's audit token (`LOCAL_PEERTOKEN`), and accept only a
process signed the same way as the Nook the person approved. Show "Nook wants to show your phone" the first time.

Nook opens with what it wants. Tandem answers with what it allows, then one `snapshot`, then events.

```json
{"hello":"nook","version":1,"wants":["devices","battery","sharing","notifications","reply"]}
{"hello":"tandem","version":1,"allows":["devices","battery","sharing"]}
{"type":"snapshot","devices":[{"id":"a1","kind":"phone","name":"Pixel","os":"android","state":"connected","route":"wifi","battery":{"level":64,"charging":false,"at":1797600000}}],"sharing":[]}
{"type":"device","device":{"id":"a1","state":"away"}}
{"type":"battery","id":"a1","level":63,"charging":false,"at":1797600300}
{"type":"sharing","id":"s9","what":"screen","with":"a1","direction":"out","state":"started","at":1797600400}
{"type":"sharing","id":"s9","state":"ended","at":1797600900}
```

- `state`: `connected`, `connecting`, `away` (known, not reachable), `setup` (with `reason` in plain words).
- `battery`: send when the level changes by 1% or charging starts or stops, at most once a minute. From
  `ACTION_BATTERY_CHANGED` in the companion app, so no adb and no wake-up just for this.
- `sharing.what`: `screen`, `control`, `clipboard`, `files`. Nook shows a mark beside the camera while one is running.
  Ended must always follow started, also after a crash: on reconnect, the snapshot is the truth.
- Unknown fields and types are ignored. A breaking change raises `version`.
- If the socket closes, Nook tries again when Tandem launches or the Mac wakes, not on a timer.

## 3. Phone notifications

Only for apps the person ticks in Tandem. None are ticked to begin with.

```json
{"type":"notification","key":"0|com.whatsapp|1|tag|10123","device":"a1","app":{"id":"com.whatsapp","name":"WhatsApp"},"title":"Sam","text":"Are you coming?","at":1797601000,"group":"chat-77","replies":true,"opens":true}
{"type":"notification-gone","key":"0|com.whatsapp|1|tag|10123"}
```

On the phone: `onNotificationPosted` and `onNotificationRemoved` push, with `StatusBarNotification.key` as `key`. Leave out:

- ongoing ones, group summaries, and anything with no text;
- anything the phone marks private (`VISIBILITY_SECRET`), and while the phone is locked anything `VISIBILITY_PRIVATE`;
- one-time codes. Android 15 and later hides many of these from listeners; on older phones, skip short ones that hold only a code;
- repeats: the same `key` with the same text.

Send at most 4 KB a message, no pictures at first, and keep nothing on disk on the Mac. If more than 20 arrive in ten
seconds, send `{"type":"notifications-busy","app":"…","count":34}` instead. Nook keeps them in memory only, at most 50, and forgets them when the notch is quit or the switch goes off.

## 4. Replies

Android lets a listener answer through the notification's own `RemoteInput`, so this works for WhatsApp, Messages,
Telegram, Messenger, Instagram and most others without their own access. `replies` is true only when the notification
has a free-form `RemoteInput`.

```json
{"do":"reply","request":"r1","key":"0|com.whatsapp|1|tag|10123","text":"Ten minutes away"}
{"result":"r1","ok":true}
{"result":"r1","ok":false,"why":"gone"}
```

`why`: `gone` (the notification was cleared), `refused`, `offline`. `ok` means the phone accepted the action; it can't
prove the message was delivered, so Nook will say "Given to WhatsApp", not "Sent". A reply is tried once. It is never
queued or sent later, because an answer that arrives an hour late is worse than none; Nook keeps the words.

Also `{"do":"dismiss","key":…}` and `{"do":"open","key":…}`, which opens the notification on the phone and mirrors it.

## 5. From the command line

For scripts and for Nook's own checks: `tandem-node devices` gains `state` and `battery`, and
`tandem-node events` prints the stream above, under the same switch.

## iPhone

An iPhone gives none of this to another app: no notification listener, no replies. Nook would show an iPhone as a
device and nothing more. Apple's own iPhone Mirroring covers the rest.

## Done when

1. Both switches off: no socket, no process, no extra wake-ups on the Mac or the phone.
2. `?device=<id>&embed=1` shows the right device from a cold start, and an unknown id says so. With nothing open the node wakes less than once a minute.
3. Unplugging, locking, sleeping either end, or quitting Tandem mid-share leaves no stale device or sharing mark in Nook.
4. Another app connecting to the socket gets nothing.
5. An hour idle with a phone connected adds no measurable CPU on the Mac; the phone's battery use stays under 1% a day.
6. A reply to a cleared notification returns `gone` and never reaches another chat.

Best built in that order: the small things, then devices and battery, then sharing, then notifications, then replies. Each is useful by itself.
