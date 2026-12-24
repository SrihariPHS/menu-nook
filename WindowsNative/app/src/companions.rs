//! Only query an installed companion when the user selects it. Never persist its output.
use crate::{Action, Rows};
use serde_json::Value;
pub struct Status {
    pub title: String,
    pub rows: Rows,
}
#[derive(Clone, Copy)]
pub enum Sync {
    All,
    Text,
    Image,
    Files,
}
impl Sync {
    fn key(self) -> &'static str {
        match self {
            Self::All => "sync",
            Self::Text => "text",
            Self::Image => "image",
            Self::Files => "files",
        }
    }
}
use std::{
    env,
    os::windows::process::CommandExt,
    process::{Command, Stdio},
    sync::mpsc::{channel, Receiver},
};
use windows::Win32::Foundation::HWND;
pub const UPDATED: u32 = crate::win::WM_APP_EVENT + 2;
#[derive(Clone, Copy)]
pub enum Companion {
    ClipSync,
    Tandem,
    Set(Sync, bool),
}
impl Companion {
    pub fn query(self, h: HWND) -> Receiver<Status> {
        let (send, receive) = channel();
        let handle = h.0 as usize;
        std::thread::spawn(move || {
            let (exe, verb, help) = match self {
                Self::Set(..) | Self::ClipSync => (
                    "clipsync.exe",
                    "status",
                    "ClipSync · Set up the desktop service first",
                ),
                Self::Tandem => (
                    "tandem-node.exe",
                    "devices",
                    "Tandem · Start the desktop service first",
                ),
            };
            let output = env::var_os("PATH")
                .and_then(|paths| {
                    env::split_paths(&paths)
                        .filter(|p| p.is_absolute())
                        .map(|dir| dir.join(exe))
                        .find(|p| p.is_file())
                })
                .and_then(|path| {
                    if let Self::Set(kind, on) = self {
                        let applied = Command::new(&path)
                            .args(["set", "local", kind.key(), if on { "on" } else { "off" }])
                            .creation_flags(0x08000000)
                            .stdin(Stdio::null())
                            .stdout(Stdio::null())
                            .stderr(Stdio::null())
                            .status()
                            .ok()?;
                        if !applied.success() {
                            return None;
                        }
                    }
                    Command::new(path)
                        .arg(verb)
                        .creation_flags(0x08000000)
                        .stdin(Stdio::null())
                        .stderr(Stdio::null())
                        .output()
                        .ok()
                })
                .filter(|r| r.status.success() && r.stdout.len() <= 1024 * 1024)
                .and_then(|r| serde_json::from_slice(&r.stdout).ok())
                .and_then(|v| self.status(v));
            if send
                .send(output.unwrap_or_else(|| {
                    Status {
                        title: if matches!(self, Self::Set(..)) {
                            "Check ClipSync settings in the desktop app"
                        } else {
                            help
                        }
                        .into(),
                        rows: vec![],
                    }
                }))
                .is_ok()
            {
                crate::win::post(HWND(handle as _), UPDATED, 0, 0);
            }
        });
        receive
    }
    fn status(self, v: Value) -> Option<Status> {
        let title = self.summary(&v)?;
        let mut rows = vec![];
        if let Self::Tandem = self {
            for dev in v.as_array()?.iter().skip(1).take(64) {
                let name = dev["name"].as_str().unwrap_or("Device");
                let kind = dev["os"]
                    .as_str()
                    .or_else(|| dev["kind"].as_str())
                    .unwrap_or("Unknown");
                rows.push((
                    format!("{} · {}", name, kind)
                        .chars()
                        .filter(|c| !c.is_control())
                        .take(90)
                        .collect(),
                    Action::Idle,
                ));
            }
        } else {
            if let Some(on) = v["files"].as_bool() {
                rows.push((
                    format!("Nook Shared · Turn {}", if on { "off" } else { "on" }),
                    Action::ConfirmSync(Sync::Files, !on),
                ));
                if let Some(path) = v["folder"]
                    .as_str()
                    .filter(|p| on && std::path::Path::new(p).is_dir())
                {
                    rows.push(("Open Nook Shared".into(), Action::Open(path.into())));
                    rows.push((
                        "Use this folder in Tray".into(),
                        Action::UseClipFolder(path.into()),
                    ));
                }
            }
            for (key, label, kind) in [
                ("enabled", "Clipboard sync", Sync::All),
                ("text", "Text", Sync::Text),
                ("image", "Images", Sync::Image),
            ] {
                if let Some(on) = v["local"][key].as_bool() {
                    rows.push((
                        format!("{} · Turn {}", label, if on { "off" } else { "on" }),
                        Action::ConfirmSync(kind, !on),
                    ));
                }
            }
        }
        Some(Status { title, rows })
    }
    fn summary(self, v: &Value) -> Option<String> {
        Some(match self {
            Self::Tandem => {
                let devices = v.as_array()?;
                if !devices.first()?.get("self")?.as_bool()? {
                    return None;
                }
                format!("Tandem · {} other devices listed", devices.len() - 1)
            }
            Self::ClipSync | Self::Set(..) => {
                if v.get("running")?.as_bool()? {
                    let online = v.pointer("/live/online");
                    match online.and_then(|v| {
                        v.as_array()
                            .map(Vec::len)
                            .or_else(|| v.as_object().map(|o| o.len()))
                    }) {
                        Some(n) => format!("ClipSync · Running · {n} online"),
                        None => "ClipSync · Running".into(),
                    }
                } else {
                    "ClipSync · Stopped".into()
                }
            }
        })
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn files_require_a_capable_helper() {
        let rows = Companion::ClipSync
            .status(json!({"running":true,"files":false}))
            .unwrap()
            .rows;
        assert!(matches!(rows[0].1, Action::ConfirmSync(Sync::Files, true)));
        assert_eq!(rows.len(), 1);
        assert!(Companion::ClipSync
            .status(json!({"running":true}))
            .unwrap()
            .rows
            .is_empty());
    }
    #[test]
    fn controls_follow_current_policy() {
        let s = Companion::ClipSync
            .status(json!({"running":true,"local":{"enabled":true,"image":false}}))
            .unwrap();
        assert!(matches!(s.rows[0].1, Action::ConfirmSync(Sync::All, false)));
        assert!(matches!(
            s.rows[1].1,
            Action::ConfirmSync(Sync::Image, true)
        ));
    }
    #[test]
    fn status_is_local_and_redacted() {
        assert_eq!(
            Companion::Tandem
                .summary(&json!([{"self":true},{"name":"Private"}]))
                .unwrap(),
            "Tandem · 1 other devices listed"
        );
        assert_eq!(
            Companion::ClipSync
                .summary(&json!({"running":true,"live":{"online":["Private"]}}))
                .unwrap(),
            "ClipSync · Running · 1 online"
        );
        assert!(Companion::ClipSync.summary(&json!({})).is_none());
    }
}
