//! The tools: what each knows and does. How they look is in `pages`.

pub mod alerts;
pub mod book;
pub mod clipboard;
pub mod flick;
pub mod notices;
pub mod plan;
pub mod remind;
pub mod sync;
pub mod timer;
pub mod tray;
pub mod wisdom;
pub mod words;

use nook_core::Command;

/// What a tool has waiting, for the strip and VoiceOver.
pub fn badge(id: &str) -> Option<String> {
    match id {
        "timer" => timer::badge(),
        "plan" => plan::badge(),
        "book" => book::badge(),
        _ => None,
    }
}

/// A button on a system notification: whose it is, by its kind, then which button, and what it was about.
pub fn answered(kind: &str, action: &str, id: &str) {
    if kind.starts_with("timer")
        && let Ok(id) = id.parse()
    {
        timer::handle(action, id);
    } else if kind.starts_with("plan") {
        plan::perform(&Command::new("plan", action, [id]));
    }
}

/// Something asked for from outside: a command, or a link. Any web page can open a link, so nothing here may send,
/// install, allow or delete what can't be put back.
pub fn perform(c: &Command) {
    let n = crate::notch::notch();
    match (c.tool.as_str(), c.action.as_str()) {
        ("notch", "close") => n.hide(true),
        ("notch", "toggle") => n.toggle(None, false),
        ("notch", "" | "open" | "show") => n.show(None, false, true, None),
        ("say", _) => {
            n.show(None, false, true, None);
            n.begin_line(&c.rest());
            crate::pages::line::commit();
        }
        ("timer", _) => timer::perform(c),
        ("plan", _) => plan::perform(c),
        ("book", _) => book::perform(c),
        ("tray", _) => tray::perform(c),
        ("clipboard", _) => clipboard::perform(c),
        ("flick", _) => flick::perform(c),
        ("notch", page) => n.activate(page, false),
        _ => {}
    }
}

pub fn start() {
    notices::start();
    timer::start();
    plan::start();
    book::start();
    clipboard::start();
    tray::start();
    sync::resume();
    flick::start();
    crate::live::changed();
}
/// Before quitting.
pub fn save() {
    timer::save();
    plan::save();
    crate::reader::save();
    book::save();
    clipboard::save();
    sync::stop();
}
