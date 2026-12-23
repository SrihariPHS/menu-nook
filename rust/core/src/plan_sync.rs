//! How Plan's to-dos and Apple's Reminders and Calendar agree. Whichever side changed last wins.

use crate::{
    Date, Uuid,
    plan::{Kind, PlanItem},
};
use std::collections::{HashMap, HashSet};

/// A reminder in Apple Reminders, as Plan sees it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LinkedReminder {
    pub id: String,
    pub title: String,
    pub due: Option<Date>,
    pub done: Option<Date>,
    pub notes: String,
    pub modified: Option<Date>,
}

/// An event in Apple Calendar that a timed to-do put there.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LinkedEvent {
    pub start: Date,
    pub modified: Option<Date>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct RemindersPlan {
    pub items: Vec<PlanItem>,
    /// To write to Reminders: new ones, and ones changed in Nook since.
    pub push: Vec<Uuid>,
    pub changed: bool,
}

/// Takes in what Reminders holds for Nook's list. A linked to-do whose reminder is gone was deleted there, so it goes
/// here too. Open reminders with no link arrive as new to-dos.
pub fn reminders(items: &[PlanItem], remote: &[LinkedReminder]) -> RemindersPlan {
    let mut by_id: HashMap<&str, &LinkedReminder> = HashMap::new();
    for r in remote {
        by_id.entry(&r.id).or_insert(r);
    }
    let mut out = RemindersPlan::default();
    for item in items {
        let mut item = item.clone();
        if item.kind == Kind::Todo {
            match &item.reminder_id {
                None => out.push.push(item.id),
                Some(link) => {
                    let Some(r) = by_id.get(link.as_str()) else {
                        out.changed = true;
                        continue;
                    };
                    if !same(&item, r) {
                        if r.modified.is_some_and(|m| m > item.edited) {
                            apply(r, &mut item);
                            out.changed = true;
                        } else {
                            out.push.push(item.id);
                        }
                    }
                }
            }
        }
        out.items.push(item);
    }
    let linked: HashSet<&str> = items.iter().filter_map(|i| i.reminder_id.as_deref()).collect();
    for r in remote.iter().filter(|r| r.done.is_none() && !linked.contains(r.id.as_str())) {
        let mut item = PlanItem::new(Kind::Todo, &r.title, r.due, r.modified.unwrap_or_else(Date::now));
        item.body = r.notes.clone();
        item.reminder_id = Some(r.id.clone());
        out.items.push(item);
        out.changed = true;
    }
    out
}

/// Whether a to-do and its reminder say the same thing (times to the minute).
pub fn same(item: &PlanItem, r: &LinkedReminder) -> bool {
    item.title == r.title
        && item.body == r.notes
        && item.done_at.is_some() == r.done.is_some()
        && same_minute(item.remind_at, r.due)
}

fn apply(r: &LinkedReminder, item: &mut PlanItem) {
    item.title.clone_from(&r.title);
    item.body.clone_from(&r.notes);
    if item.done_at.is_some() != r.done.is_some() {
        item.done_at = r.done;
    }
    if !same_minute(item.remind_at, r.due) {
        item.set_remind(r.due);
    }
}

pub fn same_minute(a: Option<Date>, b: Option<Date>) -> bool {
    match (a, b) {
        (None, None) => true,
        (Some(a), Some(b)) => a.since(b).abs() < 60.0,
        _ => false,
    }
}

/// What to do about one to-do and the calendar.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum EventStep {
    None,
    /// Write (make or move) the event to match the to-do.
    Write,
    /// Its event is no longer wanted: delete it and forget the link.
    Remove,
    /// The event was moved in Calendar: take its time.
    TakeTime(Date),
    /// The event was deleted in Calendar: the to-do loses its time too.
    DropTime,
}

/// Timed to-dos go on the calendar; `remote` is the linked event as it is now (`None`: gone).
pub fn event(item: &PlanItem, remote: Option<LinkedEvent>) -> EventStep {
    let wanted = item.kind == Kind::Todo && item.remind_at.is_some();
    match (item.event_id.is_some(), wanted, remote) {
        (false, true, _) => EventStep::Write,
        (false, false, _) => EventStep::None,
        (true, false, _) => EventStep::Remove,
        (true, true, None) => EventStep::DropTime,
        (true, true, Some(r)) if same_minute(item.remind_at, Some(r.start)) => EventStep::None,
        (true, true, Some(r)) if r.modified.is_some_and(|m| m > item.edited) => EventStep::TakeTime(r.start),
        _ => EventStep::Write,
    }
}
