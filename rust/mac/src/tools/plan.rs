//! To-dos and notes, and what brings them back: a time, or returning to an app.
//!
//! One wall-clock alarm for the next reminder, and nothing else. Each is a system notification too, so it arrives even
//! if Nook isn't running.

use super::{alerts, notices, timer};
use crate::{app, notch::notch, prefs, when};
use nook_core::{
    Calendar, Command, Date, Uuid,
    json::{Loaded, Store},
    plan::{self, Kind, PlanAbout, PlanItem, PlanState, PlanStep},
};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

struct Plan {
    items: Vec<PlanItem>,
    store: Store<PlanState>,
    next: Option<app::Alarm>,
    /// Only while a to-do waits for an app to come forward.
    apps: Option<app::Forward>,
    /// Just ticked: kept in place for a moment, so the tick is seen before it moves. The number tells quick ticks apart.
    settling: HashMap<Uuid, u64>,
    ticks: u64,
}
thread_local! {
    static P: RefCell<Plan> = RefCell::new(Plan {
        items: Vec::new(),
        store: Store::named(&crate::folder(), "plan"),
        next: None,
        apps: None,
        settling: HashMap::new(),
        ticks: 0,
    });
}
fn with<R>(f: impl FnOnce(&mut Plan) -> R) -> R {
    P.with_borrow_mut(f)
}
fn keep_done() -> bool {
    prefs::string("plan.finished") == "keep"
}

pub fn start() {
    let moved = with(|p| match p.store.load() {
        Loaded::Value(s) => {
            p.items = s.items;
            None
        }
        Loaded::Corrupt(moved) => Some(moved),
        Loaded::Missing => None,
    });
    if let Some(m) = moved {
        let place = m.display();
        notices::say(&format!("Nook couldn't read its Plan file, so it started fresh. The old file is at {place}."));
    }
    if !keep_done() {
        with(|p| {
            let old = plan::stale(&p.items, Date::now(), &Calendar::here());
            p.items.retain(|i| !old.contains(&i.id));
        });
    }
    reschedule();
    sync();
    watch_apps();
}
pub fn save() {
    let done = with(|p| p.store.save(&PlanState { items: p.items.clone() }));
    if let Err(e) = done {
        notices::say(&format!("Couldn't save Plan: {e}"));
    }
}

// What there is.

pub fn all() -> Vec<PlanItem> {
    with(|p| p.items.clone())
}
pub fn get(id: Uuid) -> Option<PlanItem> {
    with(|p| p.items.iter().find(|i| i.id == id).cloned())
}
pub fn settles(id: Uuid) -> bool {
    with(|p| p.settling.contains_key(&id))
}
/// In order. One that was just ticked keeps its place for half a second.
pub fn todos() -> Vec<PlanItem> {
    with(|p| {
        let view: Vec<PlanItem> = p
            .items
            .iter()
            .cloned()
            .map(|mut i| {
                if p.settling.contains_key(&i.id) {
                    i.done_at = None;
                }
                i
            })
            .collect();
        let order = plan::todos(&view, Date::now(), keep_done(), &Calendar::here());
        order.iter().filter_map(|o| p.items.iter().find(|i| i.id == o.id).cloned()).collect()
    })
}
/// Those still to do, or ticked a moment ago.
pub fn open() -> Vec<PlanItem> {
    todos().into_iter().filter(|i| !i.is_done() || settles(i.id)).collect()
}
pub fn notes() -> Vec<PlanItem> {
    with(|p| plan::notes(&p.items))
}
pub fn badge() -> Option<String> {
    let n = with(|p| plan::badge_count(&p.items, Date::now(), &Calendar::here()));
    (n > 0).then(|| n.to_string())
}
/// The next to-do due today that isn't being worked on already.
pub fn up_next() -> Option<PlanItem> {
    let end = Calendar::here().day_after(Date::now(), 1);
    todos().into_iter().find(|i| !i.is_done() && i.remind_at.is_some_and(|d| d < end) && timer::linked(i.id).is_none())
}

// Changes.

/// Time words become a reminder.
pub fn add(line: &str, kind: Kind) -> Option<Uuid> {
    let (title, at) = plan::parse_line(line, Date::now(), &Calendar::here());
    make(&title, kind, at)
}
pub fn make(title: &str, kind: Kind, at: Option<Date>) -> Option<Uuid> {
    let title = title.trim();
    if title.is_empty() {
        return None;
    }
    let item = PlanItem::new(kind, title, at, Date::now());
    let id = item.id;
    with(|p| p.items.push(item));
    changed(at.is_some());
    Some(id)
}
/// Something here leads back to the file with this name.
pub fn is_about(name: &str) -> bool {
    with(|p| p.items.iter().filter_map(|i| i.about.as_ref()?.url.as_ref()).any(|u| u.contains(name)))
}
fn edit(id: Uuid, change: impl FnOnce(&mut PlanItem)) -> Option<bool> {
    with(|p| {
        let i = p.items.iter_mut().find(|i| i.id == id)?;
        let before = i.remind_at;
        change(i);
        i.edited = Date::now();
        Some(i.remind_at != before)
    })
}
pub fn update(id: Uuid, change: impl FnOnce(&mut PlanItem)) {
    if let Some(reminders) = edit(id, change) {
        changed(reminders);
    }
}
/// Words being typed, saved once the typing stops.
pub fn typing(id: Uuid, change: impl FnOnce(&mut PlanItem)) {
    edit(id, change);
    app::soon("plan words", 0.6, save);
    notch().refresh(true);
}

pub fn toggle_done(id: Uuid) {
    let Some(was) = get(id) else { return };
    let mine = with(|p| {
        p.ticks += 1;
        p.settling.insert(id, p.ticks);
        p.ticks
    });
    update(id, |i| i.toggle_done(Date::now()));
    // One finished by its reminder's alert has nothing left to tell of.
    if let Some(t) = timer::linked(id).filter(|_| !was.is_done()) {
        timer::stop(t.id);
    }
    // Opened again, its reminder is still to come.
    sync();
    reschedule();
    app::after(0.5, move || {
        let over = with(|p| p.settling.get(&id) == Some(&mine) && p.settling.remove(&id).is_some());
        if over {
            notch().refresh(true);
        }
    });
}

pub fn delete(id: Uuid) {
    let Some(gone) = get(id) else { return };
    with(|p| p.items.retain(|i| i.id != id));
    if let Some(t) = timer::linked(id) {
        timer::stop(t.id);
    }
    changed(true);
    let name: String = gone.title.chars().take(24).collect();
    let more = if name.len() < gone.title.len() { "…" } else { "" };
    put_back_offered(&format!("Deleted “{}{more}”", name.trim_end()), vec![gone]);
}
pub fn clear_finished() {
    let gone: Vec<PlanItem> = all().into_iter().filter(|i| i.kind == Kind::Todo && i.is_done()).collect();
    if gone.is_empty() {
        return;
    }
    with(|p| p.items.retain(|i| !gone.iter().any(|g| g.id == i.id)));
    changed(false);
    put_back_offered("Cleared", gone);
}
fn put_back_offered(said: &str, gone: Vec<PlanItem>) {
    notch().removed(
        said,
        None,
        Rc::new(move || {
            for g in &gone {
                if get(g.id).is_none() {
                    with(|p| p.items.push(g.clone()));
                }
            }
            changed(true);
        }),
    );
}

pub fn remind(id: Uuid, at: Option<Date>) {
    update(id, |i| i.set_remind(at));
}
fn snooze(id: Uuid) {
    let minutes = prefs::int("plan.snoozeMinutes").max(1) as f64;
    update(id, |i| i.snooze(minutes * 60.0, Date::now()));
}
pub fn revised(id: Uuid) {
    update(id, |i| i.revised(Date::now(), &Calendar::here()));
}
pub fn remember(id: Uuid, on: bool) {
    let (now, cal) = (Date::now(), Calendar::here());
    update(id, |i| if on { i.start_remembering(now, &cal) } else { i.stop_remembering() });
}
pub fn start_minutes() -> i64 {
    prefs::int("plan.startMinutes").max(1)
}
/// Runs a timer named after a to-do.
pub fn start_timer(id: Uuid) {
    if let Some(i) = get(id).filter(|_| timer::linked(id).is_none()) {
        timer::add(start_minutes() as f64 * 60.0, &i.title, None, Some(id));
    }
}

pub fn add_step(id: Uuid, words: &str) {
    let words = words.trim();
    if !words.is_empty() {
        update(id, |i| i.steps.push(PlanStep { id: Uuid::new(), text: words.into(), done: false }));
    }
}
pub fn toggle_step(id: Uuid, step: Uuid) {
    update(id, |i| {
        if let Some(s) = i.steps.iter_mut().find(|s| s.id == step) {
            s.done = !s.done;
        }
    });
}
pub fn remove_step(id: Uuid, step: Uuid) {
    update(id, |i| i.steps.retain(|s| s.id != step));
}

fn changed(reminders: bool) {
    save();
    if reminders {
        reschedule();
        sync();
    }
    watch_apps();
    crate::live::changed();
    notch().refresh(true);
}

// Reminders.

/// Announces anything that is due, then waits for the next.
fn reschedule() {
    let now = Date::now();
    let due: Vec<PlanItem> = with(|p| {
        p.next = None;
        let due = p.items.iter_mut().filter(|i| i.pending().is_some_and(|d| d.0 <= now.0 + 0.05));
        due.map(|i| {
            i.notified = i.remind_at;
            i.clone()
        })
        .collect()
    });
    if !due.is_empty() {
        save();
        crate::live::changed();
        notch().refresh(true);
        for i in due.iter().take(3) {
            alert(i, i.remind_at.is_some_and(|d| now.since(d) > 60.0));
        }
    }
    let next = with(|p| plan::next_fire(&p.items));
    with(|p| p.next = next.map(|d| app::Alarm::at(d, 1.0, reschedule)));
}

fn alert(i: &PlanItem, late: bool) {
    if prefs::bool("plan.alert.sound") && !late {
        alerts::sound();
    }
    if prefs::bool("plan.alert.glow") {
        alerts::glow(alerts::GREEN);
    }
    if !prefs::bool("plan.alert.card") {
        return;
    }
    let at = i.remind_at.map(when::time).unwrap_or_default();
    let (symbol, detail, actions) = if i.kind == Kind::Todo {
        let second = if i.about.as_ref().is_some_and(super::remind::opens) {
            ("back", "Open".to_owned())
        } else {
            ("start", format!("Start {}m", start_minutes()))
        };
        let detail = if late { format!("Was due at {at}") } else { format!("Reminder · {at}") };
        let snooze = format!("Snooze {}m", prefs::int("plan.snoozeMinutes").max(1));
        ("checklist", detail, vec![("snooze", snooze), second, ("done", "Done".into())])
    } else {
        let round = i.remember.unwrap_or(0) + 1;
        let detail = format!("Time to go over this again · {round} of {}", plan::REMEMBER_DAYS.len());
        let actions = vec![("open", "Open".into()), ("later", "Later".into()), ("revised", "Revised".into())];
        ("brain.head.profile", detail, actions)
    };
    let id = i.id;
    alerts::show(alerts::Card {
        symbol: symbol.into(),
        title: i.title.clone(),
        detail,
        actions,
        ink: alerts::GREEN,
        act: Rc::new(move |a| perform(&Command::new("plan", a, [id.to_string()]))),
        at: crate::ui::motion::now(),
        tag: "",
    });
}

/// Listens for apps coming forward only while a to-do is waiting for one.
fn watch_apps() {
    with(|p| {
        let wanted = p.items.iter().any(|i| i.when_app.is_some() && !i.is_done());
        if wanted != p.apps.is_some() {
            p.apps = wanted.then(|| app::Forward::watch(back_in));
        }
    });
}
pub fn back_in(bundle: String) {
    let now = Date::now();
    for i in with(|p| plan::waiting(&p.items, &bundle, now)).iter().take(3) {
        // From here it is an ordinary reminder that is due, so it can be snoozed or ticked off like any other.
        update(i.id, |i| (i.when_app, i.remind_at, i.notified) = (None, Some(now), Some(now)));
        if let Some(due) = get(i.id) {
            alert(&due, false);
        }
    }
}

/// The soonest 40 wait in macOS as well, which keeps 64 for each app.
fn sync() {
    let now = Date::now();
    let mut soon: Vec<(Date, PlanItem)> = if prefs::bool("plan.alert.banner") {
        all().into_iter().filter_map(|i| Some((i.pending().filter(|d| *d > now)?, i))).collect()
    } else {
        Vec::new()
    };
    soon.sort_by(|a, b| a.0.0.total_cmp(&b.0.0));
    let list = soon.into_iter().take(40).map(|(at, i)| {
        let todo = i.kind == Kind::Todo;
        let body = if !todo {
            "Time to go over this again".to_owned()
        } else if i.steps.is_empty() {
            "Reminder".into()
        } else {
            format!("{} of {} steps done", i.steps.iter().filter(|s| s.done).count(), i.steps.len())
        };
        notices::Notice {
            tool: "plan",
            id: i.id.to_string(),
            kind: if todo { "plan-todo" } else { "plan-note" },
            title: i.title,
            body,
            wait: at.since(now).max(1.0),
        }
    });
    notices::replace("plan", list.collect());
}

/// What a to-do is about, and when it should come back.
pub fn about(id: Uuid, this: PlanAbout, at: Option<Date>, when_app: Option<String>) {
    update(id, |i| {
        i.about = Some(this);
        i.when_app = when_app;
        i.set_remind(at);
    });
    changed(true);
}

pub fn perform(c: &Command) {
    let action = c.action.to_lowercase();
    match action.as_str() {
        "" | "open" => {
            if let Some(i) = c.first().and_then(|q| with(|p| plan::find(q, &p.items).cloned())) {
                crate::pages::plan::show(&i);
            }
            return notch().reveal("plan", c.args.is_empty());
        }
        "today" => {
            notch().reveal("plan", false);
            return crate::pages::plan::turn(Kind::Todo);
        }
        "about" => return super::remind::about(super::remind::in_front(), &c.rest()),
        "add" | "todo" => {
            add(&c.rest(), Kind::Todo);
            return;
        }
        "note" => {
            add(&c.rest(), Kind::Note);
            return;
        }
        "clear" => return clear_finished(),
        _ => {}
    }
    let Some(i) = c.first().and_then(|q| with(|p| plan::find(q, &p.items).cloned())) else { return };
    match action.as_str() {
        "done" if !i.is_done() => toggle_done(i.id),
        "undone" if i.is_done() => toggle_done(i.id),
        "start" => start_timer(i.id),
        "back" => {
            if let Some(a) = &i.about {
                super::remind::open(a);
            }
        }
        "snooze" | "later" => snooze(i.id),
        "revised" => revised(i.id),
        "remove" | "delete" => delete(i.id),
        "pin" => update(i.id, |i| i.pinned = !i.pinned),
        "remember" => remember(i.id, i.remember.is_none()),
        "remind" => {
            let words = c.args[1..].join(" ");
            remind(i.id, plan::parse_line(&format!("x {words}"), Date::now(), &Calendar::here()).1);
        }
        _ => {}
    }
}
