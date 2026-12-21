//! Flick owns the assistant. This connection exists only while its page is open.
use crate::{Action, Rows};
use serde_json::{json, Value};
use std::{io, os::windows::io::AsRawHandle, path::Path, sync::mpsc};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::windows::named_pipe::ClientOptions,
    sync::mpsc as queue,
};
use windows::{
    core::PWSTR,
    Win32::{
        Foundation::*,
        Security::{Authorization::ConvertSidToStringSidW, *},
        System::{Pipes::GetNamedPipeServerProcessId, Threading::*},
    },
};
pub const UPDATED: u32 = crate::win::WM_APP_EVENT + 4;

struct Owned(HANDLE);
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe {
            let _ = CloseHandle(self.0);
        }
    }
}
unsafe fn user(process: HANDLE) -> windows::core::Result<String> {
    let mut token = HANDLE::default();
    OpenProcessToken(process, TOKEN_QUERY, &mut token)?;
    let token = Owned(token);
    let mut len = 0;
    let _ = GetTokenInformation(token.0, TokenUser, None, 0, &mut len);
    let mut bytes = vec![0usize; (len as usize).div_ceil(size_of::<usize>())];
    GetTokenInformation(
        token.0,
        TokenUser,
        Some(bytes.as_mut_ptr().cast()),
        len,
        &mut len,
    )?;
    let info = &*bytes.as_ptr().cast::<TOKEN_USER>();
    let mut sid = PWSTR::null();
    ConvertSidToStringSidW(info.User.Sid, &mut sid)?;
    let value = sid.to_string();
    let _ = LocalFree(Some(HLOCAL(sid.0.cast())));
    Ok(value?)
}
unsafe fn trusted(pipe: HANDLE, me: &str) -> windows::core::Result<bool> {
    let mut pid = 0;
    GetNamedPipeServerProcessId(pipe, &mut pid)?;
    let process = Owned(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid)?);
    let mut name = vec![0u16; 32768];
    let mut len = name.len() as u32;
    QueryFullProcessImageNameW(
        process.0,
        PROCESS_NAME_WIN32,
        PWSTR(name.as_mut_ptr()),
        &mut len,
    )?;
    let path = String::from_utf16_lossy(&name[..len as usize]);
    Ok(user(process.0)? == me
        && Path::new(&path)
            .file_name()
            .is_some_and(|s| s.eq_ignore_ascii_case("Flick.exe")))
}
fn hello(v: &Value) -> bool {
    v["hello"] == "flick" && v["version"] == 1
}
async fn connect(
    commands: queue::Receiver<Value>,
    publish: impl Fn(Value),
) -> Result<(), Box<dyn std::error::Error>> {
    let me = unsafe { user(GetCurrentProcess())? };
    let name = std::env::var("FLICK_NOOK_PIPE")
        .unwrap_or_else(|_| format!(r"\\.\pipe\Flick.Nook.v1.{me}"));
    if !name.starts_with(r"\\.\pipe\Flick.Nook.") {
        return Err("Invalid local pipe".into());
    }
    let pipe = ClientOptions::new().open(name)?;
    if !unsafe { trusted(HANDLE(pipe.as_raw_handle()), &me)? } {
        return Err("Unexpected server".into());
    }
    session(pipe, commands, publish).await
}
async fn session(
    mut pipe: impl tokio::io::AsyncRead + tokio::io::AsyncWrite + Unpin,
    mut commands: queue::Receiver<Value>,
    publish: impl Fn(Value),
) -> Result<(), Box<dyn std::error::Error>> {
    let mut ready = false;
    let mut line = vec![];
    let mut buf = [0; 8192];
    loop {
        tokio::select! {
        cmd=commands.recv()=>{
        let Some(cmd)=cmd else{return Ok(())};
        if ready {
        let mut bytes=serde_json::to_vec(&cmd)?;bytes.push(b'\n');
        tokio::time::timeout(std::time::Duration::from_secs(2),pipe.write_all(&bytes)).await??;
        }
        }
        n=pipe.read(&mut buf)=>{
        let n=n?;if n==0{return Err(io::Error::from(io::ErrorKind::UnexpectedEof).into())}
        for b in &buf[..n]{
        if *b!=b'\n'{if line.len()>=1_000_000{return Err("Long message".into())}line.push(*b);continue}
        let mut v:Value=serde_json::from_slice(&line)?;line.clear();
        if !ready { if !hello(&v){return Err("Protocol mismatch".into())} ready=true;
        }else if v["state"].is_object(){publish(v["state"].take());}
        }
        }
        }
    }
}

pub struct Link {
    tx: queue::Sender<Value>,
    rx: mpsc::Receiver<Value>,
    state: Value,
    pub hint: String,
    number: u64,
}
impl Link {
    pub fn new(h: HWND) -> Self {
        let (tx, commands) = queue::channel(16);
        let (out, rx) = mpsc::channel();
        let handle = h.0 as usize;
        std::thread::spawn(move || {
            let publish = |v| {
                if out.send(v).is_ok() {
                    crate::win::post(HWND(handle as _), UPDATED, 0, 0)
                }
            };
            if let Ok(rt) = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
            {
                let _ = rt.block_on(connect(commands, &publish));
            }
            publish(Value::Null);
        });
        Self {
            tx,
            rx,
            state: Value::Null,
            hint: "Connecting to Flick…".into(),
            number: 0,
        }
    }
    pub fn update(&mut self) {
        while let Ok(s) = self.rx.try_recv() {
            if self.state.is_null() && !s.is_null() {
                let _ = self.tx.try_send(json!({"do":"opened"}));
            }
            self.number = self.number.max(s["draftNumber"].as_u64().unwrap_or(0));
            self.hint = if s.is_null() {
                "Open Flick and allow Nook, then retry".into()
            } else {
                "Type a request for Flick".into()
            };
            self.state = s;
        }
    }
    pub fn send(&mut self, verb: &str, text: &str) -> bool {
        let cmd = if verb == "submit" {
            if text.trim().is_empty()
                || text.chars().count() > 20000
                || self.state["canSubmit"] != true
            {
                return false;
            }
            self.number = self.number.saturating_add(1);
            json!({"do":verb,"text":text,"number":self.number})
        } else {
            json!({"do":verb})
        };
        self.tx.try_send(cmd).is_ok()
    }
    pub fn rows(&self) -> Rows {
        let s = &self.state;
        let mut rows = vec![];
        if s.is_null() {
            rows.push(("Retry connection".into(), Action::Flick));
        } else {
            rows.push((
                format!("Flick · {}", s["phase"].as_str().unwrap_or("Connected")),
                Action::Idle,
            ));
            if s["canSubmit"] == true {
                rows.push(("Send to Flick".into(), Action::FlickDo("submit")));
            }
            if s["busy"] == true {
                rows.push(("Pause task".into(), Action::FlickDo("pause")));
                rows.push(("Stop task".into(), Action::FlickDo("stop")));
            }
            if s["paused"] == true {
                rows.push(("Resume task".into(), Action::FlickDo("resume")));
            }
            if s["call"] == true {
                rows.push((
                    (if s["muted"] == true { "Unmute" } else { "Mute" }).into(),
                    Action::FlickDo("mute"),
                ));
                rows.push(("End call".into(), Action::FlickDo("hangup")));
            } else {
                rows.push(("Start voice call".into(), Action::FlickDo("talk")));
            }
            if s["access"].as_str().is_some_and(|v| !v.is_empty()) {
                rows.push((
                    "Close this page to review approval in Flick".into(),
                    Action::Back,
                ));
            }
            for key in ["hint", "caption", "reply", "answer"] {
                if let Some(text) = s[key].as_str().filter(|t| !t.is_empty()) {
                    for line in text.lines() {
                        let chars: Vec<_> = line.chars().collect();
                        for chunk in chars.chunks(38) {
                            rows.push((chunk.iter().collect(), Action::Idle));
                        }
                    }
                }
            }
        }
        rows.push(("Disconnect and return to Nook".into(), Action::Back));
        rows
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn version_and_identity() {
        assert!(hello(&json!({"hello":"flick","version":1})));
        assert!(!hello(&json!({"hello":"flick","version":2})));
        assert!(unsafe { user(GetCurrentProcess()) }
            .unwrap()
            .starts_with("S-1-"));
    }

    #[test]
    fn session_closes_on_eof_or_invalid_input() {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(async {
                for bytes in [
                    b"bad json\n".as_slice(),
                    b"{\"hello\":\"flick\",\"version\":2}\n",
                    b"{\"hello\":\"flick\",\"version\":1}\n{\"state\":{\"phase\":\"Ready\"}}\n",
                ] {
                    let (mut server, client) = tokio::io::duplex(256);
                    server.write_all(bytes).await.unwrap();
                    drop(server);
                    let (_tx, rx) = queue::channel(2);
                    let (out, updates) = mpsc::channel();
                    assert!(session(client, rx, |v| out.send(v).unwrap()).await.is_err());
                    assert_eq!(updates.try_recv().is_ok(), bytes.ends_with(b"}}\n"));
                }
            });
    }
}
