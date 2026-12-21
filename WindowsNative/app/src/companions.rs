//! Only query an installed companion when the user selects it. Never persist its output.
use serde_json::Value;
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
}
impl Companion {
    pub fn query(self, h: HWND) -> Receiver<String> {
        let (send, receive) = channel();
        let handle = h.0 as usize;
        std::thread::spawn(move || {
            let (exe, verb, help) = match self {
                Self::ClipSync => (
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
                .and_then(|v| self.summary(v));
            if send.send(output.unwrap_or_else(|| help.into())).is_ok() {
                crate::win::post(HWND(handle as _), UPDATED, 0, 0);
            }
        });
        receive
    }
    fn summary(self, v: Value) -> Option<String> {
        Some(match self {
            Self::Tandem => {
                let devices = v.as_array()?;
                if !devices.first()?.get("self")?.as_bool()? {
                    return None;
                }
                format!("Tandem · {} other devices listed", devices.len() - 1)
            }
            Self::ClipSync => {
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
    fn status_is_local_and_redacted() {
        assert_eq!(
            Companion::Tandem
                .summary(json!([{"self":true},{"name":"Private"}]))
                .unwrap(),
            "Tandem · 1 other devices listed"
        );
        assert_eq!(
            Companion::ClipSync
                .summary(json!({"running":true,"live":{"online":["Private"]}}))
                .unwrap(),
            "ClipSync · Running · 1 online"
        );
        assert!(Companion::ClipSync.summary(json!({})).is_none());
    }
}
