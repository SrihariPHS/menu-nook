//! Speakers, how loud they are, how bright the screen is, speaking aloud, and the sounds Nook makes.
use crate::post;
use crate::util::{self, int, num, text, yes, Noted};
use serde_json::{json, Value};
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering::*};
use std::sync::mpsc::{channel, Sender};
use std::sync::Mutex;
use windows::core::{implement, interface, IUnknown, IUnknown_Vtbl, Result, BOOL, BSTR, GUID, HRESULT, HSTRING, PCWSTR};
use windows::Win32::Devices::FunctionDiscovery::*;
use windows::Win32::Foundation::PROPERTYKEY;
use windows::Win32::Media::Audio::Endpoints::*;
use windows::Win32::Media::Audio::*;
use windows::Win32::Media::Speech::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::Registry::HKEY_CURRENT_USER;
use windows::Win32::System::Wmi::*;
use windows::Win32::UI::WindowsAndMessaging::{SystemParametersInfoW, SPI_GETSCREENREADER};

/// Windows names speakers by long strings; Nook by a number.
static NAMES: Mutex<Vec<String>> = Mutex::new(vec![]);
thread_local! {
    static HEARING: RefCell<Option<(IMMDeviceEnumerator, IMMNotificationClient)>> = const { RefCell::new(None) };
    static LEVEL: RefCell<Option<(i64, IAudioEndpointVolume, IAudioEndpointVolumeCallback)>> = const { RefCell::new(None) };
}

/// Choosing where sound goes has no published way; this is the one the Settings app uses.
#[interface("f8679f50-850a-41cf-9c72-430f290290c8")]
unsafe trait IPolicyConfig: IUnknown {
    fn a(&self) -> HRESULT;
    fn b(&self) -> HRESULT;
    fn c(&self) -> HRESULT;
    fn d(&self) -> HRESULT;
    fn e(&self) -> HRESULT;
    fn f(&self) -> HRESULT;
    fn g(&self) -> HRESULT;
    fn h(&self) -> HRESULT;
    fn i(&self) -> HRESULT;
    fn j(&self) -> HRESULT;
    fn set_default(&self, id: PCWSTR, role: ERole) -> HRESULT;
}
const POLICY: GUID = GUID::from_u128(0x870af99c_171d_4f9e_af0d_e63df40c2bc9);

fn devices() -> Option<IMMDeviceEnumerator> {
    HEARING.with(|e| {
        let mut e = e.borrow_mut();
        if e.is_none() {
            let d: IMMDeviceEnumerator = unsafe { CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL) }.noted("sound")?;
            let ear: IMMNotificationClient = Ear.into();
            unsafe {
                let _ = d.RegisterEndpointNotificationCallback(&ear);
            }
            *e = Some((d, ear));
        }
        e.as_ref().map(|x| x.0.clone())
    })
}
fn number(d: &IMMDevice) -> Option<i64> {
    let id = unsafe { util::taken(d.GetId().ok()?) };
    let mut n = NAMES.lock().unwrap();
    Some(match n.iter().position(|x| *x == id) {
        Some(i) => i as i64 + 1,
        None => {
            n.push(id);
            n.len() as i64
        }
    })
}
fn device(n: i64) -> Option<IMMDevice> {
    let id = NAMES.lock().unwrap().get((n - 1).max(0) as usize)?.clone();
    unsafe { devices()?.GetDevice(&HSTRING::from(id)).ok() }
}
fn volume(n: i64) -> Option<IAudioEndpointVolume> {
    if let Some(v) = LEVEL.with(|l| l.borrow().as_ref().filter(|x| x.0 == n).map(|x| x.1.clone())) {
        return Some(v);
    }
    let v: IAudioEndpointVolume = unsafe { device(n)?.Activate(CLSCTX_ALL, None) }.noted("volume")?;
    Some(v)
}
fn current() -> Option<i64> {
    let n = number(unsafe { &devices()?.GetDefaultAudioEndpoint(eRender, eMultimedia).ok()? })?;
    // Changes to how loud it is are heard for the one in use.
    if LEVEL.with(|l| l.borrow().as_ref().is_none_or(|x| x.0 != n)) {
        if let Some((_, v, c)) = LEVEL.with(|l| l.take()) {
            unsafe {
                let _ = v.UnregisterControlChangeNotify(&c);
            }
        }
        if let Some(v) = volume(n) {
            let c: IAudioEndpointVolumeCallback = Ear.into();
            unsafe {
                let _ = v.RegisterControlChangeNotify(&c);
            }
            LEVEL.with(|l| *l.borrow_mut() = Some((n, v, c)));
        }
    }
    Some(n)
}

#[implement(IMMNotificationClient, IAudioEndpointVolumeCallback)]
struct Ear;
impl IMMNotificationClient_Impl for Ear_Impl {
    fn OnDeviceStateChanged(&self, _: &PCWSTR, _: DEVICE_STATE) -> Result<()> {
        post("sound.device", Value::Null);
        Ok(())
    }
    fn OnDeviceAdded(&self, _: &PCWSTR) -> Result<()> {
        Ok(())
    }
    fn OnDeviceRemoved(&self, _: &PCWSTR) -> Result<()> {
        Ok(())
    }
    fn OnDefaultDeviceChanged(&self, flow: EDataFlow, role: ERole, _: &PCWSTR) -> Result<()> {
        if flow == eRender && role == eMultimedia {
            post("sound.device", Value::Null);
        }
        Ok(())
    }
    fn OnPropertyValueChanged(&self, _: &PCWSTR, _: &PROPERTYKEY) -> Result<()> {
        Ok(())
    }
}
impl IAudioEndpointVolumeCallback_Impl for Ear_Impl {
    fn OnNotify(&self, _: *mut AUDIO_VOLUME_NOTIFICATION_DATA) -> Result<()> {
        post("sound.level", Value::Null);
        Ok(())
    }
}

/// Whether someone has the screen read to them. Others say so through Windows; its own Narrator only here.
fn reading() -> bool {
    let mut on = BOOL(0);
    let told = unsafe { SystemParametersInfoW(SPI_GETSCREENREADER, 0, Some((&raw mut on).cast()), Default::default()) }.is_ok() && on.as_bool();
    told || util::reg_num(HKEY_CURRENT_USER, "Software\\Microsoft\\Narrator\\NoRoam", "RunningState") == Some(1)
}
/// Says something aloud. Waking the voice can take Windows seconds, so it has a thread of its own.
fn speak(words: &str) {
    static VOICE: Mutex<Option<Sender<String>>> = Mutex::new(None);
    let mut to = VOICE.lock().unwrap();
    let to = to.get_or_insert_with(|| {
        let (tx, rx) = channel::<String>();
        std::thread::spawn(move || unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
            let voice: Option<ISpVoice> = CoCreateInstance(&SpVoice, None, CLSCTX_ALL).noted("voice");
            while let Ok(s) = rx.recv() {
                if let Some(v) = &voice {
                    let _ = v.Speak(&HSTRING::from(s), (SPF_ASYNC.0 | SPF_PURGEBEFORESPEAK.0 | SPF_IS_NOT_XML.0) as u32, None);
                }
            }
        });
        tx
    });
    let _ = to.send(words.into());
}

pub fn call(kind: &str, what: &str, v: &Value) -> Option<Value> {
    unsafe {
        match (kind, what) {
            ("say", _) => {
                if reading() {
                    speak(text(v, "text"));
                }
                None
            }
            ("screen", _) => bright().map(|b| {
                watch();
                json!({"level": b as f64 / 100.})
            }),
            (_, "now") => Some(json!({"device": current()?})),
            (_, "all") => {
                let c = devices()?.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE).ok()?;
                Some(json!((0..c.GetCount().ok()?).filter_map(|i| Some(json!({"device": number(&c.Item(i).ok()?)?}))).collect::<Vec<_>>()))
            }
            (_, "use") => {
                let id = HSTRING::from(NAMES.lock().unwrap().get((int(v, "device") - 1).max(0) as usize)?.clone());
                let p: IPolicyConfig = CoCreateInstance(&POLICY, None, CLSCTX_ALL).noted("choosing speakers")?;
                for r in [eConsole, eMultimedia, eCommunications] {
                    let _ = p.set_default(PCWSTR(id.as_ptr()), r).ok().noted("choosing speakers");
                }
                None
            }
            (_, "level") => {
                let e = volume(int(v, "device"))?;
                Some(json!({"level": e.GetMasterVolumeLevelScalar().ok()?, "muted": e.GetMute().ok()?.as_bool()}))
            }
            (_, "set") => {
                let _ = volume(int(v, "device"))?.SetMasterVolumeLevelScalar(num(v, "level") as f32, std::ptr::null());
                None
            }
            (_, "mute") => {
                let _ = volume(int(v, "device"))?.SetMute(yes(v, "on"), std::ptr::null());
                None
            }
            (_, "name") => {
                let s = device(int(v, "device"))?.OpenPropertyStore(STGM_READ).ok()?;
                let word = |k: &PROPERTYKEY| s.GetValue(k).ok().map(|p| p.to_string()).filter(|s| !s.is_empty());
                let form = s.GetValue(&PKEY_AudioEndpoint_FormFactor).ok().and_then(|p| u32::try_from(&p).ok()).unwrap_or(0);
                let kind = match form {
                    3 | 5 => "headphones",
                    9 => "screen",
                    _ => "speakers",
                };
                // "Headphones (AirPods Pro)": what is in brackets is what people call it. Built-in speakers are just speakers.
                let own = word(&PKEY_DeviceInterface_FriendlyName).map(|n| n.trim_end_matches(" Stereo").trim_end_matches(" - Find My").to_string());
                let plain = word(&PKEY_Device_DeviceDesc);
                let made = own.as_deref().is_some_and(|o| o.contains("Audio") || o.contains("Realtek") || o.contains("Sound"));
                Some(json!({"name": if made && kind != "screen" { plain.or(own) } else { own.or(plain) }, "kind": kind}))
            }
            (_, "play") => {
                play(text(v, "name"));
                None
            }
            _ => None,
        }
    }
}

// MARK: Sounds

/// Nook's own versions of the Mac's alert sounds, made here: Apple's recordings are Apple's. Each is a few pure notes,
/// one after another or together: how high, when, how long it rings, how loud.
fn notes(name: &str) -> &'static [(f32, f32, f32, f32)] {
    match name {
        "Ping" => &[(1318.5, 0., 0.5, 0.5), (2637., 0., 0.25, 0.15)],
        "Hero" => &[(523.3, 0., 0.5, 0.35), (784., 0.09, 0.55, 0.35), (1046.5, 0.18, 0.8, 0.4)],
        "Submarine" => &[(392., 0., 0.7, 0.45), (396., 0., 0.7, 0.25), (784., 0.02, 0.4, 0.1)],
        "Funk" => &[(196., 0., 0.12, 0.5), (293.7, 0.08, 0.18, 0.45)],
        "Purr" => &[(220., 0., 0.09, 0.35), (220., 0.06, 0.09, 0.4), (233., 0.12, 0.09, 0.4), (247., 0.18, 0.16, 0.35)],
        "Pop" => &[(880., 0., 0.045, 0.6), (440., 0., 0.06, 0.3)],
        "Blow" => &[(587.3, 0., 0.35, 0.3), (880., 0.03, 0.3, 0.2), (293.7, 0., 0.4, 0.25)],
        "Bottle" => &[(740., 0., 0.12, 0.5), (988., 0.07, 0.2, 0.35)],
        "Frog" => &[(311., 0., 0.07, 0.5), (370., 0.08, 0.09, 0.5), (311., 0.16, 0.12, 0.45)],
        "Morse" => &[(1000., 0., 0.05, 0.45), (1000., 0.1, 0.05, 0.45), (1000., 0.2, 0.12, 0.45)],
        "Sosumi" => &[(659.3, 0., 0.3, 0.4), (830.6, 0.05, 0.3, 0.35), (987.8, 0.1, 0.45, 0.35)],
        "Tink" => &[(2349., 0., 0.09, 0.45), (4698., 0., 0.05, 0.12)],
        "Basso" => &[(130.8, 0., 0.35, 0.55), (196., 0., 0.25, 0.25)],
        _ => &[(1568., 0., 0.9, 0.35), (2093., 0.005, 0.7, 0.3), (3136., 0., 0.4, 0.14), (4186., 0., 0.2, 0.07)],
    }
}
fn wave(name: &str) -> Vec<u8> {
    const RATE: u32 = 44100;
    let n = notes(name);
    let long = n.iter().map(|x| x.1 + x.2 * 2.2).fold(0., f32::max);
    let count = (long * RATE as f32) as usize;
    let mut b = Vec::with_capacity(44 + count * 2);
    b.extend(b"RIFF");
    b.extend((36 + count as u32 * 2).to_le_bytes());
    b.extend(b"WAVEfmt ");
    b.extend(16u32.to_le_bytes());
    b.extend([1, 0, 1, 0]);
    b.extend(RATE.to_le_bytes());
    b.extend((RATE * 2).to_le_bytes());
    b.extend([2, 0, 16, 0]);
    b.extend(b"data");
    b.extend((count as u32 * 2).to_le_bytes());
    for i in 0..count {
        let t = i as f32 / RATE as f32;
        let mut s = 0.;
        for &(f, at, ring, loud) in n {
            let u = t - at;
            if u > 0. {
                s += (u * f * std::f32::consts::TAU).sin() * loud * (-u * 3. / ring).exp() * (u / 0.003).min(1.);
            }
        }
        // Fades out over the last of it, so it never ends on a click.
        s *= ((long - t) / 0.02).clamp(0., 1.);
        b.extend(((s.clamp(-1., 1.) * 22000.) as i16).to_le_bytes());
    }
    b
}
fn play(name: &str) {
    if name.is_empty() || name == "beep" {
        unsafe {
            let _ = windows::Win32::System::Diagnostics::Debug::MessageBeep(windows::Win32::UI::WindowsAndMessaging::MB_OK);
        }
        return;
    }
    let name = name.to_string();
    std::thread::spawn(move || {
        let w = wave(&name);
        unsafe {
            let _ = PlaySoundW(PCWSTR(w.as_ptr().cast()), None, SND_MEMORY | SND_SYNC | SND_NODEFAULT);
        }
    });
}

// MARK: Brightness

pub fn wmi(space: &str) -> Option<IWbemServices> {
    unsafe {
        let l: IWbemLocator = CoCreateInstance(&WbemLocator, None, CLSCTX_ALL).noted("wmi")?;
        let s = l.ConnectServer(&BSTR::from(space), &BSTR::new(), &BSTR::new(), &BSTR::new(), 0, &BSTR::new(), None).ok()?;
        let _ = CoSetProxyBlanket(&s, 10, 0, None, RPC_C_AUTHN_LEVEL_CALL, RPC_C_IMP_LEVEL_IMPERSONATE, None, EOAC_NONE);
        Some(s)
    }
}
/// A number out of the first answer to a question.
pub fn ask(s: &IWbemServices, q: &str, fields: &[&str]) -> Vec<Vec<f64>> {
    let mut out = vec![];
    unsafe {
        let Ok(e) = s.ExecQuery(&BSTR::from("WQL"), &BSTR::from(q), WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY, None) else { return out };
        loop {
            let (mut r, mut n) = ([None], 0);
            if e.Next(3000, &mut r, &mut n).is_err() || n == 0 {
                return out;
            }
            if let Some(o) = &r[0] {
                out.push(fields.iter().map(|f| figure(o, f)).collect());
            }
        }
    }
}
unsafe fn figure(o: &IWbemClassObject, f: &str) -> f64 {
    let mut v = Default::default();
    if o.Get(&HSTRING::from(f), 0, &mut v, None, None).is_err() {
        return f64::NAN;
    }
    f64::try_from(&v).ok().or_else(|| v.to_string().parse().ok()).unwrap_or(f64::NAN)
}
fn bright() -> Option<u8> {
    // Only screens that are part of the computer say.
    let s = wmi("ROOT\\WMI")?;
    ask(&s, "SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE", &["CurrentBrightness"]).first().map(|r| r[0]).filter(|n| n.is_finite()).map(|n| n as u8)
}
fn watch() {
    static ON: AtomicBool = AtomicBool::new(false);
    if ON.swap(true, AcqRel) {
        return;
    }
    std::thread::spawn(|| unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let Some(s) = wmi("ROOT\\WMI") else { return };
        let Some(e) = s.ExecNotificationQuery(&BSTR::from("WQL"), &BSTR::from("SELECT * FROM WmiMonitorBrightnessEvent"), WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY, None).noted("brightness") else { return };
        loop {
            let (mut r, mut n) = ([None], 0);
            if e.Next(-1, &mut r, &mut n).is_err() || n == 0 {
                return;
            }
            if let Some(b) = r[0].as_ref().map(|o| figure(o, "Brightness")).filter(|b| b.is_finite()) {
                post("screen.brightness", json!({"level": b / 100.}));
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sounds_are_waves_that_end_quietly() {
        for n in ["Glass", "Pop", "Submarine", "Anything"] {
            let w = wave(n);
            assert_eq!(&w[..4], b"RIFF");
            assert_eq!(u32::from_le_bytes(w[40..44].try_into().unwrap()) as usize, w.len() - 44);
            assert!(i16::from_le_bytes(w[w.len() - 2..].try_into().unwrap()).abs() < 40);
        }
    }
}
