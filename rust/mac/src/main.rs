//! Nook for macOS. Run with arguments it is the `nook` command; run by itself it is the app.

mod app;
mod apps;
mod ax;
#[cfg(feature = "check")]
mod check;
mod cli;
mod clip;
mod live;
#[allow(dead_code)] // As above.
mod notch;
#[allow(dead_code)] // Parts for the tools that come next.
mod pages;
mod prefs;
mod reader;
mod tools;
#[allow(dead_code)] // As above.
mod ui;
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
    if args.first().is_some_and(|a| a == "--check-build") {
        if cfg!(feature = "check") {
            println!("Nook check");
            return ExitCode::SUCCESS;
        }
        return ExitCode::FAILURE;
    }
    // Check again at launch in case the program changed after the probe.
    if args.first().is_some_and(|a| a == "--check-run") {
        if !cfg!(feature = "check")
            || ["NOOK_DATA", "NOOK_PREFS"].iter().any(|k| env::var_os(k).is_none_or(|v| v.is_empty()))
        {
            return ExitCode::FAILURE;
        }
        app::run();
        return ExitCode::SUCCESS;
    }
    // Opened by itself, or by macOS with something of its own to say.
    if args.is_empty() || args[0].starts_with("-NS") || args[0].starts_with("-psn") {
        app::run();
        return ExitCode::SUCCESS;
    }
    if args[0] == tools::words::HELPER {
        let words = args.get(1).and_then(|p| tools::words::helper(p));
        return words.map_or(ExitCode::FAILURE, |w| {
            println!("{w}");
            ExitCode::SUCCESS
        });
    }
    ExitCode::from(cli::run(&args))
}
