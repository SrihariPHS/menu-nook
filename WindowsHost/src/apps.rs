//! Other programs: which are open, where they are, starting them. And Nook itself as one.
use crate::util::{self, int, list, narrow, path, text, wide, yes, Noted};
use crate::{answer, notices, post, system, tell, update, window};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use windows::core::{w, Interface, BOOL, PCWSTR, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Storage::FileSystem::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::DataExchange::COPYDATASTRUCT;
use windows::Win32::System::ProcessStatus::*;
use windows::Win32::System::Registry::*;
use windows::Win32::System::Threading::*;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;

pub const LINK: usize = 0x4e4f4f4b;

/// The Mac's name for an app, what it is called here, and its place in the Start menu.
const KNOWN: &[(&str, &[&str], &str)] = &[
    ("net.whatsapp.WhatsApp", &["whatsapp.exe", "whatsapp.root.exe"], "5319275A.WhatsAppDesktop_cv1g1gvanyjgm!App"),
    ("ru.keepcoder.Telegram", &["telegram.exe"], "TelegramMessengerLLP.TelegramDesktop_t4vj0pshhgkwm!Telegram.TelegramDesktop.Store"),
    ("com.microsoft.teams2", &["ms-teams.exe", "teams.exe"], "MSTeams_8wekyb3d8bbwe!MSTeams"),
    ("com.tinyspeck.slackmacgap", &["slack.exe"], "91750D7E.Slack_8she8kybcnzg4!Slack"),
    ("com.hnc.Discord", &["discord.exe"], ""),
    ("org.whispersystems.signal-desktop", &["signal.exe"], ""),
    ("com.facebook.archon", &["messenger.exe"], "FACEBOOK.317180B0BB486_8xx8rvfyw5nnt!App"),
    ("jp.naver.line.mac", &["line.exe"], ""),
    ("com.tencent.xinWeChat", &["wechat.exe", "weixin.exe"], ""),
    ("com.apple.Music", &["applemusic.exe"], "AppleInc.AppleMusicWin_nzyj5cx40ttqa!App"),
    ("com.spotify.client", &["spotify.exe"], "SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify"),
    ("com.microsoft.Outlook", &["olk.exe", "outlook.exe"], "Microsoft.OutlookForWindows_8wekyb3d8bbwe!Microsoft.OutlookforWindows"),
    ("com.google.Chrome", &["chrome.exe"], ""),
    ("com.microsoft.edgemac", &["msedge.exe"], ""),
    ("org.mozilla.firefox", &["firefox.exe"], ""),
    ("com.brave.Browser", &["brave.exe"], ""),
    ("company.thebrowser.Browser", &["arc.exe"], ""),
    ("com.vivaldi.Vivaldi", &["vivaldi.exe"], ""),
    ("com.operasoftware.Opera", &["opera.exe"], ""),
    ("us.zoom.xos", &["zoom.exe"], ""),
    ("com.apple.finder", &["explorer.exe"], ""),
    ("local.srihari.Flick", &["flick.exe"], ""),
];
fn known(exe: &str) -> Option<&'static str> {
    let n = exe.rsplit(['\\', '/']).next()?.to_ascii_lowercase();
    KNOWN.iter().find(|k| k.1.contains(&n.as_str())).map(|k| k.0)
}

pub fn exe(pid: u32) -> Option<String> {
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut b = vec![0u16; 1024];
        let mut n = b.len() as u32;
        let ok = QueryFullProcessImageNameW(h, PROCESS_NAME_WIN32, PWSTR(b.as_mut_ptr()), &mut n);
        let _ = CloseHandle(h);
        ok.ok().map(|_| String::from_utf16_lossy(&b[..n as usize]))
    }
}
/// What a program calls itself.
pub fn called(exe: &str) -> String {
    static KEPT: Mutex<Option<HashMap<String, String>>> = Mutex::new(None);
    if let Some(n) = KEPT.lock().unwrap().get_or_insert_default().get(exe) {
        return n.clone();
    }
    let name = unsafe { described(exe) }.filter(|s| !s.trim().is_empty()).unwrap_or_else(|| Path::new(exe).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
    KEPT.lock().unwrap().get_or_insert_default().insert(exe.into(), name.clone());
    name
}
unsafe fn described(exe: &str) -> Option<String> {
    let f = wide(exe);
    let n = GetFileVersionInfoSizeW(PCWSTR(f.as_ptr()), None);
    if n == 0 {
        return None;
    }
    let mut b = vec![0u8; n as usize];
    GetFileVersionInfoW(PCWSTR(f.as_ptr()), None, n, b.as_mut_ptr().cast()).ok()?;
    let (mut p, mut m) = (std::ptr::null_mut(), 0);
    if !VerQueryValueW(b.as_ptr().cast(), w!("\\VarFileInfo\\Translation"), &mut p, &mut m).as_bool() || m < 4 {
        return None;
    }
    let t = *(p as *const [u16; 2]);
    let k = wide(&format!("\\StringFileInfo\\{:04x}{:04x}\\FileDescription", t[0], t[1]));
    if !VerQueryValueW(b.as_ptr().cast(), PCWSTR(k.as_ptr()), &mut p, &mut m).as_bool() || m == 0 {
        return None;
    }
    Some(narrow(std::slice::from_raw_parts(p as *const u16, m as usize)))
}
/// Each window someone could switch to, front first.
pub fn windows() -> Vec<(HWND, u32)> {
    unsafe extern "system" fn each(h: HWND, l: LPARAM) -> BOOL {
        let mut cloaked = 0u32;
        let _ = windows::Win32::Graphics::Dwm::DwmGetWindowAttribute(h, windows::Win32::Graphics::Dwm::DWMWA_CLOAKED, (&raw mut cloaked).cast(), 4);
        let ex = GetWindowLongPtrW(h, GWL_EXSTYLE) as u32;
        if IsWindowVisible(h).as_bool() && cloaked == 0 && ex & WS_EX_TOOLWINDOW.0 == 0 && GetWindowTextLengthW(h) > 0 {
            let mut pid = 0;
            GetWindowThreadProcessId(h, Some(&mut pid));
            (*(l.0 as *mut Vec<(HWND, u32)>)).push((h, pid));
        }
        true.into()
    }
    let mut out = vec![];
    let _ = unsafe { EnumWindows(Some(each), LPARAM((&raw mut out) as isize)) };
    out
}
/// Flick has no window of the ordinary kind, only its pill and a hidden one it listens on.
fn flick() -> Option<(HWND, u32)> {
    unsafe {
        let h = FindWindowW(w!("Flick.Host"), None).ok()?;
        let mut pid = 0;
        GetWindowThreadProcessId(h, Some(&mut pid));
        (known(&exe(pid)?) == Some("local.srihari.Flick")).then_some((h, pid))
    }
}
/// The program a window belongs to. Store apps live inside a frame that belongs to Windows.
fn owner(h: HWND, pid: u32) -> u32 {
    if !exe(pid).is_some_and(|e| e.to_ascii_lowercase().ends_with("applicationframehost.exe")) {
        return pid;
    }
    unsafe extern "system" fn each(h: HWND, l: LPARAM) -> BOOL {
        let o = &mut *(l.0 as *mut (u32, u32));
        let mut pid = 0;
        GetWindowThreadProcessId(h, Some(&mut pid));
        if pid != o.0 {
            o.1 = pid;
            return false.into();
        }
        true.into()
    }
    let mut o = (pid, pid);
    let _ = unsafe { EnumChildWindows(Some(h), Some(each), LPARAM((&raw mut o) as isize)) };
    o.1
}
fn about(pid: u32) -> Option<Value> {
    let e = exe(pid)?;
    Some(json!({"id": pid, "path": e, "known": known(&e), "name": called(&e)}))
}
fn processes() -> Vec<u32> {
    let mut b = vec![0u32; 4096];
    let mut n = 0;
    unsafe {
        let _ = EnumProcesses(b.as_mut_ptr(), b.len() as u32 * 4, &mut n);
    }
    b.truncate(n as usize / 4);
    b
}
fn named(name: &str) -> Option<u32> {
    let name = name.to_ascii_lowercase();
    processes().into_iter().find(|&p| p != 0 && exe(p).is_some_and(|e| e.to_ascii_lowercase().ends_with(&format!("\\{name}"))))
}
/// Whether one process was started by another, however far down.
pub fn child(pid: u32, of: u32) -> bool {
    use windows::Win32::System::Diagnostics::ToolHelp::*;
    if pid == of {
        return true;
    }
    unsafe {
        let Ok(s) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else { return false };
        let mut e = PROCESSENTRY32W { dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
        let mut up = HashMap::new();
        let mut ok = Process32FirstW(s, &mut e);
        while ok.is_ok() {
            up.insert(e.th32ProcessID, e.th32ParentProcessID);
            ok = Process32NextW(s, &mut e);
        }
        let _ = CloseHandle(s);
        let mut p = pid;
        for _ in 0..12 {
            match up.get(&p) {
                Some(&q) if q == of => return true,
                Some(&q) if q != 0 && q != p => p = q,
                _ => return false,
            }
        }
        false
    }
}

/// Where a program is, by the file it runs from.
fn find(file: &str) -> Option<PathBuf> {
    let beside = std::env::current_exe().ok()?.parent()?.join(file);
    if beside.is_file() {
        return Some(beside);
    }
    let key = format!("Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\{file}");
    for root in [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE] {
        if let Some(p) = util::reg_text(root, &key, "").map(|p| PathBuf::from(p.trim_matches('"'))).filter(|p| p.is_file()) {
            return Some(p);
        }
    }
    let e = |k: &str| std::env::var_os(k).map(PathBuf::from).unwrap_or_default();
    let stem = file.trim_end_matches(".exe");
    let (l, r, p, x) = (e("LOCALAPPDATA"), e("APPDATA"), e("ProgramFiles"), e("ProgramFiles(x86)"));
    [l.join("Programs").join(stem).join(file), r.join(stem).join(file), l.join(stem).join(file), p.join(stem).join(file), x.join(stem).join(file), l.join("Programs").join(format!("{stem}-desktop")).join(file)]
        .into_iter()
        .find(|p| p.is_file())
        .or_else(|| {
            // Some keep each version in a folder of its own.
            let mut v: Vec<_> = std::fs::read_dir(l.join(stem)).ok()?.flatten().map(|d| d.path().join(file)).filter(|p| p.is_file()).collect();
            v.sort();
            v.pop()
        })
        .or_else(|| std::env::var_os("PATH").and_then(|p| std::env::split_paths(&p).filter(|p| p.is_absolute()).map(|d| d.join(file)).find(|p| p.is_file())))
}
fn packaged(aumid: &str) -> bool {
    let Some(family) = aumid.split('!').next().filter(|f| !f.is_empty()) else { return false };
    let f = wide(family);
    let (mut n, mut m) = (0, 0);
    let _ = unsafe { windows::Win32::Storage::Packaging::Appx::GetPackagesByPackageFamily(PCWSTR(f.as_ptr()), &mut n, None, &mut m, None) };
    n > 0
}
fn place(id: &str) -> Option<String> {
    if id.contains(['\\', '/']) {
        let p = path(id);
        return Path::new(&p).exists().then_some(p);
    }
    if id == "app.nook.Nook" {
        return std::env::current_exe().ok().map(|p| p.to_string_lossy().into_owned());
    }
    let k = KNOWN.iter().find(|k| k.0 == id)?;
    k.1.iter().find_map(|f| find(f)).map(|p| p.to_string_lossy().into_owned()).or_else(|| packaged(k.2).then(|| format!("shell:AppsFolder\\{}", k.2)))
}
/// Swift takes anything for a path, so a name in the Start menu comes back with a folder before it.
pub fn shell(p: &str) -> String {
    let p = path(p);
    match p.find("shell:AppsFolder") {
        Some(i) => p[i..].into(),
        None => p,
    }
}
pub fn go(to: &str) -> bool {
    let t = wide(to);
    unsafe { ShellExecuteW(None, w!("open"), PCWSTR(t.as_ptr()), PCWSTR::null(), PCWSTR::null(), SW_SHOWNORMAL).0 as isize > 32 }
}

pub fn send(link: &str) -> bool {
    let Some(h) = system::other_desk() else { return false };
    let d = COPYDATASTRUCT { dwData: LINK, cbData: link.len() as u32, lpData: link.as_ptr() as _ };
    unsafe {
        let mut pid = 0;
        GetWindowThreadProcessId(h, Some(&mut pid));
        let _ = AllowSetForegroundWindow(pid);
        SendMessageTimeoutW(h, WM_COPYDATA, WPARAM(0), LPARAM((&raw const d) as isize), SMTO_ABORTIFHUNG, 3000, None).0 != 0
    }
}
/// A `nook://` link someone opened. A press on a notification comes as one too.
pub fn opened(link: &str) {
    if !notices::pressed(link) {
        tell("link", json!({"url": link}));
    }
}
fn args() -> Vec<String> {
    std::env::args().skip(1).collect()
}
fn after(flag: &str) -> Option<String> {
    let a = args();
    a.iter().position(|x| x == flag).and_then(|i| a.get(i + 1).cloned())
}
/// Tests have their own Nook, which leaves the one you use alone.
fn apart() -> bool {
    std::env::var_os("NOOK_DATA").is_some()
}

pub fn call(kind: &str, rest: &str, v: &Value) -> Option<Value> {
    let ask = v["ask"].as_i64();
    unsafe {
        match (kind, rest) {
            ("self", _) => Some(mine()),
            ("front", _) => page(),
            ("process", "find") => named(text(v, "name")).map(|p| json!({"id": p})),
            ("process", _) => {
                let h = OpenProcess(PROCESS_TERMINATE, false, int(v, "id") as u32).ok();
                if let Some(h) = h {
                    if !yes(v, "ask") {
                        let _ = TerminateProcess(h, 0);
                    }
                    let _ = CloseHandle(h);
                }
                Some(json!({"ok": h.is_some()}))
            }
            (_, "first") => {
                // Started again by an update or a restart: the last one has to be gone first.
                if let Some(p) = after("--after").and_then(|p| p.parse().ok()) {
                    if let Ok(h) = OpenProcess(PROCESS_SYNCHRONIZE, false, p) {
                        WaitForSingleObject(h, 15000);
                        let _ = CloseHandle(h);
                    }
                }
                let mut name = wide("Local\\Running ");
                name.pop();
                name.extend(system::own());
                let _ = CreateMutexW(None, true, PCWSTR(name.as_ptr()));
                if GetLastError() == ERROR_ALREADY_EXISTS && system::other_desk().is_some() {
                    send(&after("--link").unwrap_or_else(|| "nook://notch".into()));
                    return Some(json!({"first": false}));
                }
                if !apart() {
                    register();
                }
                system::listen();
                Some(json!({"first": true}))
            }
            (_, "begun") => after("--link").filter(|l| !notices::pressed(l)).map(|l| json!(l)),
            (_, "go") => {
                let to = text(v, "to");
                if to.starts_with("nook:") {
                    if !send(to) {
                        if system::other_desk().is_none() && !window::all().iter().any(|w| w.visible.get()) && !args().is_empty() {
                            // From a command, with no Nook running: this starts it.
                            // Through Windows' shell, so it doesn't hold on to the output of whoever is reading that command's.
                            let exe = wide(&std::env::current_exe().ok()?.to_string_lossy());
                            let with = wide(&format!("--link \"{}\"", to.replace('"', "%22")));
                            ShellExecuteW(None, w!("open"), PCWSTR(exe.as_ptr()), PCWSTR(with.as_ptr()), PCWSTR::null(), SW_SHOWNORMAL);
                        } else {
                            opened(to);
                        }
                    }
                    return Some(json!(true));
                }
                let web = ["http:", "https:", "mailto:", "tel:", "sms:", "ms-settings:"].iter().any(|s| to.starts_with(s)) || to.contains("://") && !to.starts_with("file:");
                Some(json!(go(&if web { to.into() } else { shell(to) })))
            }
            (_, "open") => {
                let (p, a, quiet) = (shell(text(v, "path")), list(v, "arguments"), yes(v, "quiet"));
                let ask = ask?;
                std::thread::spawn(move || answer(ask, launch(&p, &a, quiet)));
                None
            }
            (_, "where") => place(text(v, "id")).map(|p| json!({"path": p})),
            (_, "find") => find(text(v, "file")).map(|p| json!({"path": p})),
            (_, "browser") => browser().map(|p| json!({"path": p})),
            (_, "running") => {
                let mut seen = vec![];
                Some(Value::Array(
                    windows()
                        .into_iter()
                        .chain(flick())
                        .filter_map(|(h, p)| {
                            let p = owner(h, p);
                            if seen.contains(&p) {
                                return None;
                            }
                            seen.push(p);
                            about(p)
                        })
                        .collect(),
                ))
            }
            (_, "front") => {
                let h = GetForegroundWindow();
                let mut pid = 0;
                GetWindowThreadProcessId(h, Some(&mut pid));
                (pid != 0).then(|| about(owner(h, pid)))?
            }
            (_, "alive") => {
                let on = OpenProcess(PROCESS_SYNCHRONIZE, false, int(v, "id") as u32).is_ok_and(|h| {
                    let on = WaitForSingleObject(h, 0) == WAIT_TIMEOUT;
                    let _ = CloseHandle(h);
                    on
                });
                Some(json!({"on": on}))
            }
            (_, "follow") => {
                // Says when it has gone.
                let pid = int(v, "id") as u32;
                if let Ok(h) = OpenProcess(PROCESS_SYNCHRONIZE, false, pid) {
                    let h = h.0 as isize;
                    std::thread::Builder::new().stack_size(64 << 10).spawn(move || {
                        WaitForSingleObject(HANDLE(h as _), INFINITE);
                        let _ = CloseHandle(HANDLE(h as _));
                        post("app.gone", json!({"id": pid}));
                    }).ok()?;
                }
                None
            }
            (_, "activate" | "close" | "hide") => {
                let pid = int(v, "id") as u32;
                let mut l: Vec<_> = windows().into_iter().filter(|&(h, p)| owner(h, p) == pid).collect();
                if rest == "close" {
                    l.extend(flick().filter(|f| f.1 == pid));
                }
                for &(h, _) in &l {
                    match rest {
                        "activate" => {
                            if IsIconic(h).as_bool() {
                                let _ = ShowWindow(h, SW_RESTORE);
                            }
                            let _ = SetForegroundWindow(h);
                            break;
                        }
                        "close" => {
                            let _ = PostMessageW(Some(h), WM_CLOSE, WPARAM(0), LPARAM(0));
                        }
                        _ => {
                            let _ = ShowWindow(h, SW_MINIMIZE);
                        }
                    }
                }
                Some(json!({"ok": !l.is_empty()}))
            }
            (_, "unread") => Some(unread()),
            (_, "list") => {
                let ask = ask?;
                std::thread::spawn(move || answer(ask, installed()));
                None
            }
            (_, "about") => Some(json!({"version": update::VERSION, "arch": std::env::consts::ARCH, "windows": system::build(), "name": std::env::var("COMPUTERNAME").unwrap_or_default()})),
            (_, "login") => Some(login(v)),
            (_, "identity") => {
                let p = shell(text(v, "file"));
                Some(json!(known(&p).map(str::to_owned).unwrap_or(p)))
            }
            (_, "terminal") => Some(terminal(yes(v, "set"))),
            (_, "reopen") => {
                let _ = std::process::Command::new(std::env::current_exe().ok()?).args(["--after", &std::process::id().to_string()]).spawn();
                None
            }
            (_, "update") => {
                let (ask, url, version) = (ask?, text(v, "url").to_owned(), text(v, "version").to_owned());
                std::thread::spawn(move || answer(ask, update::install(&url, &version)));
                None
            }
            (_, "shoot") => Some(json!({"ok": shoot(v).is_some()})),
            (_, "quit") => {
                notices::finish();
                notices::gone();
                crate::web::gone();
                None
            }
            _ => None,
        }
    }
}
/// `nook://` links, and Nook's name on its notifications.
fn register() {
    let Ok(exe) = std::env::current_exe() else { return };
    let exe = exe.to_string_lossy();
    let root = HKEY_CURRENT_USER;
    util::reg_set(root, "Software\\Classes\\nook", "", Some("URL:Nook"));
    util::reg_set(root, "Software\\Classes\\nook", "URL Protocol", Some(""));
    util::reg_set(root, "Software\\Classes\\nook\\shell\\open\\command", "", Some(&format!("\"{exe}\" --link \"%1\"")));
    util::reg_set(root, "Software\\Classes\\AppUserModelId\\Nook.App", "DisplayName", Some("Nook"));
    // In Installed apps, where people look to take something off. Written each time, so the version is right after an update.
    let Some(home) = Path::new(&*exe).parent().map(|d| d.to_string_lossy().into_owned()) else { return };
    let placed = std::env::var("LOCALAPPDATA").is_ok_and(|l| home.eq_ignore_ascii_case(&format!("{l}\\Programs\\Nook")));
    if placed && Path::new(&home).join("Uninstall.ps1").is_file() {
        let off = format!("powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"{home}\\Uninstall.ps1\"");
        for (name, value) in [("DisplayName", "Nook"), ("DisplayVersion", update::VERSION), ("Publisher", "Nook (open source)"), ("DisplayIcon", &exe), ("InstallLocation", &home), ("UninstallString", &off), ("QuietUninstallString", &off), ("URLInfoAbout", "https://github.com/SrihariPHS/menu-nook")] {
            util::reg_set(root, "Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Nook", name, Some(value));
        }
    }
}
/// Whether a terminal finds `nook`, and making it so.
fn terminal(set: bool) -> Value {
    let dir = std::env::current_exe().ok().and_then(|e| e.parent().map(|d| d.to_string_lossy().into_owned())).unwrap_or_default();
    let has = |p: &str| p.split(';').any(|x| x.trim_end_matches('\\').eq_ignore_ascii_case(&dir));
    let now = util::reg_path().unwrap_or_default();
    let mut on = has(&now);
    if set && !on && !dir.is_empty() {
        let new = if now.is_empty() { dir.clone() } else { format!("{};{dir}", now.trim_end_matches(';')) };
        on = util::reg_path_set(&new);
        unsafe {
            // Programs opened from now on see it.
            SendMessageTimeoutW(HWND_BROADCAST, WM_SETTINGCHANGE, WPARAM(0), LPARAM(w!("Environment").0 as isize), SMTO_ABORTIFHUNG, 2000, None);
        }
    }
    json!({"on": on, "ok": on, "path": format!("{dir}\\nook.com")})
}
fn login(v: &Value) -> Value {
    let key = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";
    if let Some(on) = v["set"].as_bool() {
        let exe = std::env::current_exe().map(|e| format!("\"{}\"", e.to_string_lossy())).unwrap_or_default();
        return json!({"ok": util::reg_set(HKEY_CURRENT_USER, key, "Nook", on.then_some(exe.as_str()))});
    }
    json!({"on": util::reg_text(HKEY_CURRENT_USER, key, "Nook").is_some()})
}
unsafe fn launch(p: &str, a: &[String], quiet: bool) -> Value {
    if p.starts_with("shell:") {
        // A Store app is started by its name in the Start menu.
        let id = wide(p.trim_start_matches("shell:AppsFolder\\"));
        let m: Option<IApplicationActivationManager> = CoCreateInstance(&ApplicationActivationManager, None, CLSCTX_ALL).noted("store");
        return match m.map(|m| m.ActivateApplication(PCWSTR(id.as_ptr()), PCWSTR::null(), if quiet { AO_NOSPLASHSCREEN } else { AO_NONE })) {
            Some(Ok(pid)) => json!({"id": pid}),
            _ => json!({"error": "Windows couldn’t open it."}),
        };
    }
    let quoted: Vec<String> = a.iter().map(|a| if a.contains([' ', '"']) || a.is_empty() { format!("\"{}\"", a.replace('"', "\\\"")) } else { a.clone() }).collect();
    let (f, a) = (wide(p), wide(&quoted.join(" ")));
    let mut i = SHELLEXECUTEINFOW {
        cbSize: std::mem::size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_NOCLOSEPROCESS | SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC,
        lpFile: PCWSTR(f.as_ptr()),
        lpParameters: PCWSTR(a.as_ptr()),
        nShow: if quiet { SW_SHOWMINNOACTIVE.0 } else { SW_SHOWNORMAL.0 },
        ..Default::default()
    };
    match ShellExecuteExW(&mut i) {
        Ok(()) if !i.hProcess.is_invalid() => {
            let pid = GetProcessId(i.hProcess);
            let _ = CloseHandle(i.hProcess);
            json!({"id": pid})
        }
        // Handed to one that was already open.
        Ok(()) => json!({"id": named(p.rsplit('\\').next().unwrap_or("")).unwrap_or(0)}),
        Err(e) => json!({"error": e.message()}),
    }
}
fn browser() -> Option<String> {
    let id = util::reg_text(HKEY_CURRENT_USER, "Software\\Microsoft\\Windows\\Shell\\Associations\\UrlAssociations\\https\\UserChoice", "ProgId")?;
    let c = util::reg_text(HKEY_CLASSES_ROOT, &format!("{id}\\shell\\open\\command"), "")?;
    let c = c.trim();
    Some(if let Some(r) = c.strip_prefix('"') { r.split('"').next()?.into() } else { c.split(" --").next()?.split(" -").next()?.trim().into() })
}
/// Unread counts, from the titles of the windows of apps people write in.
fn unread() -> Value {
    let mut out: HashMap<&str, u64> = HashMap::new();
    for (h, p) in windows() {
        let Some(id) = exe(owner(h, p)).as_deref().and_then(known) else { continue };
        if let Some(n) = counted(&title(h)) {
            let m = out.entry(id).or_default();
            *m = (*m).max(n);
        }
    }
    Value::Array(out.into_iter().map(|(id, n)| json!({"id": id, "label": n.to_string()})).collect())
}
pub fn title(h: HWND) -> String {
    let mut b = [0u16; 512];
    let n = unsafe { GetWindowTextW(h, &mut b) };
    String::from_utf16_lossy(&b[..n.max(0) as usize])
}
/// The number in brackets at either end of a title.
fn counted(t: &str) -> Option<u64> {
    let t = t.trim();
    let first = t.strip_prefix('(').and_then(|r| r.split(')').next());
    let last = t.strip_suffix(')').and_then(|r| r.rsplit('(').next());
    [first, last].into_iter().flatten().find_map(|n| n.trim_end_matches('+').parse().ok())
}
/// What is in front, so a reminder can be about it: its title, and its address in a browser.
fn page() -> Option<Value> {
    unsafe {
        let h = GetForegroundWindow();
        let mut pid = 0;
        GetWindowThreadProcessId(h, Some(&mut pid));
        let e = exe(owner(h, pid))?;
        let id = known(&e);
        let browser = matches!(id, Some("com.google.Chrome" | "com.microsoft.edgemac" | "org.mozilla.firefox" | "com.brave.Browser" | "com.vivaldi.Vivaldi" | "com.operasoftware.Opera" | "company.thebrowser.Browser"));
        let mut v = json!({"title": title(h), "app": called(&e)});
        if browser {
            if let Some(u) = address(h) {
                v["url"] = json!(u);
            }
        }
        Some(v)
    }
}
unsafe fn address(h: HWND) -> Option<String> {
    use windows::Win32::System::Variant::VARIANT;
    use windows::Win32::UI::Accessibility::*;
    let a: IUIAutomation = CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER).ok()?;
    let root = a.ElementFromHandle(h).ok()?;
    let kind = a.CreatePropertyCondition(UIA_ControlTypePropertyId, &VARIANT::from(UIA_EditControlTypeId.0)).ok()?;
    let bar = root.FindFirst(TreeScope_Descendants, &kind).ok()?;
    let p: IUIAutomationValuePattern = bar.GetCurrentPattern(UIA_ValuePatternId).ok()?.cast().ok()?;
    let s = p.CurrentValue().ok()?.to_string();
    let s = s.trim();
    if s.is_empty() || s.contains(' ') || !s.contains('.') {
        return None;
    }
    Some(if s.contains("://") { s.into() } else { format!("https://{s}") })
}
/// Everything in the Start menu.
fn installed() -> Value {
    unsafe {
        let mut out = vec![];
        let Some(folder) = SHCreateItemFromParsingName::<_, _, IShellItem>(w!("shell:AppsFolder"), None).noted("apps") else { return json!([]) };
        let Some(all) = folder.BindToHandler::<_, IEnumShellItems>(None, &BHID_EnumItems).noted("apps") else { return json!([]) };
        loop {
            let mut one = [None];
            if all.Next(&mut one, None).is_err() {
                break;
            }
            let Some(i) = one[0].take() else { break };
            let (Ok(name), Ok(id)) = (i.GetDisplayName(SIGDN_NORMALDISPLAY), i.GetDisplayName(SIGDN_PARENTRELATIVEPARSING)) else { continue };
            let (name, id) = (util::taken(name), util::taken(id));
            // Manuals and links to websites stand there too.
            if id.starts_with("http") || name.to_lowercase().starts_with("uninstall") {
                continue;
            }
            out.push(json!({"name": name, "path": format!("shell:AppsFolder\\{id}")}));
        }
        Value::Array(out)
    }
}
/// What Nook uses, and the whole computer: seconds and bytes.
fn mine() -> Value {
    unsafe {
        let me = GetCurrentProcess();
        let f = |t: FILETIME| ((t.dwHighDateTime as u64) << 32 | t.dwLowDateTime as u64) as f64 / 1e7;
        let (mut a, mut b, mut k, mut u) = Default::default();
        let _ = GetProcessTimes(me, &mut a, &mut b, &mut k, &mut u);
        let (mut idle, mut kernel, mut user) = (FILETIME::default(), FILETIME::default(), FILETIME::default());
        let _ = GetSystemTimes(Some(&mut idle), Some(&mut kernel), Some(&mut user));
        let mut m = PROCESS_MEMORY_COUNTERS_EX2 { cb: std::mem::size_of::<PROCESS_MEMORY_COUNTERS_EX2>() as u32, ..Default::default() };
        let _ = GetProcessMemoryInfo(me, (&raw mut m).cast(), m.cb);
        let held = if m.PrivateWorkingSetSize > 0 { m.PrivateWorkingSetSize } else { m.WorkingSetSize };
        let all = f(kernel) + f(user);
        json!({"cpu": f(k) + f(u), "memory": held, "busy": all - f(idle), "all": all})
    }
}

/// Pictures of what Nook has on screen, for its checks. Only where they are asked for.
fn shoot(v: &Value) -> Option<()> {
    let w = window::all().into_iter().find(|w| w.visible.get() && title(w.hwnd) == text(v, "title"))?;
    let mut r = w.rect.get();
    // A part of it is given in points.
    if let Some(p) = v["part"].as_array().filter(|p| p.len() == 4) {
        let k = w.scale.get() as f64;
        let n = |i: usize| (p[i].as_f64().unwrap_or(0.) * k).round() as i32;
        r = RECT { left: r.left + n(0), top: r.top + n(1), right: r.left + n(0) + n(2), bottom: r.top + n(1) + n(3) };
    }
    std::fs::write(path(text(v, "file")), crate::draw::pictures::png(&grab(r)?)).ok()
}
pub fn grab(r: RECT) -> Option<crate::draw::pictures::Picture> {
    use windows::Win32::Graphics::Gdi::*;
    unsafe {
        let (w, h) = (r.right - r.left, r.bottom - r.top);
        if w <= 0 || h <= 0 {
            return None;
        }
        let screen = GetDC(None);
        let dc = CreateCompatibleDC(Some(screen));
        let info = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32, biWidth: w, biHeight: -h, biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
        let mut bits = std::ptr::null_mut();
        let b = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut bits, None, 0).ok()?;
        let was = SelectObject(dc, b.into());
        let ok = BitBlt(dc, 0, 0, w, h, Some(screen), r.left, r.top, SRCCOPY | CAPTUREBLT);
        let mut pixels = std::slice::from_raw_parts(bits as *const u8, (w * h * 4) as usize).to_vec();
        pixels.chunks_exact_mut(4).for_each(|p| p[3] = 255);
        SelectObject(dc, was);
        let _ = DeleteObject(b.into());
        let _ = DeleteDC(dc);
        ReleaseDC(None, screen);
        ok.ok().map(|_| crate::draw::pictures::Picture { w, h, pixels })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn counts_in_titles() {
        assert_eq!(counted("(3) Discord | #general"), Some(3));
        assert_eq!(counted("Telegram (12)"), Some(12));
        assert_eq!(counted("WhatsApp"), None);
        assert_eq!(counted("(draft) letter"), None);
    }
    #[test]
    fn known_by_file() {
        assert_eq!(known(r"C:\Users\x\AppData\Roaming\Spotify\Spotify.exe"), Some("com.spotify.client"));
        assert_eq!(known(r"C:\x\NotSpotify.exe"), None);
        assert_eq!(shell(r"C:\Users\x\shell:AppsFolder\A_b!App"), r"shell:AppsFolder\A_b!App");
    }
}
