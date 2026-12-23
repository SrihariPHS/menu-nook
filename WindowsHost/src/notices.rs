//! Nook's icon by the clock, and Windows' notifications.
use crate::util::{list, num, text, wide, Noted};
use crate::{tell, window};
use serde_json::{json, Value};
use std::cell::RefCell;
use std::sync::mpsc::{channel, Sender};
use std::sync::Mutex;
use std::time::Duration;
use windows::core::{w, HSTRING, PCWSTR};
use windows::Data::Xml::Dom::XmlDocument;
use windows::Foundation::DateTime;
use windows::Win32::Foundation::*;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::UI::Notifications::*;

const APP: &str = "Nook.App";
thread_local! { static TIP: RefCell<Option<String>> = const { RefCell::new(None) }; }

pub fn call(kind: &str, rest: &str, v: &Value) -> Option<Value> {
    match (kind, rest) {
        ("tray", _) => {
            let new = TIP.with(|t| t.replace(Some(text(v, "tip").into()))).is_none();
            put(if new { NIM_ADD } else { NIM_MODIFY });
            None
        }
        ("notice", "add") => {
            let v = v.clone();
            later(move || {
                let _ = add(&v).noted("notification");
            });
            None
        }
        ("notice", "remove") => {
            let keys = list(v, "ids");
            later(move || remove(&keys));
            None
        }
        ("notice", "allowed") => {
            let (tx, rx) = channel();
            later(move || {
                let s = ToastNotificationManager::CreateToastNotifierWithId(&HSTRING::from(APP)).and_then(|n| n.Setting());
                let _ = tx.send(s.map(|s| s == NotificationSetting::Enabled).unwrap_or(true));
            });
            Some(json!({"ok": rx.recv_timeout(Duration::from_millis(900)).unwrap_or(true)}))
        }
        _ => None,
    }
}

type Job = Box<dyn FnOnce() + Send>;
static WORK: Mutex<Option<Sender<Job>>> = Mutex::new(None);
/// Notifications belong to another part of Windows, which can take seconds to answer or not answer at all. They are asked for
/// one after another on a thread of their own, so Nook never stands still for them.
fn later(job: impl FnOnce() + Send + 'static) {
    let mut w = WORK.lock().unwrap();
    let w = w.get_or_insert_with(|| {
        let (tx, rx) = channel::<Job>();
        std::thread::spawn(move || {
            while let Ok(job) = rx.recv() {
                job();
            }
        });
        tx
    });
    let _ = w.send(Box::new(job));
}
/// Before leaving: a timer started a moment ago still has to ring.
pub fn finish() {
    if WORK.lock().unwrap().is_some() {
        let (tx, rx) = channel();
        later(move || {
            let _ = tx.send(());
        });
        let _ = rx.recv_timeout(Duration::from_secs(1));
    }
}

// MARK: By the clock

fn put(what: NOTIFY_ICON_MESSAGE) {
    unsafe {
        let mut d = NOTIFYICONDATAW { cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32, hWnd: window::desk(), uID: 1, uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP, uCallbackMessage: window::WM_TRAY, ..Default::default() };
        d.hIcon = LoadImageW(Some(window::instance()), PCWSTR(1 as _), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_SHARED).map(|h| HICON(h.0)).or_else(|_| LoadIconW(None, IDI_APPLICATION)).unwrap_or_default();
        let t = TIP.with(|t| wide(t.borrow().as_deref().unwrap_or("Nook")));
        let n = t.len().min(127);
        d.szTip[..n].copy_from_slice(&t[..n]);
        d.szTip[127] = 0;
        let _ = Shell_NotifyIconW(what, &d);
    }
}
/// Explorer started again, and every icon has to be put back.
pub fn taskbar_made() -> u32 {
    static M: std::sync::OnceLock<u32> = std::sync::OnceLock::new();
    *M.get_or_init(|| unsafe { RegisterWindowMessageW(w!("TaskbarCreated")) })
}
pub fn again() {
    if TIP.with(|t| t.borrow().is_some()) {
        put(NIM_ADD);
    }
}
pub fn gone() {
    if TIP.with(|t| t.take()).is_some() {
        put(NIM_DELETE);
    }
}
pub fn tray(l: LPARAM) {
    match l.0 as u32 & 0xFFFF {
        WM_LBUTTONUP => {
            tell("tray.click", Value::Null);
        }
        WM_RBUTTONUP => {
            // A menu from here closes on a press elsewhere only if Nook is in front.
            unsafe {
                let _ = SetForegroundWindow(window::desk());
            }
            tell("tray.menu", Value::Null);
        }
        _ => {}
    }
}

// MARK: Notifications

/// Windows allows sixty-four letters.
fn tag(k: &str) -> String {
    if k.chars().count() <= 60 { k.into() } else { format!("{:x}", k.bytes().fold(7u64, |h, b| h.wrapping_mul(1099511628211) ^ b as u64)) }
}
fn safe(s: &str) -> String {
    s.chars().filter(|c| *c >= ' ' || *c == '\n').collect::<String>().replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}
fn code(s: &str) -> String {
    s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-_.".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect()
}
fn uncode(s: &str) -> String {
    let b = s.as_bytes();
    let (mut out, mut i) = (vec![], 0);
    while i < b.len() {
        if b[i] == b'%' {
            if let Some(n) = s.get(i + 1..i + 3).and_then(|h| u8::from_str_radix(h, 16).ok()) {
                out.push(n);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}
fn remove(keys: &[String]) {
    let id = HSTRING::from(APP);
    if let Ok(n) = ToastNotificationManager::CreateToastNotifierWithId(&id) {
        if let Ok(l) = n.GetScheduledToastNotifications() {
            for t in l {
                if t.Tag().is_ok_and(|t| keys.iter().any(|k| tag(k) == t.to_string())) {
                    let _ = n.RemoveFromSchedule(&t);
                }
            }
        }
    }
    if let Ok(h) = ToastNotificationManager::History() {
        for k in keys {
            let _ = h.RemoveGroupedTagWithId(&HSTRING::from(tag(k)), &HSTRING::from("nook"), &id);
        }
    }
}
fn add(v: &Value) -> windows::core::Result<()> {
    let link = |action: &str| safe(&format!("nook://notice?action={}&tool={}&id={}", code(action), code(text(v, "tool")), code(text(v, "id"))));
    let buttons: String = v["actions"].as_array().into_iter().flatten().take(5).map(|a| format!("<action content=\"{}\" activationType=\"protocol\" arguments=\"{}\"/>", safe(text(a, "title")), link(text(a, "id")))).collect();
    // Nook makes its own sound.
    let x = format!(
        "<toast activationType=\"protocol\" launch=\"{}\" scenario=\"{}\"><visual><binding template=\"ToastGeneric\"><text>{}</text><text>{}</text></binding></visual><audio silent=\"true\"/><actions>{buttons}</actions></toast>",
        link("open"),
        if buttons.is_empty() { "default" } else { "reminder" },
        safe(text(v, "title")),
        safe(text(v, "body"))
    );
    let doc = XmlDocument::new()?;
    doc.LoadXml(&HSTRING::from(x))?;
    let n = ToastNotificationManager::CreateToastNotifierWithId(&HSTRING::from(APP))?;
    let (t, wait) = (HSTRING::from(tag(text(v, "key"))), num(v, "in"));
    if wait > 1. {
        let since = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_secs_f64();
        let at = DateTime { UniversalTime: ((since + wait + 11644473600.) * 1e7) as i64 };
        let s = ScheduledToastNotification::CreateScheduledToastNotification(&doc, at)?;
        s.SetTag(&t)?;
        s.SetGroup(&HSTRING::from("nook"))?;
        n.AddToSchedule(&s)
    } else {
        let s = ToastNotification::CreateToastNotification(&doc)?;
        s.SetTag(&t)?;
        s.SetGroup(&HSTRING::from("nook"))?;
        n.Show(&s)
    }
}
/// A press on one comes back as a link. True if this was one.
pub fn pressed(link: &str) -> bool {
    let Some(q) = link.strip_prefix("nook://notice").map(|r| r.trim_start_matches('/').trim_start_matches('?')) else { return false };
    let part = |k: &str| q.split('&').find_map(|p| p.strip_prefix(&format!("{k}="))).map(uncode).unwrap_or_default();
    crate::post("notice.pressed", json!({"action": part("action"), "tool": part("tool"), "id": part("id")}));
    true
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn one_after_another_and_never_in_the_way() {
        let (tx, rx) = channel();
        let began = std::time::Instant::now();
        for i in 0..3 {
            let tx = tx.clone();
            later(move || {
                std::thread::sleep(Duration::from_millis(120));
                let _ = tx.send(i);
            });
        }
        assert!(began.elapsed() < Duration::from_millis(100));
        finish();
        assert_eq!(rx.try_iter().collect::<Vec<_>>(), [0, 1, 2]);
        later(|| std::thread::sleep(Duration::from_secs(5)));
        let began = std::time::Instant::now();
        finish();
        assert!(began.elapsed() < Duration::from_secs(2));
    }
    #[test]
    fn links_survive() {
        for s in ["snooze", "a b&c=d", "é–/?"] {
            assert_eq!(uncode(&code(s)), s);
        }
        assert!(!pressed("nook://timer/stop"));
        assert_eq!(safe("a<b>&\"c\""), "a&lt;b&gt;&amp;&quot;c&quot;");
    }
}
