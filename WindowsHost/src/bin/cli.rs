//! `nook` in a terminal. Nook itself is a window app, which a terminal doesn't wait for, so this one starts it with the same
//! words, lets it print here, and ends with the number it gave.
#![cfg_attr(not(windows), allow(unused))]
fn main() {
    let exe = std::env::current_exe().ok().and_then(|e| e.parent().map(|d| d.join("Nook.exe")));
    let mut words: Vec<_> = std::env::args_os().skip(1).collect();
    if words.is_empty() {
        words.push("help".into());
    }
    let done = exe.and_then(|e| std::process::Command::new(e).args(words).status().ok());
    match done {
        Some(s) => std::process::exit(s.code().unwrap_or(1)),
        None => {
            eprintln!("Nook.exe isn’t beside nook.com. Install Nook again.");
            std::process::exit(1)
        }
    }
}
