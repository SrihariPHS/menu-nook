//! The Rust half of scripts/compare-core.sh. The questions and the way answers are written match compare/main.swift.
use nook_core::{
    Calendar, Command, Date, Uuid,
    awake::Schedule,
    book::BookRecord,
    clip::TextStyle,
    first_days, float, fmt,
    link::{self, Link, Place, Site},
    meeting, on_demand,
    people::{self, Person, Service},
    plan::{self, RemindWhen},
    quick::{self, Quick},
    search, sky, speak, sum,
    time::{Clock, TimeInput},
    timer::StudyPlan,
    wisdom,
};
use serde::{Serialize, de::DeserializeOwned};
use std::{collections::BTreeSet, fs, io, path::Path};

const NOW: Date = Date(1_796_306_400.125);

fn show(d: Option<Date>) -> String {
    d.map_or("-".into(), |d| ((d.0 * 1000.0).round() as i64).to_string())
}
fn input(t: TimeInput) -> String {
    match t {
        TimeInput::Duration(s) => format!("d{}", s as i64),
        TimeInput::Clock(c) => format!("c{}:{}{}", c.hour, c.minute, if c.ambiguous { "?" } else { "" }),
    }
}
fn or_dash(s: Option<impl ToString>) -> String {
    s.map_or("-".into(), |s| s.to_string())
}

fn answer(line: &str, cal: &Calendar, tools: &[(String, String)], people: &[Person]) -> String {
    let (title, at) = plan::parse_line(line, NOW, cal);
    let (study, subject) = StudyPlan::parse(line);
    let pasted = link::pasted(line);
    let site = |l: &Link| Site::of(l).map_or("-", Site::id);
    let on = |s: Service| or_dash(people::handle(line, s, Some("AU")));
    let names = ["Timer", "Clipboard", "Visual Studio Code", "Café Déjà", "WhatsApp", "Call mum tomorrow"];
    let out = [
        or_dash(TimeInput::parse(line).map(|t| format!("{}={}", input(t), show(Some(t.end(NOW, cal)))))),
        or_dash(TimeInput::parse_leading(line).map(|(t, n)| format!("{}|{n}", input(t)))),
        format!("{title}@{}", show(at)),
        format!("{}/{}x{}|{subject}", study.focus as i64, study.rest as i64, study.rounds),
        match quick::parse(line, tools, people, NOW, cal) {
            None => "-".into(),
            Some(Quick::Timer(t, n)) => format!("timer {} {n}", input(t)),
            Some(Quick::Link(l)) => format!("link {}", l.host),
            Some(Quick::Tool(t)) => format!("tool {t}"),
            Some(Quick::Note(n)) => format!("note {n}"),
            Some(Quick::Remember(n)) => format!("remember {n}"),
            Some(Quick::Todo(t, at)) => format!("todo {t}@{}", show(at)),
            Some(Quick::About(t)) => format!("about {t}"),
            Some(Quick::Study(t)) => format!("study {t}"),
            Some(Quick::Message(id, t)) => {
                format!("message {}|{t}", people.iter().find(|p| p.id == id).map_or("", |p| &p.name))
            }
        },
        or_dash(
            pasted.map(|l| format!("{} {} {} {}", l.host, site(&l), or_dash(l.youtube_id()), l.looks_like_video())),
        ),
        match link::entry(line) {
            None => "-".into(),
            Some(Place::File(_)) => "file".into(),
            Some(Place::Web(l)) => l.host,
        },
        or_dash(sum::answer(line).map(sum::text)),
        names.map(|n| or_dash(search::score(line, n, &["pomodoro", "copies"]))).join(","),
        or_dash(on_demand::minutes(line)),
        [Service::Messages, Service::Whatsapp, Service::Telegram, Service::Instagram, Service::Email].map(on).join(","),
        [people::unread_badge(line), people::unread_title(line)].map(or_dash).join(","),
        Command::new("say", line, [line]).url(),
        TextStyle::ALL.map(|s| s.apply(line)).join("¦"),
        format!("{}¦{}¦{}", wisdom::clean(line), wisdom::key(line), BookRecord::title(Some(line), "f")),
        or_dash(meeting::find(&[Some(line)]).map(|l| l.host)),
    ];
    out.map(|o| o.replace('\n', "⏎")).join("\t")
}

/// Read and written again, it has to be the very same file.
fn same<T: Serialize + DeserializeOwned>(path: &Path) -> Result<(), String> {
    let had = fs::read_to_string(path).map_err(|e| e.to_string())?;
    let value: T = serde_json::from_str(&had).map_err(|e| e.to_string())?;
    let now = nook_core::json::text(&value);
    if now == had {
        return Ok(());
    }
    let differ = had.lines().zip(now.lines()).find(|(a, b)| a != b);
    Err(format!("{differ:?} ({} and {} bytes)", had.len(), now.len()))
}

fn files(folder: &str) -> bool {
    let (mut good, mut read) = (true, 0);
    let mut all: Vec<_> =
        fs::read_dir(folder).expect("the folder of files").map(|e| e.expect("a file").path()).collect();
    all.sort();
    for p in all.iter().filter(|p| p.extension().is_some_and(|e| e == "json")) {
        let name = p.file_stem().unwrap_or_default().to_string_lossy().into_owned();
        let got = match name.strip_suffix("-empty").unwrap_or(&name) {
            "timer" => same::<Vec<nook_core::timer::NookTimer>>(p),
            "study" => same::<nook_core::timer::StudyLog>(p),
            "plan" => same::<plan::PlanState>(p),
            "clipboard" => same::<nook_core::clip::ClipHistory>(p),
            "book" => same::<nook_core::book::BookState>(p),
            "awake" => same::<nook_core::awake::AwakeState>(p),
            "speak" => same::<speak::SpeakState>(p),
            "wisdom" => same::<wisdom::WisdomState>(p),
            "float" => same::<float::FloatState>(p),
            "typed" => same::<search::Habits>(p),
            "people" => same::<people::PeopleState>(p),
            "tray" => same::<nook_core::tray::FileTray>(p),
            "share" => same::<nook_core::share::TrayShare>(p),
            "weather" => same::<sky::Saved>(p),
            _ => {
                println!("{name}: unknown state file");
                good = false;
                continue;
            }
        };
        println!("{name}: {}", got.as_ref().map_or_else(Clone::clone, |()| "the same".into()));
        good &= got.is_ok();
        read += 1;
    }
    // Nothing to compare isn't the same as nothing wrong.
    println!("{read} recognised state files");
    good && read > 0
}

fn tables(cal: &Calendar) {
    for p in speak::prompts() {
        let t = p.topic;
        println!("{}\t{}\t{}\t{}\t{}\t{}", p.id, t.id(), t.label(), t.symbol(), p.text, p.phrases.join("|"));
    }
    let all = wisdom::classics();
    for l in &all {
        println!("{}\t{}\t{}", l.id, l.text, l.source);
    }
    for d in 0..400 {
        let l = wisdom::of_the_day(&all, &BTreeSet::new(), NOW + f64::from(d) * 86_400.0 + 43_200.0, cal);
        println!("{}", l.map_or("-", |l| &l.id));
    }
    let hours = Schedule { on: true, days: [1, 3, 7].into(), from: 120, to: 150 };
    for h in 0..900 {
        let at = NOW + f64::from(h) * 40_000.0;
        let night = TimeInput::Clock(Clock { hour: 2, minute: 30, ambiguous: false });
        let row = [
            Some(cal.start_of_day(at)),
            Some(plan::revise_date(3, at, cal)),
            Some(night.end(at, cal)),
            hours.next_change(at, cal),
            Some(RemindWhen::Monday.date(at, cal)),
            first_days::next(h % 7, at, cal),
        ];
        println!("{}", row.map(show).join(" "));
    }
    for c in 0..100 {
        println!("{} {}", sky::words(c), sky::symbol(c, c % 2 == 0));
    }
    for i in 0..537 {
        let s = f64::from(i) * 37.3;
        let words =
            [fmt::short(s), fmt::clock(s), fmt::minutes(s), float::video_time(s), float::video_rate(s / 1000.0)];
        println!("{}", words.join(" "));
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cal = Calendar::named("Australia/Sydney").expect("time zones");
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["files", folder] => {
            if !files(folder) {
                std::process::exit(1);
            }
        }
        ["answers"] => {
            let names =
                ["timer", "book", "plan", "clipboard", "music", "tray", "feeds", "float", "awake", "stats", "speak"];
            let tools = names.map(|n| (n.to_owned(), n.to_owned()));
            let who = [("Mum", Service::Messages), ("Sam Lee", Service::Whatsapp), ("Jo", Service::Email)];
            let people = who.map(|(n, s)| Person { id: Uuid::new(), ..Person::new(n, s, "1") });
            for line in io::stdin().lines().map_while(Result::ok) {
                println!("{}", answer(&line, &cal, &tools, &people));
            }
        }
        ["tables"] => tables(&cal),
        _ => println!("files <folder> | answers | tables"),
    }
}
