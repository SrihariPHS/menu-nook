# Plan — notes and to-dos for Nook

Date: 2026-12-04. Status: approved to build ("you make it … we'll work from there").

## What it is

A third tile, **Plan**, for quick notes and to-dos that can grow into longer ones. It is
deliberately simple: no projects, tags, priorities, ratings or flashcards.

- **Two tabs:** To-dos and Notes. One line at the top adds to the current tab.
- **Times are optional.** Words like `tomorrow 4pm`, `fri 9am`, `tonight`, `at 5`, `in 20m` in the
  line become a reminder and are taken out of the title. Nothing else is parsed. A lone duration
  (`read 20 pages`) is never a time; only `in 20m` is.
- **Any item opens up** in place to hold free text, a checklist of steps, a reminder, and Start.
  The ↗ button opens it in its own resizable glass window for long writing.
- **Start** runs a Timer named after the to-do (default 25 min, a setting). The row shows the live
  countdown. When the timer ends, its card asks **Mark done**.
- **Help me remember** (notes): the note comes back at 1 day, 3 days, 1 week, 2 weeks and 1 month.
  Each time, tap **Revised** to move to the next gap. After the last one it stops.
- **Up next in Timer:** the Timer panel shows the next timed to-do today, with Start. A setting.

## Ordering

- To-dos: timed ones first (soonest first), then untimed (newest first), then ones finished today.
  Finished to-dos disappear the next day (setting: or keep until cleared).
- Notes: pinned first, then most recently edited.
- Badge: to-dos due by the end of today, plus notes due for revising.

## Reminders

One wall-clock `DispatchSourceTimer` for the next reminder, nothing else. Each reminder is also
scheduled as a system notification (Done, Snooze) so it arrives if Nook isn't running. In-app it
uses Timer's alert style (sound, glow) plus a card (setting, on by default) with Snooze, Start and
Done, or Later and Revised for notes. Timer and Plan each clear only their own notifications.

## Motion

All from `Motion.swift`; Reduced Motion turns every move into a fade.

- Tabs: a selection pill glides between them; the list slides in from the side you moved to.
- Add: the new row springs in under the field. Delete: it shrinks away, with an Undo pill for 4 s.
- Tick off: the circle fills with a bounce, the check draws itself, a line strikes through the title,
  a haptic tick, and the row settles into the finished group half a second later.
- Open an item: it grows in place; its details fade up. The window version pops from its origin.
- The reminder chip appears beside the field as soon as the line contains a time.

## Data and commands

`~/Library/Application Support/Nook/plan.json` holds `{ items: [PlanItem] }`. Pure logic (model,
ordering, the remember schedule, the line parser) lives in `NookCore/Plan.swift` and is tested.

```
nook plan [todos|notes] [--json]     list
nook plan add <text>                 add a to-do (time words become a reminder)
nook plan note <text>                add a note
nook plan done|start|revised|remove <id or title>
nook plan remind <id or title> <when>
```

Shortcut ⌥⌘P opens the folder on Plan with the line ready to type.
