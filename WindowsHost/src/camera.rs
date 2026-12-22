//! The camera, for the mirror. On from `start` to `stop`, and only then.
use crate::draw::pictures::{self, Picture};
use crate::util::{self, num, yes, Noted};
use crate::{answer, post};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering::*};
use std::sync::mpsc::{channel, Sender};
use std::sync::Mutex;
use windows::core::{Interface, Result, HSTRING};
use windows::Foundation::TypedEventHandler;
use windows::Graphics::Imaging::BitmapSize;
use windows::Media::Capture::Frames::*;
use windows::Media::Capture::*;
use windows::Storage::Streams::{Buffer, DataReader};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Imaging::*;
use windows::Win32::System::Com::StructuredStorage::*;
use windows::Win32::System::Registry::HKEY_CURRENT_USER;
use windows::Win32::System::WinRT::*;

static STOP: Mutex<Option<Sender<()>>> = Mutex::new(None);
static NOW: Mutex<Option<(i32, i32, Vec<u8>)>> = Mutex::new(None);
static BUSY: AtomicBool = AtomicBool::new(false);

pub fn call(what: &str, v: &Value) -> Option<Value> {
    match what {
        "allowed" => {
            let k = "Software\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\webcam";
            let no = |k: &str| util::reg_text(HKEY_CURRENT_USER, k, "Value").as_deref() == Some("Deny");
            Some(json!({"denied": no(k) || no(&format!("{k}\\NonPackaged"))}))
        }
        "start" => {
            let ask = v["ask"].as_i64()?;
            let (tx, rx) = channel();
            *STOP.lock().unwrap() = Some(tx);
            std::thread::spawn(move || unsafe {
                let _ = RoInitialize(RO_INIT_MULTITHREADED);
                let mut told = false;
                let r = run(&rx, &mut || {
                    told = true;
                    answer(ask, json!({"ok": true}));
                });
                let _ = r.noted("camera");
                if !told {
                    answer(ask, json!({"ok": false}));
                }
                *NOW.lock().unwrap() = None;
            });
            None
        }
        "stop" => {
            STOP.lock().unwrap().take();
            None
        }
        "photo" => {
            let (ask, aspect, flip) = (v["ask"].as_i64()?, num(v, "aspect"), yes(v, "flip"));
            let now = NOW.lock().unwrap().clone();
            std::thread::spawn(move || {
                unsafe {
                    let _ = RoInitialize(RO_INIT_MULTITHREADED);
                }
                let j = now.and_then(|(w, h, p)| unsafe { jpeg(w, h, p, aspect, flip) }.noted("photo"));
                answer(ask, j.map(|j| json!(util::base64(&j))).unwrap_or(Value::Null));
            });
            None
        }
        _ => None,
    }
}
unsafe fn run(done: &std::sync::mpsc::Receiver<()>, ready: &mut dyn FnMut()) -> Result<()> {
    let c = MediaCapture::new()?;
    let o = MediaCaptureInitializationSettings::new()?;
    o.SetStreamingCaptureMode(StreamingCaptureMode::Video)?;
    o.SetSharingMode(MediaCaptureSharingMode::SharedReadOnly)?;
    o.SetMemoryPreference(MediaCaptureMemoryPreference::Cpu)?;
    c.InitializeWithSettingsAsync(&o)?.join()?;
    let gone = || done.try_recv().is_err_and(|e| e == std::sync::mpsc::TryRecvError::Disconnected);
    if gone() {
        return c.Close();
    }
    let s = c.FrameSources()?.into_iter().filter_map(|e| e.Value().ok()).find(|s| s.Info().and_then(|i| i.SourceKind()).ok() == Some(MediaFrameSourceKind::Color)).ok_or_else(|| windows::core::Error::from(E_FAIL))?;
    let f = s.CurrentFormat()?.VideoFormat()?;
    let (w, h) = (f.Width()? as f64, f.Height()? as f64);
    let k = (1280. / w.max(h).max(1.)).min(1.);
    let size = BitmapSize { Width: (w * k).max(1.) as u32, Height: (h * k).max(1.) as u32 };
    let r = c.CreateFrameReaderWithSubtypeAndSizeAsync(&s, &HSTRING::from("BGRA8"), size)?.join()?;
    BUSY.store(false, Release);
    let t = r.FrameArrived(&TypedEventHandler::<MediaFrameReader, MediaFrameArrivedEventArgs>::new(move |r, _| {
        if let Some(r) = r.as_ref() {
            if let Ok(f) = r.TryAcquireLatestFrame() {
                let got = read(&f);
                let _ = f.Close();
                if let Ok((w, h, p)) = got {
                    show(w, h, p);
                }
            }
        }
        Ok(())
    }))?;
    if r.StartAsync()?.join()? != MediaFrameReaderStartStatus::Success {
        return Err(E_FAIL.into());
    }
    ready();
    let _ = done.recv();
    let _ = r.RemoveFrameArrived(t);
    let _ = r.StopAsync().and_then(|s| s.join());
    r.Close()?;
    c.Close()
}
fn read(f: &MediaFrameReference) -> Result<(i32, i32, Vec<u8>)> {
    let b = f.VideoMediaFrame()?.SoftwareBitmap()?;
    let (w, h) = (b.PixelWidth()?, b.PixelHeight()?);
    let n = (w * h * 4) as u32;
    let buf = Buffer::Create(n)?;
    b.CopyToBuffer(&buf)?;
    let mut p = vec![0; n as usize];
    DataReader::FromBuffer(&buf)?.ReadBytes(&mut p)?;
    p.iter_mut().skip(3).step_by(4).for_each(|a| *a = 255);
    Ok((w, h, p))
}
fn show(w: i32, h: i32, p: Vec<u8>) {
    // While one is still on its way to Nook, the next is only kept for a photo.
    let send = !BUSY.swap(true, AcqRel);
    if send {
        let id = pictures::keep(Picture { w, h, pixels: p.clone() });
        post("camera.frame", json!({"picture": id}));
    }
    *NOW.lock().unwrap() = Some((w, h, p));
}
pub fn taken() {
    BUSY.store(false, Release);
}
/// The photo as it was framed: the middle of the picture, the shape the mirror was.
unsafe fn jpeg(w: i32, h: i32, p: Vec<u8>, aspect: f64, flip: bool) -> Result<Vec<u8>> {
    let a = if aspect > 0. { aspect } else { w as f64 / h as f64 };
    let (cw, ch) = if w as f64 / h as f64 > a { ((h as f64 * a) as i32, h) } else { (w, (w as f64 / a) as i32) };
    let (cw, ch) = (cw.clamp(1, w), ch.clamp(1, h));
    let (x, y) = ((w - cw) / 2, (h - ch) / 2);
    let mut rgb = Vec::with_capacity((cw * ch * 3) as usize);
    for r in y..y + ch {
        for c in 0..cw {
            let c = if flip { x + cw - 1 - c } else { x + c };
            let i = ((r * w + c) * 4) as usize;
            rgb.extend_from_slice(&p[i..i + 3]);
        }
    }
    let f = pictures::wic().ok_or(E_FAIL)?;
    let s = CreateStreamOnHGlobal(HGLOBAL::default(), true)?;
    let e = f.CreateEncoder(&GUID_ContainerFormatJpeg, std::ptr::null())?;
    e.Initialize(&s, WICBitmapEncoderNoCache)?;
    let mut o = None;
    let mut fr = None;
    e.CreateNewFrame(&mut fr, &mut o)?;
    let fr = fr.ok_or(E_FAIL)?;
    fr.Initialize(o.as_ref())?;
    fr.SetSize(cw as u32, ch as u32)?;
    let mut fmt = GUID_WICPixelFormat24bppBGR;
    fr.SetPixelFormat(&mut fmt)?;
    fr.WritePixels(ch as u32, (cw * 3) as u32, &rgb)?;
    fr.Commit()?;
    e.Commit()?;
    let g = GetHGlobalFromStream(&s)?;
    let mut st = Default::default();
    s.cast::<windows::Win32::System::Com::IStream>()?.Stat(&mut st, windows::Win32::System::Com::STATFLAG_NONAME)?;
    let q = windows::Win32::System::Memory::GlobalLock(g);
    let out = std::slice::from_raw_parts(q as *const u8, st.cbSize as usize).to_vec();
    let _ = windows::Win32::System::Memory::GlobalUnlock(g);
    Ok(out)
}
