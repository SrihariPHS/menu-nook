# Tandem in Nook

## How it works now

Nook has Tandem's own host inside (`TandemHost`, built from Tandem's source at the commit in `scripts/parts.txt`) and
runs it while the switch is on. No Tandem code is changed for it.

- **One switch.** On, Nook starts `Contents/Helpers/tandem` and hears from it over a pipe: ready, who is connected, who is asking, whether
  Tailscale is there. Off, it closes the pipe and the program ends. It also ends if Nook does.
- **Its windows** are a small app of their own, `Contents/Helpers/Tandem.app` (`Sources/TandemWindow`), started for the first window and gone with the last.
  Shown inside Nook, the web view left its own programs behind for a minute or two after the window closed, and Nook itself waking 20 to 50 times a minute.
- **Next to the Tandem app.** Both use the same settings folder and the same port, so only one can run. The app you open yourself always
  wins: Nook steps aside when it opens, uses the one that is running, and takes over again when it quits.
- **Off is measured**: `scripts/off-check.sh`.

What follows are wishes for later, a request to pass to Tandem. None of it is there yet. **Who does what:** Tandem finds, pairs and talks
to devices, holds every permission on the phone, and decides what may leave it. Nook only draws. Nothing below may happen unless it is
turned on in both.

## 1. One stream of events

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

## 2. Phone notifications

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

## 3. Replies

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
