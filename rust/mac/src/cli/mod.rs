//! `nook …`: the same binary run with arguments. It never starts the app itself: what you ask to see comes from the state
//! files, and what you ask to do is checked here, then handed to the running app as a `nook://` link.
//! It answers 0 when all is well, 1 when the app couldn't be reached and 2 when it couldn't make sense of the words.

pub mod tools;

use nook_core::Command;
use std::process;

pub enum Reply {
    Output(String),
    /// What to say once the app has it, and the command put right when it needs to be.
    Forward(String, Option<Command>),
    Failure(String),
}
use Reply::*;

fn done(message: impl Into<String>) -> Reply {
    Forward(message.into(), None)
}
fn fixed<S: Into<String>>(message: String, cmd: &Command, action: &str, args: impl IntoIterator<Item = S>) -> Reply {
    Forward(message, Some(Command::new(&cmd.tool, action, args)))
}
fn wrong(message: impl Into<String>) -> Reply {
    Failure(message.into())
}

/// Tools the app itself can be told to do things with. The rest can only be read so far, and say so.
const APP: &[&str] = &["notch", "say", "timer", "plan", "book", "clipboard", "tray", "flick"];

pub fn run(args: &[String]) -> u8 {
    let Some(cmd) = Command::from_args(args).filter(|c| !["help", "-h", "--help"].contains(&c.tool.as_str())) else {
        println!("{}", usage());
        return 0;
    };
    let reply = match cmd.tool.as_str() {
        "version" | "--version" => version(&cmd),
        "notch" => open_notch(&cmd),
        "say" => say(&cmd),
        "live" => tools::live(&cmd),
        "weather" => tools::weather(&cmd),
        "tray" => tools::tray(&cmd),
        t => match TOOLS.iter().find(|x| x.id == t) {
            Some(t) => (t.cli)(&cmd),
            None => wrong(format!("Unknown command '{t}'. Run `nook help`.")),
        },
    };
    match reply {
        Output(text) => {
            println!("{text}");
            0
        }
        Failure(text) => {
            eprintln!("{text}");
            2
        }
        Forward(..) if !APP.contains(&cmd.tool.as_str()) => {
            eprintln!("The Rust Nook can’t do that yet. It can show it: see nook help.");
            2
        }
        Forward(text, corrected) => forward(&corrected.unwrap_or(cmd), &text),
    }
}

/// By way of macOS, which starts Nook if it isn't open. Named by its identifier, so the link never lands in the Swift app.
fn forward(cmd: &Command, message: &str) -> u8 {
    let sent = process::Command::new("/usr/bin/open").args(["-g", "-b", "app.nook.NookRust", &cmd.url()]).status();
    match sent {
        Ok(s) if s.success() => {
            if !message.is_empty() {
                println!("{message}");
            }
            0
        }
        Ok(_) => {
            eprintln!("Couldn't reach Nook. Is it in Applications?");
            1
        }
        Err(e) => {
            eprintln!("Couldn't reach Nook: {e}");
            1
        }
    }
}

/// Opens it, on a page if you name one that is here.
fn open_notch(cmd: &Command) -> Reply {
    use crate::notch::strip;
    let known = |a: &str| {
        ["", "show", "open", "toggle", "home", "all", "task", "note", "today"].contains(&a) || strip::made(a).is_some()
    };
    match cmd.action.as_str() {
        _ if !cmd.args.is_empty() => wrong("Usage: nook notch [show|toggle|close|home|<tool>]"),
        "close" => done("Closed."),
        a if known(a) => done("Opened in the notch."),
        _ => {
            let tools = strip::ALL.iter().filter(|t| strip::made(t).is_some()).map(|t| format!("|{t}"));
            wrong(format!(
                "Usage: nook notch [show|toggle|close|home|all|task|note|today{}]",
                tools.collect::<String>()
            ))
        }
    }
}

/// Like typing in the notch. Kinds of line that need a tool that isn't here yet are turned down.
fn say(cmd: &Command) -> Reply {
    use nook_core::{
        Calendar, Date,
        quick::{Quick, parse},
    };
    let line = [cmd.action.as_str(), &cmd.rest()].join(" ");
    match parse(&line, &[], &[], Date::now(), &Calendar::here()) {
        Some(
            Quick::Timer(..)
            | Quick::Study(_)
            | Quick::Note(_)
            | Quick::Remember(_)
            | Quick::Todo(..)
            | Quick::About(_),
        ) => fixed("Done.".into(), cmd, "line", [line.trim()]),
        _ => wrong("Usage: nook say <25m tea | study maths 25/5x4 | call mum tomorrow 4pm>"),
    }
}

fn version(cmd: &Command) -> Reply {
    let v = env!("CARGO_PKG_VERSION");
    Output(if cmd.json { nook_core::json::text(&serde_json::json!({ "nook": v })) } else { v.into() })
}

struct Tool {
    id: &'static str,
    cli: fn(&Command) -> Reply,
    usage: &'static [&'static str],
}

/// In the order `nook help` has them.
const TOOLS: &[Tool] = &[
    Tool {
        id: "timer",
        cli: tools::timer,
        usage: &[
            "nook timer <25m|1h30|90s|3:30pm> [name]   start a timer",
            "nook timer list [--json]                  running timers",
            "nook timer pause|resume|restart|stop <id|name|all>",
            "nook timer repeat <45m> [name]            repeat forever",
            "nook timer daily <9:00> [name]            every day at a time",
            "nook timer study [25/5x4] [subject]       rounds of focus with breaks; skip <name> goes on early",
            "nook timer studied [--json]               what you studied today",
            "nook timer open                           show timers",
        ],
    },
    Tool {
        id: "book",
        cli: tools::book,
        usage: &[
            "nook book [status] [--json]               current book and page",
            "nook book list [--json]                   recent books",
            "nook book open <file.pdf>                 read a PDF (keeps its place)",
            "nook book add <file.pdf> [page]           add to the library without opening",
            "nook book toggle|show|close               show or hide the reader",
            "nook book page <n>                        jump to a page",
            "nook book next|prev                       switch to the next book on the shelf (or swipe the tile)",
            "nook book shelf [list] [--json]           the up-to-6 books a swipe moves between",
            "nook book shelf add|remove <title>        put a book on the shelf, or take it off",
            "nook book shelf move <title> <1-6>        change its place",
        ],
    },
    Tool {
        id: "plan",
        cli: tools::plan,
        usage: &[
            "nook plan [todos|notes] [--json]          list",
            "nook plan add <text>                      add a to-do; 'tomorrow 4pm', 'in 20m' become a reminder",
            "nook plan note <text>                     add a note",
            "nook plan done|start|revised|remove <id or title>",
            "nook plan today [--json]                  what is late or due today",
            "nook plan about [tomorrow 4pm]            remind me about the page, file or app in front",
            "nook plan remind <id or title> <when|off> set or clear a reminder",
            "nook plan remember|pin <id or title>      notes: bring back at 1, 3, 7, 14, 30 days; pin to top",
        ],
    },
    Tool {
        id: "speak",
        cli: tools::speak,
        usage: &[
            "nook speak [status] [--json]              schedule and answer count",
            "nook speak history [--json]               your answers and their polished versions",
        ],
    },
    Tool {
        id: "wisdom",
        cli: tools::wisdom,
        usage: &[
            "nook wisdom [status] [--json]             schedule and line counts",
            "nook wisdom today                         the line of the day",
            "nook wisdom list [books] [--json]         lines you kept (or found in your books)",
        ],
    },
    Tool {
        id: "clipboard",
        cli: tools::clipboard,
        usage: &[
            "nook clipboard [open|list|search <words>|copy <n>|clear|on|off]  clipboard history",
            "nook clipboard text|colour              copy words or a colour from the screen",
        ],
    },
    Tool {
        id: "awake",
        cli: tools::awake,
        usage: &["nook awake status [--json]                see whether you are keeping it awake"],
    },
    Tool {
        id: "float",
        cli: tools::float,
        usage: &["nook float list [--json]                 floating windows, numbered"],
    },
    Tool {
        id: "flick",
        cli: tools::flick,
        usage: &[
            "nook flick [status] [--json]              Is Flick there, open, and shown in the notch",
            "nook flick on|off                        Show Flick in the notch, or leave it in its own window",
            "nook flick ask open my downloads         Put words in Flick’s box. You press Return to send them",
            "nook flick open|stop|quit                Type to it, stop the task, or quit it",
            "nook flick unused 1h                     Quit after this long without use: 1h, never",
        ],
    },
    Tool { id: "inbox", cli: tools::inbox, usage: &["nook inbox people [--json]                people you write to"] },
];

fn usage() -> String {
    let tools: Vec<String> = TOOLS.iter().flat_map(|t| t.usage).map(|l| format!("  {l}")).collect();
    let tools = tools.join("\n");
    let kept = crate::folder().to_string_lossy().replace(&*crate::home().to_string_lossy(), "~");
    format!(
        "\
nook — control Nook

Usage:
{tools}
  nook notch [show|toggle|close|home|all|<tool>]   open the notch, or a page of it
  nook say <anything>                       like typing in the notch: 25m tea, a to-do
  nook tray [list|add <file…>|remove <name>|clear|share [off]]  files kept in the tray
  nook live [list] [--json]                 what shows by the camera while the notch is closed
  nook weather list [--json]                weather for the week
  nook version [--json]                     Nook's version
  nook help

Add --json to any read for machine-readable output.
State files: {kept}/<tool>.json"
    )
}
