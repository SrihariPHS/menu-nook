//! Tandem's host for as long as Nook wants it. Nook starts it when the switch goes on and it leaves when its input closes,
//! which also happens when Nook quits, crashes or is stopped: it can never be left behind.
//!
//! It says one line of JSON whenever something changes, so Nook never has to ask. Everything else goes through Tandem's own
//! address on this computer, with the key in the first line. Nobody else hears that: it is a pipe between the two.
//!
//! Ends with 0 when asked to, 3 when another Tandem is already here, and 1 when it could not start.

use serde_json::{Value, json};
use std::{io::Write, process::exit, sync::Arc, time::Duration};
use tandem_host::{Host, data_dir, input, screen, server, tailnet::Problem};
use tokio::io::AsyncReadExt;

fn main() {
    let Ok(rt) = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
    else {
        exit(1)
    };
    exit(rt.block_on(run()));
}

async fn run() -> i32 {
    // Asked before anything is read or written: the settings belong to whichever Tandem is running.
    if std::net::TcpStream::connect_timeout(
        &([127, 0, 0, 1], server::port()).into(),
        Duration::from_millis(400),
    )
    .is_ok()
    {
        return 3;
    }
    let host = match Host::open(&data_dir()) {
        Ok(h) => h,
        Err(e) => {
            say(&json!({"event": "error", "message": format!("{e:#}")}));
            return 1;
        }
    };
    let served = tokio::select! {
        r = server::serve(host.clone()) => r,
        () = tell(host.clone()) => Ok(()),
        () = closed() => {
            drop_unfinished();
            return 0;
        }
    };
    match served {
        // Lost to another Tandem that was starting at the same moment.
        Err(e)
            if e.downcast_ref::<std::io::Error>()
                .is_some_and(|e| e.kind() == std::io::ErrorKind::AddrInUse) =>
        {
            3
        }
        Err(e) => {
            say(&json!({"event": "error", "message": format!("{e:#}")}));
            1
        }
        Ok(()) => 0,
    }
}

/// Nothing is ever sent this way. It ends when Nook does.
async fn closed() {
    let (mut input, mut bytes) = (tokio::io::stdin(), [0u8; 256]);
    while matches!(input.read(&mut bytes).await, Ok(1..)) {}
}

/// A file still arriving when Nook quits would stay in Downloads, hidden and half there. Tandem clears it up when a transfer
/// fails, but not when it is stopped itself. Only files this program has open right now are looked at.
#[cfg(target_os = "macos")]
fn drop_unfinished() {
    use std::os::unix::ffi::OsStrExt;
    for fd in 3..1024 {
        let mut name = [0u8; libc::PATH_MAX as usize];
        // SAFETY: F_GETPATH writes at most PATH_MAX bytes, ending in a zero, and fails for anything that isn't an open file.
        if unsafe { libc::fcntl(fd, libc::F_GETPATH, name.as_mut_ptr()) } == -1 {
            continue;
        }
        let path = std::path::Path::new(std::ffi::OsStr::from_bytes(
            name.split(|b| *b == 0).next().unwrap_or_default(),
        ));
        let ours = path
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.starts_with(".tandem-") && n.ends_with(".part"));
        if ours {
            let _ = std::fs::remove_file(path);
        }
    }
}
#[cfg(not(target_os = "macos"))]
fn drop_unfinished() {}

fn say(v: &Value) {
    let mut out = std::io::stdout().lock();
    // Nook has gone, and its end of the input closes with it.
    let _ = writeln!(out, "{v}").and_then(|()| out.flush());
}

async fn tell(host: Arc<Host>) {
    let mut changes = host.changes();
    // Once it answers, not before: Nook opens its page as soon as it hears this.
    while std::net::TcpStream::connect(("127.0.0.1", server::port())).is_err() {
        tokio::time::sleep(Duration::from_millis(15)).await;
    }
    say(
        &json!({"event": "ready", "port": server::port(), "key": host.store.admin_token(), "id": host.store.id()}),
    );
    let mut before = Value::Null;
    loop {
        changes.borrow_and_update();
        let now = state(&host);
        if now != before {
            say(&now);
            before = now;
        }
        if changes.changed().await.is_err() {
            return;
        }
        // Several things often change together.
        tokio::time::sleep(Duration::from_millis(40)).await;
    }
}

/// Checks can have macOS say no. What is released can't be told to.
#[cfg(feature = "test-screen")]
fn refused() -> bool {
    std::env::var_os("TANDEM_TEST_REFUSED").is_some()
}
#[cfg(not(feature = "test-screen"))]
fn refused() -> bool {
    false
}

fn state(host: &Host) -> Value {
    let status = host.tailnet.status();
    json!({
        "event": "status", "name": host.store.name(), "enabled": host.store.enabled(),
        "tailscale": match &status {
            None => "checking",
            Some(Ok(_)) => "ok",
            Some(Err(Problem::NotInstalled)) => "missing",
            Some(Err(Problem::SignedOut)) => "signedOut",
            Some(Err(Problem::Stopped)) => "stopped",
        },
        "address": host.address().map(|a| a.to_string()),
        "screen": screen::allowed() && !refused(), "input": input::allowed(),
        "allowed": host.store.grants().len(),
        "sessions": host.sessions().iter().map(|s| json!({"id": s.id, "name": s.name, "viewing": s.viewing})).collect::<Vec<_>>(),
        "asking": host.pairing.waiting().iter().map(|r| json!({"id": r.id, "name": r.name})).collect::<Vec<_>>(),
    })
}
