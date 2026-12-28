//! Ported from PlanTests, PlanSyncTests, QuickCommandTests, PeopleTests and MeetingLinkTests.
use nook_core::{
    Calendar, Date,
    link::Link,
    meeting,
    people::{self, PeopleState, Person, Service},
    plan::{self, Kind, PlanItem, PlanState, RemindWhen},
    plan_sync::{self, EventStep, LinkedEvent, LinkedReminder},
    quick::{self, Quick},
    time::TimeInput,
};

/// Thursday 2026-12-03 14:00 UTC
const NOW: Date = Date(1_796_306_400.0);
fn utc() -> Calendar {
    Calendar::utc()
}
fn at(day: i32, hour: i32, minute: i32) -> Date {
    utc().date(2026, 12, day, hour, minute).unwrap()
}
fn todo(title: &str, remind: Option<Date>, now: Date) -> PlanItem {
    PlanItem::new(Kind::Todo, title, remind, now)
}

#[test]
fn the_add_line() {
    for (line, title, date) in [
        ("call mum tomorrow 4pm", "call mum", at(4, 16, 0)),
        ("fri 9am standup", "standup", at(4, 9, 0)),
        ("pay rent on friday", "pay rent", at(4, 9, 0)),
        ("dinner tonight", "dinner", at(3, 20, 0)),
        ("email boss at 5", "email boss", at(3, 17, 0)),
        // 9:00 has passed: an hour from now.
        ("buy milk today", "buy milk", at(3, 15, 0)),
        ("sat 10am chores", "chores", at(5, 10, 0)),
        // Today's 9:00 is gone: next week.
        ("thu 9am review", "review", at(10, 9, 0)),
        ("meeting at 16:30 tomorrow", "meeting", at(4, 16, 30)),
        ("stretch in 20m", "stretch", at(3, 14, 20)),
        ("call back in 2 hours", "call back", at(3, 16, 0)),
        ("gym tomorrow at 7", "gym", at(4, 7, 0)),
        ("dentist tmrw at 3", "dentist", at(4, 15, 0)),
        ("Call mum, tomorrow, 4pm", "Call mum", at(4, 16, 0)),
    ] {
        assert_eq!(plan::parse_line(line, NOW, &utc()), (title.into(), Some(date)), "{line}");
    }
    for line in ["read 20 pages", "put it in 2 boxes", "SAT prep", "sun cream", "chapter 3", "todays plan"] {
        assert_eq!(plan::parse_line(line, NOW, &utc()), (line.into(), None));
    }
}

#[test]
fn notes_come_back_and_then_stop() {
    let mut note = PlanItem::new(Kind::Note, "Spanish verbs", None, NOW);
    note.start_remembering(NOW, &utc());
    assert_eq!(note.remind_at, Some(at(4, 9, 0)));
    let mut day = at(4, 10, 0);
    for gap in &plan::REMEMBER_DAYS[1..] {
        note.revised(day, &utc());
        assert_eq!(note.remind_at, Some(plan::revise_date(*gap, day, &utc())));
        day = note.remind_at.unwrap();
    }
    note.revised(day, &utc());
    assert_eq!((note.remember, note.remind_at), (None, None));
}

#[test]
fn order_counts_and_finding() {
    let titles = |v: Vec<PlanItem>| v.into_iter().map(|i| i.title).collect::<Vec<_>>();
    let mut later = todo("later", Some(NOW + 7200.0), NOW - 300.0);
    let soon = todo("soon", Some(NOW + 600.0), NOW - 200.0);
    let mut done = todo("done today", None, NOW - 900.0);
    done.toggle_done(NOW - 60.0);
    let mut old = todo("done yesterday", None, NOW - 90_000.0);
    old.toggle_done(NOW - 86_400.0);
    let items = [
        later.clone(),
        soon,
        todo("untimed old", None, NOW - 100.0),
        todo("untimed new", None, NOW - 50.0),
        done,
        old.clone(),
        PlanItem::new(Kind::Note, "a note", None, NOW),
    ];
    let shown = plan::todos(&items, NOW, false, &utc());
    assert_eq!(titles(shown), ["soon", "later", "untimed new", "untimed old", "done today"]);
    assert_eq!(plan::todos(&items, NOW, true, &utc()).len(), 6);
    assert_eq!(plan::stale(&items, NOW, &utc()), [old.id]);
    later.toggle_done(NOW);
    assert_eq!(later.live(), None);

    let mut pinned = PlanItem::new(Kind::Note, "old pinned", None, NOW - 1000.0);
    pinned.pinned = true;
    let notes =
        [PlanItem::new(Kind::Note, "mid", None, NOW - 500.0), PlanItem::new(Kind::Note, "fresh", None, NOW), pinned];
    assert_eq!(titles(plan::notes(&notes)), ["old pinned", "fresh", "mid"]);

    let (a, b) = (todo("Call mum", None, NOW), todo("Call the bank", None, NOW));
    let list = [a.clone(), b.clone()];
    let find = |q: &str| plan::find(q, &list).map(|i| i.id);
    assert_eq!((find("call mum"), find("call the"), find("")), (Some(a.id), Some(b.id), None));
    assert_eq!(find(&b.id.to_string()[..6]), Some(b.id));
}

#[test]
fn badge_and_what_comes_next() {
    let mut due = todo("today", Some(NOW + 3600.0), NOW);
    let tomorrow = todo("tomorrow", Some(NOW + 86_400.0), NOW);
    let mut note = PlanItem::new(Kind::Note, "revise", Some(NOW - 60.0), NOW);
    note.remember = Some(0);
    let items = [due.clone(), tomorrow.clone(), note.clone()];
    assert_eq!(plan::badge_count(&items, NOW, &utc()), 2);
    assert_eq!(plan::next_fire(&items), Some(NOW - 60.0));
    note.notified = note.remind_at;
    assert_eq!(plan::next_fire(&[due.clone(), tomorrow, note]), Some(NOW + 3600.0));
    due.notified = due.remind_at;
    due.snooze(600.0, NOW);
    assert_eq!(due.pending(), Some(NOW + 600.0));
}

#[test]
fn a_file_with_little_in_it_opens() {
    let json =
        r#"{"items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"hi","steps":null,"about":{"odd":1}}]}"#;
    let s: PlanState = serde_json::from_str(json).unwrap();
    assert_eq!((s.items[0].kind, s.items[0].steps.len(), &s.items[0].about), (Kind::Todo, 0, &None));
}

#[test]
fn when_to_be_reminded() {
    let sunday = at(6, 10, 0);
    assert_eq!(RemindWhen::Monday.date(sunday, &utc()), at(7, 9, 0));
    assert_eq!(RemindWhen::Monday.date(at(7, 8, 0), &utc()), at(14, 9, 0));
    assert_eq!(RemindWhen::Evening.date(NOW, &utc()), at(3, 18, 0));
    assert_eq!(RemindWhen::Tomorrow.date(NOW, &utc()), at(4, 9, 0));
    assert_eq!(RemindWhen::offered(at(3, 17, 0), &utc()).len(), 3);
}

#[test]
fn reminders_and_calendar_agree() {
    let linked = |id: &str, title: &str, edited: Date| {
        let mut i = todo(title, None, edited);
        i.reminder_id = Some(id.into());
        i
    };
    let remote = |id: &str, title: &str, modified: Date| LinkedReminder {
        id: id.into(),
        title: title.into(),
        modified: Some(modified),
        ..LinkedReminder::default()
    };
    let items = [
        todo("new here", None, NOW),
        linked("same", "same", NOW),
        linked("theirs", "old words", NOW - 100.0),
        linked("ours", "new words", NOW),
        linked("gone", "deleted there", NOW),
    ];
    let there = [
        remote("same", "same", NOW),
        remote("theirs", "their words", NOW),
        remote("ours", "old words", NOW - 100.0),
        remote("fresh", "made there", NOW),
        LinkedReminder { done: Some(NOW), ..remote("finished", "done there", NOW) },
    ];
    let out = plan_sync::reminders(&items, &there);
    let titles: Vec<&str> = out.items.iter().map(|i| i.title.as_str()).collect();
    assert_eq!(titles, ["new here", "same", "their words", "new words", "made there"]);
    assert_eq!(out.push, [items[0].id, items[3].id]);
    assert!(out.changed);

    let mut timed = todo("t", Some(NOW), NOW);
    assert_eq!(plan_sync::event(&timed, None), EventStep::Write);
    timed.event_id = Some("e".into());
    assert_eq!(plan_sync::event(&timed, None), EventStep::DropTime);
    let event = |start: Date, m: Date| Some(LinkedEvent { start, modified: Some(m) });
    assert_eq!(plan_sync::event(&timed, event(NOW + 30.0, NOW)), EventStep::None);
    assert_eq!(plan_sync::event(&timed, event(NOW + 900.0, NOW + 1.0)), EventStep::TakeTime(NOW + 900.0));
    assert_eq!(plan_sync::event(&timed, event(NOW + 900.0, NOW - 1.0)), EventStep::Write);
    timed.remind_at = None;
    assert_eq!(plan_sync::event(&timed, None), EventStep::Remove);
}

#[test]
fn a_typed_line() {
    let tools: Vec<(String, String)> = ["timer", "clipboard", "float"].map(|t| (t.into(), t.into())).into();
    let now = Date(1_797_000_000.0);
    let parse = |s: &str| quick::parse(s, &tools, &[], now, &utc());
    let timer = |t: f64, n: &str| Some(Quick::Timer(TimeInput::Duration(t), n.into()));
    assert_eq!(parse("25m tea"), timer(1500.0, "tea"));
    assert_eq!(parse("25"), timer(1500.0, ""));
    assert_eq!(parse("timer 10"), timer(600.0, ""));
    assert_eq!(parse("clip"), Some(Quick::Tool("clipboard".into())));
    assert_eq!(parse("timer"), Some(Quick::Tool("timer".into())));
    assert_eq!(parse("note Spanish verbs"), Some(Quick::Note("Spanish verbs".into())));
    assert_eq!(parse("  "), None);
    assert!(matches!(parse("https://x.com/home"), Some(Quick::Link(_))));
    assert_eq!(parse("3 eggs"), Some(Quick::Todo("3 eggs".into(), None)));
    assert_eq!(parse("float idea for essay"), Some(Quick::Todo("float idea for essay".into(), None)));
    assert!(matches!(parse("call mum tomorrow 4pm"), Some(Quick::Todo(t, Some(_))) if t == "call mum"));
    let fact = "ephemeral: lasting a short time";
    assert_eq!(parse(&format!("remember {fact}")), Some(Quick::Remember(fact.into())));
    assert_eq!(parse("Remember to call mum"), Some(Quick::Todo("Remember to call mum".into(), None)));
    assert_eq!(parse("study chemistry"), Some(Quick::Study("chemistry".into())));
    assert!(matches!(parse("study for the test tomorrow"), Some(Quick::Todo(..))));
    assert_eq!(parse("remind me about this in 20m"), Some(Quick::About("in 20m".into())));
}

#[test]
fn how_to_reach_someone() {
    use Service::*;
    for (raw, on, want) in [
        ("0412 345 678", Whatsapp, "+61412345678"),
        ("+44 7700 900123", Whatsapp, "+447700900123"),
        ("0044 7700 900123", Messages, "+447700900123"),
        ("ana@example.com", Messages, "ana@example.com"),
        ("@ana.b", Instagram, "ana.b"),
        ("https://www.instagram.com/ana.b/", Instagram, "ana.b"),
        ("https://t.me/ana", Telegram, "ana"),
        ("ana@school.edu", Teams, "ana@school.edu"),
        ("https://discord.com/channels/@me/123", Link, "https://discord.com/channels/@me/123"),
    ] {
        assert_eq!(people::handle(raw, on, Some("AU")).as_deref(), Some(want), "{raw}");
    }
    for (raw, on) in [
        ("mum", Whatsapp),
        ("12", Messages),
        ("ana", Email),
        ("two words", Instagram),
        ("", Telegram),
        ("hello", Link),
        ("file:///etc/hosts", Link),
        ("javascript://x", Link),
    ] {
        assert_eq!(people::handle(raw, on, Some("AU")), None, "{raw}");
    }
    let phone = |n: &str, r: Option<&str>| people::phone(n, r).unwrap();
    assert_eq!(phone("(02) 9000 1234", Some("AU")), "+61290001234");
    assert_eq!(phone("06 1234 5678", Some("IT")), "+390612345678");
    assert_eq!(phone("212 555 0100", Some("US")), "+12125550100");
    assert_eq!(phone("555 0100", None), "5550100");
    assert!(people::same("+61 412 345 678", "0412345678") && people::same("Ana@Example.com", "ana@example.com"));
    assert!(!people::same("+61412345678", "+61412345679"));
}

#[test]
fn links_to_a_chat() {
    use Service::*;
    let links = |s: Service, h: &str, t: &str| people::links(&Person::new("Ana", s, h), t);
    let (app, web) = links(Whatsapp, "+61412345678", "be there at 5 & bring £5+");
    assert_eq!(app.unwrap(), "whatsapp://send?phone=61412345678&text=be%20there%20at%205%20%26%20bring%20%C2%A35%2B");
    assert!(web.unwrap().starts_with("https://web.whatsapp.com/send?"));
    assert_eq!(links(Telegram, "ana", "hi").0.unwrap(), "tg://resolve?domain=ana&text=hi");
    assert_eq!(links(Telegram, "+61412345678", "").0.unwrap(), "tg://resolve?phone=61412345678");
    assert_eq!(links(Instagram, "ana", "").1.unwrap(), "https://ig.me/m/ana");
    assert_eq!(links(Teams, "ana@s.edu", "hi").0.unwrap(), "msteams:/l/chat/0/0?users=ana%40s.edu&message=hi");
    assert_eq!(links(Messages, "+61412345678", "").0.unwrap(), "imessage://+61412345678");
    assert_eq!(links(Email, "ana@s.edu", "hi").0.unwrap(), "mailto:ana@s.edu?body=hi");
    assert!(links(Link, "https://discord.com/channels/@me/1", "").1.is_some());
    assert!(links(Link, "discord://-/channels/@me/1", "").0.is_some());
}

#[test]
fn finding_people() {
    use Service::*;
    let all = [("Mum", Messages), ("Sam Lee", Whatsapp), ("Sam Lee Work", Teams), ("Jo", Messages)]
        .map(|(n, s)| Person::new(n, s, "1"));
    let find = |l: &str| people::find(l, &all).map(|(p, t)| (p.name.as_str(), t));
    assert_eq!(find("mum running late"), Some(("Mum", "running late".into())));
    assert_eq!(find("Sam Lee Work: hi"), Some(("Sam Lee Work", "hi".into())));
    assert_eq!((find("sam hi"), find("jonas hi")), (None, None));
    assert_eq!(find("mum"), Some(("Mum", String::new())));
    let parse = |l: &str| quick::parse(l, &[], &all, NOW, &utc());
    assert_eq!(parse("text mum on my way"), Some(Quick::Message(all[0].id, "on my way".into())));
    // Nobody by that name: a to-do, as ever.
    assert_eq!(parse("text dentist tomorrow"), Some(Quick::Todo("text dentist".into(), Some(at(4, 9, 0)))));
    assert!(serde_json::from_str::<PeopleState>("{}").unwrap().people.is_empty());
}

#[test]
fn unread_counts() {
    let badge = ["3", "•", "", "1,204", "0"].map(people::unread_badge);
    assert_eq!(badge, [Some(3), Some(1), None, Some(1204), None]);
    let titles = ["(3) WhatsApp", "Inbox (12) - me@mail.com", "WhatsApp", "Song (Live)", "(0) X", "Inbox (1,204)"];
    assert_eq!(titles.map(people::unread_title), [Some(3), Some(12), None, None, None, Some(1204)]);
}

#[test]
fn words_out_of_a_message() {
    let archived =
        |head: &[u8], words: &[u8]| [b"streamtyped NSString\x01\x94\x84\x01+", head, words, b"\x86"].concat();
    assert_eq!(people::message_text(&archived(&[5], b"hello")).as_deref(), Some("hello"));
    let long = vec![b'a'; 300];
    assert_eq!(people::message_text(&archived(&[0x81, 44, 1], &long)).unwrap().len(), 300);
    assert_eq!(people::message_text(&archived(&[200], b"short")), None);
    assert_eq!(people::message_text(b"nothing here"), None);
    assert_eq!(people::message_date(600_000_000_000_000_000), people::message_date(600_000_000));
}

#[test]
fn the_link_that_joins_a_call() {
    let find = |t: &[Option<&str>]| meeting::find(t).map(|l: Link| l.host);
    let zoom = Some("Join here: https://us02web.zoom.us/j/8123456789?pwd=abc.");
    assert_eq!(find(&[None, Some(""), zoom]).as_deref(), Some("us02web.zoom.us"));
    for yes in [
        "https://meet.google.com/abc-defg-hij",
        "Notes <https://teams.microsoft.com/l/meetup-join/19%3ameeting/0>",
        "https://facetime.apple.com/join#v=1&p=abc",
        "https://school.webex.com/meet/teacher",
    ] {
        assert!(find(&[Some("Room 4"), Some(yes)]).is_some(), "{yes}");
    }
    let own_first = meeting::find(&[Some("https://zoom.us/j/1"), Some("https://meet.google.com/abc-defg-hij")]);
    assert_eq!(own_first.unwrap().path, "/j/1");
    for no in [
        "https://zoom.us/pricing",
        "https://example.com/zoom.us/j/1",
        "https://zoom.us.example.com/j/1",
        "http://zoom.us/j/1",
        "https://me@zoom.us/j/1",
        "https://meet.google.com",
        "Lunch at 1",
        "https://notzoom.us/j/1",
    ] {
        assert_eq!(find(&[Some(no)]), None, "{no}");
    }
}
