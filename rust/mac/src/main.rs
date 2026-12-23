//! Nook for macOS. Run with arguments it is the `nook` command; run by itself it is the app.

mod cli;
mod prefs;
mod when;

use std::{env, path::PathBuf, process::ExitCode};

/// Where Nook keeps its files. Its own folder, never the Swift app's, unless `NOOK_DATA` says so.
pub fn folder() -> PathBuf {
    if let Some(f) = env::var_os("NOOK_DATA").filter(|f| !f.is_empty()) {
        return f.into();
    }
    home().join("Library/Application Support/NookRust")
}

pub fn home() -> PathBuf {
    env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| "/".into())
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args_os().skip(1).map(|a| a.to_string_lossy().into_owned()).collect();
    ExitCode::from(cli::run(&args))
}
