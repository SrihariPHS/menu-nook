//! New mail, asked of classic Outlook. It answers other programs on this computer; the new Outlook and Windows' Mail answer nobody.
use crate::util::{int, text, yes};
use crate::{answer, util};
use serde_json::{json, Value};
use std::io::Read;
use std::os::windows::process::CommandExt;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// Senders, subjects, times and whether each is read. Never what a message says.
const NEW: &str = r#"$ErrorActionPreference = 'Stop'; [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
try { $o = New-Object -ComObject Outlook.Application } catch { exit 3 }
$live = $env:NOOK_LIVE -eq '1'; $all = $o.GetNamespace('MAPI').GetDefaultFolder(6).Items
if ($env:NOOK_UNREAD -eq '1') { $all = $all.Restrict('[UnRead] = True') }
$all.Sort('[ReceivedTime]', $true); $rows = New-Object Collections.ArrayList; $n = 0; $m = $all.GetFirst()
while ($m -and $rows.Count -lt 8 -and $n -lt $(if ($live) { 40 } else { 16 })) {
  $n++; $s = [string]$m.Subject
  if ($m.Class -eq 43 -and (-not $live -or $s -match '\b(is (now )?live|just went live|going live|live now|livestream|live stream|streaming now|premieres? (soon|now)|started streaming)\b')) {
    $t = $m.ReceivedTime; $w = if ($t.Date -eq (Get-Date).Date) { $t.ToString('t') } else { $t.ToString('d') }
    [void]$rows.Add(@([string]$m.SenderName, $s, $w, [bool]$m.UnRead, [string]$m.EntryID))
  }
  $m = $all.GetNext()
}
ConvertTo-Json -Compress -Depth 3 -InputObject @($rows)"#;
const OPEN: &str = "try { (New-Object -ComObject Outlook.Application).GetNamespace('MAPI').GetItemFromID($env:NOOK_MAIL).Display() } catch { exit 1 }";

pub fn call(what: &str, v: &Value) -> Option<Value> {
    let ask = int(v, "ask");
    match what {
        "new" => {
            let (live, unread) = (yes(v, "live"), yes(v, "unread"));
            std::thread::spawn(move || answer(ask, new(live, unread)));
            None
        }
        "open" => {
            let id = text(v, "id").to_string();
            // An entry's name is only ever these letters.
            let ok = !id.is_empty() && id.len() < 2000 && id.bytes().all(|b| b.is_ascii_hexdigit());
            if ok {
                std::thread::spawn(move || run(OPEN, &[("NOOK_MAIL", &id)], 45));
            }
            Some(json!(ok))
        }
        _ => None,
    }
}
fn new(live: bool, unread: bool) -> Value {
    let flag = |b| if b { "1" } else { "0" };
    match run(NEW, &[("NOOK_LIVE", flag(live)), ("NOOK_UNREAD", flag(unread))], 45) {
        Some((Some(0), out)) => json!({ "rows": out }),
        Some((Some(3), _)) => json!({"problem": "missing"}),
        None => json!({"problem": "slow"}),
        _ => json!({"problem": "other"}),
    }
}
/// How it ended and what it said, or nothing if it took too long.
fn run(script: &str, with: &[(&str, &str)], seconds: u64) -> Option<(Option<i32>, String)> {
    let shell = std::path::Path::new(&std::env::var("SystemRoot").unwrap_or("C:\\Windows".into())).join("System32\\WindowsPowerShell\\v1.0\\powershell.exe");
    let mut c = Command::new(shell);
    c.args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script]).envs(with.iter().copied());
    let mut p = match c.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).creation_flags(0x0800_0000).spawn() {
        Ok(p) => p,
        Err(e) => {
            util::log(&format!("mail: {e}"));
            return Some((None, String::new()));
        }
    };
    let mut out = p.stdout.take()?;
    let said = std::thread::spawn(move || {
        let mut s = String::new();
        let _ = out.read_to_string(&mut s);
        s
    });
    let from = Instant::now();
    loop {
        match p.try_wait() {
            Ok(Some(s)) => return Some((s.code(), said.join().unwrap_or_default().trim().to_string())),
            Ok(None) if from.elapsed() < Duration::from_secs(seconds) => std::thread::sleep(Duration::from_millis(80)),
            _ => {
                let _ = p.kill();
                let _ = p.wait();
                return None;
            }
        }
    }
}
