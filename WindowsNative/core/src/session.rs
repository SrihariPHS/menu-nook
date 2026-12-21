use crate::{
    command::{self, Command},
    plan::{Item, Kind},
    sum,
    timer::{Study, Timer},
};
use chrono::{Local, Utc};
use serde::{Deserialize, Serialize};
#[derive(Default, Serialize, Deserialize)]
pub struct Data {
    #[serde(default)]
    pub files: Vec<String>,
    pub timers: Vec<Timer>,
    pub items: Vec<Item>,
}
pub fn submit(q: &str, d: &mut Data, open: impl FnOnce(&str) -> bool) -> Option<String> {
    let now = Local::now();
    let utc = now.with_timezone(&Utc);
    if let Some(v) = sum::answer(q) {
        return Some(sum::text(v));
    }
    if let Some(term) = q.strip_prefix("search ") {
        let escaped: String = term.bytes().map(|b| format!("%{b:02X}")).collect();
        open(&format!("https://www.bing.com/search?q={escaped}"));
        return None;
    }
    match command::parse(q, &[], &now)? {
        Command::Link(url) => {
            open(&url);
        }
        Command::Timer(t, name) => d.timers.insert(
            0,
            Timer::ending_at(&name, t.end(&now).with_timezone(&Utc), utc),
        ),
        Command::Repeat(seconds, name) => {
            let mut t = Timer::new(&name, seconds, utc);
            t.repeat_every = Some(seconds);
            d.timers.insert(0, t);
        }
        Command::Daily(hour, minute, name) => {
            let end = crate::time::next_clock(hour, minute, &now).with_timezone(&Utc);
            let mut t = Timer::ending_at(&name, end, utc);
            t.daily = Some(crate::timer::ClockTime { hour, minute });
            d.timers.insert(0, t);
        }
        Command::Study(s) => {
            let (study, name) = Study::parse(&s);
            let mut t = Timer::new(&name, study.length(), utc);
            t.study = Some(study);
            d.timers.insert(0, t)
        }
        Command::Todo(s, at) => d.items.insert(0, Item::new(Kind::Todo, &s, at, utc)),
        Command::Note(s) => d.items.insert(0, Item::new(Kind::Note, &s, None, utc)),
        Command::Remember(s) => {
            let mut p = Item::new(Kind::Note, &s, None, utc);
            p.start_remembering(now);
            d.items.insert(0, p)
        }
        Command::Tool(_) => {}
    }
    None
}
impl Data {
    pub fn fire(&mut self, now: chrono::DateTime<Utc>) -> bool {
        let mut alert = false;
        for t in &mut self.timers {
            if t.end.is_some_and(|a| a <= now) {
                t.finish(now);
                alert = true
            }
        }
        for p in &mut self.items {
            if p.pending() && p.is_due(now) {
                p.notified = p.remind_at;
                alert = true
            }
        }
        alert
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn resume_and_fire_once() {
        let mut d = Data::default();
        for q in ["25m tea", "note gate 12", "todo call mum tomorrow 4pm"] {
            submit(q, &mut d, |_| panic!());
        }
        let mut d: Data = serde_json::from_slice(&serde_json::to_vec(&d).unwrap()).unwrap();
        assert_eq!(d.items[1].title, "gate 12");
        assert_eq!(d.items[0].title, "call mum");
        assert_eq!(d.timers[0].name, "tea");
        let end = d.timers[0].end.unwrap();
        assert!(d.fire(end));
        assert!(!d.fire(end));
        let reminder = d.items[0].remind_at.unwrap();
        assert!(d.fire(reminder));
        assert!(!d.fire(reminder));
    }
    #[test]
    fn tools_dont_create_tasks() {
        let mut d = Data::default();
        assert_eq!(
            submit("17*23", &mut d, |_| panic!()).as_deref(),
            Some("391")
        );
        submit("example.com", &mut d, |url| {
            assert_eq!(url, "https://example.com");
            true
        });
        submit("study 25/5x4 maths", &mut d, |_| panic!());
        assert!(d.timers[0].study.is_some());
        assert!(d.items.is_empty());
    }
}

#[test]
fn recurring_timers_survive_restart_and_skip_missed_intervals() {
    let mut d = Data::default();
    submit("timer daily 9:00 standup", &mut d, |_| panic!());
    submit("every 45m stretch", &mut d, |_| panic!());
    let mut d: Data = serde_json::from_slice(&serde_json::to_vec(&d).unwrap()).unwrap();
    assert_eq!(d.timers[1].daily.unwrap().hour, 9);
    assert_eq!(d.timers[0].name, "stretch");
    let end = d.timers[0].end.unwrap();
    assert!(d.fire(end + chrono::Duration::minutes(50)));
    assert_eq!(d.timers[0].end, Some(end + chrono::Duration::minutes(90)));
}
