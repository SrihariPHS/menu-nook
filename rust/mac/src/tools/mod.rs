//! The tools: what each knows and does. How they look is in `pages`.

use nook_core::Command;

/// What a tool has waiting, for the strip and VoiceOver.
pub fn badge(_id: &str) -> Option<String> {
    None
}

/// Something asked for from outside: a command, or a link. Any web page can open a link, so nothing here may send,
/// install, allow or delete what can't be put back.
pub fn perform(c: &Command) {
    let n = crate::notch::notch();
    match (c.tool.as_str(), c.action.as_str()) {
        ("notch", "close") => n.hide(true),
        ("notch", "toggle") => n.toggle(None, false),
        ("notch", "" | "open" | "show") => n.show(None, false, true, None),
        ("notch", page) => n.activate(page, false),
        _ => {}
    }
}

pub fn start() {}
/// Before quitting.
pub fn save() {}
