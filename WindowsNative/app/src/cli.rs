//! Reads use the same snapshots as the island. Only its UI thread mutates data.
use super::*;
use std::{cell::RefCell, collections::VecDeque};
use windows::Win32::System::Console::{AttachConsole, ATTACH_PARENT_PROCESS};
pub const READY: u32 = WM_APP + 32;
const TAG: usize = 0x4e4f4f4b;
const HELP: &str = "Nook timer 25m tea | timer repeat 45m stretch | timer daily 9:00 standup
Nook timer study 25/5x4 maths | plan add call mum tomorrow 4pm | plan note Gate 12
Nook timer list | plan list | plan notes | book status | live list | stats  [--json]
Nook live island notch|indent|pill|dot|dynamic | settings | notch";
pub enum Request {
    Add(String),
    Shape(Shape),
    Settings,
    Home,
}
thread_local! {static REQUESTS:RefCell<VecDeque<Request>>=const {RefCell::new(VecDeque::new())};}
pub fn pop() -> Option<Request> {
    REQUESTS.with_borrow_mut(|q| q.pop_front())
}
fn parse(s: &str) -> Option<Request> {
    if s.len() > 4096 || s.chars().any(char::is_control) {
        return None;
    }
    if s == "settings" {
        return Some(Request::Settings);
    }
    if s == "notch" {
        return Some(Request::Home);
    }
    if let Some(shape) = s.strip_prefix("live island ") {
        return Some(Request::Shape(match shape {
            "pill" => Shape::Pill,
            "dynamic" => Shape::Dynamic,
            "dot" => Shape::Dot,
            "indent" => Shape::Indent,
            "notch" => Shape::Notch,
            _ => return None,
        }));
    }
    let line = if let Some(t) = s.strip_prefix("plan add ") {
        format!("todo {t}")
    } else if let Some(t) = s.strip_prefix("plan note ") {
        format!("note {t}")
    } else if let Some(t) = s.strip_prefix("timer study ") {
        format!("study {t}")
    } else if s.starts_with("timer ") {
        s.to_owned()
    } else {
        return None;
    };
    match command::parse(&line, &[], &Local::now())? {
        Command::Timer(..)
        | Command::Daily(..)
        | Command::Repeat(..)
        | Command::Study(..)
        | Command::Note(..) => {}
        Command::Todo(..) if line.starts_with("todo ") => {}
        _ => return None,
    }
    Some(Request::Add(line))
}
pub unsafe fn accept(h: HWND, l: LPARAM) -> LRESULT {
    let Some(pkt) = (l.0 as *const COPYDATASTRUCT).as_ref() else {
        return LRESULT(0);
    };
    if pkt.dwData != TAG || pkt.cbData > 4096 || pkt.lpData.is_null() {
        return LRESULT(0);
    }
    let data = std::slice::from_raw_parts(pkt.lpData.cast::<u8>(), pkt.cbData as usize);
    let Some(request) = std::str::from_utf8(data).ok().and_then(parse) else {
        return LRESULT(0);
    };
    REQUESTS.with_borrow_mut(|q| {
        if q.len() >= 32 || PostMessageW(Some(h), READY, WPARAM(0), LPARAM(0)).is_err() {
            return LRESULT(0);
        }
        q.push_back(request);
        LRESULT(1)
    })
}
fn read(s: &str) -> Option<serde_json::Value> {
    use serde_json::json;
    Some(match s {
        "live list" => json!(store::load::<Settings>("island")?),
        "book status" => json!(store::load::<std::collections::BTreeMap<String, u32>>(
            "bookmarks"
        )?),
        "timer list" => json!(store::load::<Data>("native")?.timers),
        "stats" => json!(stats().into_iter().map(|r| r.0).collect::<Vec<_>>()),
        "plan list" | "plan notes" => json!(store::load::<Data>("native")?
            .items
            .into_iter()
            .filter(|i| (i.kind == Kind::Note) == (s == "plan notes"))
            .collect::<Vec<_>>()),
        _ => return None,
    })
}
pub fn start() {
    let mut args = std::env::args().skip(1).collect::<Vec<_>>();
    if args.is_empty() {
        return;
    }
    unsafe {
        use windows::Win32::System::Console::{GetStdHandle, STD_OUTPUT_HANDLE};
        if GetStdHandle(STD_OUTPUT_HANDLE).is_err() {
            let _ = AttachConsole(ATTACH_PARENT_PROCESS);
        }
    }
    let json = args.last().is_some_and(|a| a == "--json");
    if json {
        args.pop();
    }
    let s = args.join(" ");
    if matches!(s.as_str(), "help" | "--help" | "-h") {
        println!("{HELP}");
        std::process::exit(0)
    }
    if let Some(value) = read(&s) {
        if json {
            println!("{value}")
        } else {
            println!("{value:#}")
        }
        std::process::exit(0)
    }
    if json || parse(&s).is_none() {
        eprintln!("Invalid command or unreadable data.\n{HELP}");
        std::process::exit(2)
    }
    let find = || unsafe { FindWindowW(w!("NookNativeIsland"), None) };
    if find().is_err() {
        if std::env::current_exe()
            .and_then(|exe| {
                std::process::Command::new(exe)
                    .stdin(std::process::Stdio::null())
                    .stdout(std::process::Stdio::null())
                    .stderr(std::process::Stdio::null())
                    .spawn()
            })
            .is_err()
        {
            std::process::exit(1)
        }
        for _ in 0..100 {
            if find().is_ok() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
    }
    let Ok(h) = find() else { std::process::exit(1) };
    let packet = COPYDATASTRUCT {
        dwData: TAG,
        cbData: s.len() as u32,
        lpData: s.as_ptr().cast_mut().cast(),
    };
    let mut accepted = 0;
    unsafe {
        let _ = SendMessageTimeoutW(
            h,
            WM_COPYDATA,
            WPARAM(0),
            LPARAM(&packet as *const _ as isize),
            SMTO_ABORTIFHUNG,
            3000,
            Some(&mut accepted),
        );
    }
    std::process::exit(if accepted == 1 { 0 } else { 1 })
}
#[test]
fn only_local_nook_commands_are_accepted() {
    for bad in [
        "flick talk",
        "timer nonsense",
        "open https://example.com",
        "live island desk",
        "plan note ",
    ] {
        assert!(parse(bad).is_none(), "{bad}");
    }
    for good in [
        "plan note Gate 12",
        "timer daily 9:00 work",
        "timer repeat 5m tea",
        "timer study 25/5x4 maths",
        "live island dot",
    ] {
        assert!(parse(good).is_some(), "{good}");
    }
}
