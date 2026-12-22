//! Web pages, drawn by Edge's engine into the layer under Nook's own drawing.
use crate::util::{self, int, list, num, path, text, yes, Noted};
use crate::window::{self, desk, Win};
use crate::{answer, tell};
use serde_json::{json, Value};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use webview2_com::{Microsoft::Web::WebView2::Win32::*, *};
use windows::core::{Interface, Result, BOOL, HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Direct2D::ID2D1Geometry;
use windows::Win32::UI::Shell::SHCreateMemStream;
use windows::UI::Composition::{ContainerVisual, Visual};
use windows_numerics::{Matrix3x2, Vector2};

struct Live {
    ctl: ICoreWebView2Controller,
    comp: ICoreWebView2CompositionController,
    view: ICoreWebView2,
}
struct Page {
    id: i64,
    kept: bool,
    /// Videos wait for a press.
    hold: bool,
    live: RefCell<Option<Live>>,
    /// Asked for before the engine was ready.
    waiting: RefCell<Vec<(String, Value)>>,
    /// The clip, and in it the page.
    frame: RefCell<Option<(ContainerVisual, ContainerVisual)>>,
    owner: Cell<i32>,
    size: Cell<(i32, i32, u32)>,
    html: RefCell<String>,
    refused: Cell<bool>,
    showing: Cell<bool>,
    lines: RefCell<Vec<String>>,
    scale: Cell<f32>,
    closed: Cell<bool>,
}
thread_local! {
    static PAGES: RefCell<HashMap<i64, Rc<Page>>> = RefCell::new(HashMap::new());
    static ENGINE: RefCell<Engine> = const { RefCell::new(Engine::None) };
    static SAVING: RefCell<HashMap<i64, (ICoreWebView2DownloadStartingEventArgs, Option<ICoreWebView2Deferral>)>> = RefCell::new(HashMap::new());
    static LAST: Cell<i64> = const { Cell::new(0) };
    /// The page under the pointer, and the pointer it asked for.
    static OVER: Cell<(i64, u32)> = const { Cell::new((0, 0)) };
}
enum Engine {
    None,
    Coming(Vec<Rc<Page>>),
    Here(ICoreWebView2Environment),
    Missing,
}
fn page(id: i64) -> Option<Rc<Page>> {
    PAGES.with(|p| p.borrow().get(&id).cloned())
}
fn h(s: &str) -> HSTRING {
    HSTRING::from(s)
}
unsafe fn read(f: impl FnOnce(*mut PWSTR) -> Result<()>) -> String {
    let mut p = PWSTR::null();
    if f(&mut p).is_ok() { util::taken(p) } else { String::new() }
}
unsafe fn flag(f: impl FnOnce(*mut BOOL) -> Result<()>) -> bool {
    let mut b = BOOL(0);
    f(&mut b).is_ok() && b.as_bool()
}

pub fn call(what: &str, v: &Value) -> Option<Value> {
    let id = int(v, "id");
    match what {
        "open" => {
            let p = Rc::new(Page {
                id,
                kept: yes(v, "kept"),
                hold: yes(v, "hold"),
                live: RefCell::new(None),
                waiting: RefCell::new(vec![]),
                frame: RefCell::new(None),
                owner: Cell::new(0),
                size: Cell::new((0, 0, 0)),
                html: RefCell::new(String::new()),
                refused: Cell::new(false),
                showing: Cell::new(false),
                lines: RefCell::new(vec![]),
                scale: Cell::new(1.),
                closed: Cell::new(false),
            });
            PAGES.with(|a| a.borrow_mut().insert(id, p.clone()));
            begin(p);
            None
        }
        "close" => {
            if let Some(p) = PAGES.with(|a| a.borrow_mut().remove(&id)) {
                p.closed.set(true);
                if OVER.get().0 == id {
                    OVER.set((0, 0));
                }
                if let Some((f, _)) = p.frame.take() {
                    away(&f);
                }
                if let Some(l) = p.live.take() {
                    unsafe {
                        let _ = l.ctl.Close();
                    }
                }
            }
            None
        }
        "do" | "ask" | "wait" => {
            let p = page(id)?;
            let what = if what == "do" { text(v, "what") } else { what };
            if p.live.borrow().is_some() {
                act(&p, what, v);
            } else if ENGINE.with(|e| matches!(&*e.borrow(), Engine::Missing)) {
                missing(&p, what, v);
            } else {
                p.waiting.borrow_mut().push((what.into(), v.clone()));
            }
            None
        }
        "refuse" => {
            page(id)?.refused.set(true);
            None
        }
        "saveTo" => {
            if let Some((a, d)) = SAVING.with(|s| s.borrow_mut().remove(&int(v, "key"))) {
                unsafe {
                    let to = path(text(v, "path"));
                    let _ = if to.is_empty() { a.SetCancel(true) } else { a.SetResultFilePath(&h(&to)) };
                    if let Some(d) = d {
                        let _ = d.Complete();
                    }
                }
            }
            None
        }
        "menu" => {
            *page(id)?.lines.borrow_mut() = list(v, "items");
            None
        }
        "forget" => {
            let ask = int(v, "ask");
            forget(ask);
            None
        }
        "get" => {
            let (ask, url) = (int(v, "ask"), text(v, "url").to_string());
            std::thread::spawn(move || answer(ask, crate::update::get(&url, 4_000_000).map(|b| json!(String::from_utf8_lossy(&b))).unwrap_or(Value::Null)));
            None
        }
        _ => None,
    }
}
/// No Edge engine on this computer: whoever asked still hears.
fn missing(p: &Page, what: &str, v: &Value) {
    match what {
        "forget" => answer(int(v, "ask"), json!(true)),
        "load" | "html" => {
            tell("web", json!({"id": p.id, "what": "fail", "code": -1, "url": text(v, "url"), "words": "Nook shows sites with Microsoft Edge WebView2, which isn’t on this PC. Install it from Microsoft and try again."}));
        }
        "ask" | "wait" => answer(int(v, "ask"), if what == "ask" { Value::Null } else { json!({"error": "no page"}) }),
        _ => {}
    }
}

// MARK: Getting one ready

fn begin(p: Rc<Page>) {
    let ready = ENGINE.with(|e| {
        let mut e = e.borrow_mut();
        match &mut *e {
            Engine::Here(v) => Some(Some(v.clone())),
            Engine::Coming(l) => {
                l.push(p.clone());
                Some(None)
            }
            Engine::Missing => Some(None),
            Engine::None => {
                *e = Engine::Coming(vec![p.clone()]);
                None
            }
        }
    });
    match ready {
        Some(Some(env)) => {
            let _ = unsafe { control(&env, p) }.noted("page");
        }
        Some(None) => {}
        None => unsafe {
            let o = CoreWebView2EnvironmentOptions::default();
            // Pages of Nook's own play what they are given without a press, as they do on a Mac.
            o.set_additional_browser_arguments("--autoplay-policy=no-user-gesture-required --disable-features=msSmartScreenProtection,ElasticOverscroll --msWebView2CancelInitialNavigation".into());
            let o: ICoreWebView2EnvironmentOptions = o.into();
            let dir = util::data().join("Web");
            let done = CreateCoreWebView2EnvironmentCompletedHandler::create(Box::new(|r, env| {
                engine(r.noted("engine").and(env));
                Ok(())
            }));
            if CreateCoreWebView2EnvironmentWithOptions(PCWSTR::null(), &h(&dir.to_string_lossy()), &o, &done).noted("engine").is_none() {
                engine(None);
            }
        },
    }
}
fn engine(env: Option<ICoreWebView2Environment>) {
    let was = ENGINE.with(|e| e.replace(env.clone().map(Engine::Here).unwrap_or(Engine::Missing)));
    if let Engine::Coming(l) = was {
        for p in l {
            match &env {
                Some(env) => {
                    let _ = unsafe { control(env, p) }.noted("page");
                }
                None => {
                    for (w, v) in p.waiting.take() {
                        missing(&p, &w, &v);
                    }
                }
            }
        }
    }
}
unsafe fn control(env: &ICoreWebView2Environment, p: Rc<Page>) -> Result<()> {
    let e: ICoreWebView2Environment10 = env.cast()?;
    let o = e.CreateCoreWebView2ControllerOptions()?;
    o.SetIsInPrivateModeEnabled(!p.kept)?;
    let env = env.clone();
    let done = CreateCoreWebView2CompositionControllerCompletedHandler::create(Box::new(move |r, c| {
        if let (Some(()), Some(c)) = (r.noted("page"), c) {
            let _ = ready(&env, &p, c).noted("page");
        }
        Ok(())
    }));
    e.CreateCoreWebView2CompositionControllerWithOptions(desk(), &o, &done)
}
unsafe fn ready(env: &ICoreWebView2Environment, p: &Rc<Page>, comp: ICoreWebView2CompositionController) -> Result<()> {
    let ctl: ICoreWebView2Controller = comp.cast()?;
    if p.closed.get() {
        return ctl.Close();
    }
    let view = ctl.CoreWebView2()?;
    let s = view.Settings()?;
    s.SetIsStatusBarEnabled(false)?;
    s.SetAreDevToolsEnabled(false)?;
    s.SetIsZoomControlEnabled(false)?;
    if let Ok(s) = s.cast::<ICoreWebView2Settings6>() {
        s.SetIsPinchZoomEnabled(false)?;
        s.SetIsSwipeNavigationEnabled(false)?;
        s.SetIsPasswordAutosaveEnabled(false)?;
        s.SetIsGeneralAutofillEnabled(false)?;
    }
    if let Ok(c) = ctl.cast::<ICoreWebView2Controller3>() {
        c.SetShouldDetectMonitorScaleChanges(false)?;
        c.SetBoundsMode(COREWEBVIEW2_BOUNDS_MODE_USE_RAW_PIXELS)?;
        c.SetDefaultBackgroundColor(COREWEBVIEW2_COLOR { A: 0, R: 0, G: 0, B: 0 })?;
    }
    if let Some(l) = p.size.get().into() {
        let (w, h, _): (i32, i32, u32) = l;
        ctl.SetBounds(RECT { left: 0, top: 0, right: w.max(2), bottom: h.max(2) })?;
    }
    listen(env, p, &ctl, &comp, &view)?;
    // What pages of the Mac's say to Nook goes the same way here.
    let hello = "(()=>{if(!window.webkit||!window.webkit.messageHandlers){const h={postMessage:m=>window.chrome.webview.postMessage({nook:1,m})};try{Object.defineProperty(window,'webkit',{value:{messageHandlers:{nook:h}},configurable:true})}catch(e){}}})()";
    view.AddScriptToExecuteOnDocumentCreated(&h(hello), None)?;
    *p.live.borrow_mut() = Some(Live { ctl, comp, view });
    if let Some((_, inner)) = &*p.frame.borrow() {
        root(p, inner);
    }
    // Placed on the next drawing, which is asked for now.
    p.size.set((0, 0, 0));
    if let Some(w) = window::get(p.owner.get()) {
        w.dirty();
    }
    for (w, v) in p.waiting.take() {
        act(p, &w, &v);
    }
    Ok(())
}
fn root(p: &Page, inner: &ContainerVisual) {
    if let Some(l) = &*p.live.borrow() {
        unsafe {
            let _ = l.comp.SetRootVisualTarget(inner).noted("page layer");
        }
    }
}

// MARK: What it is told

fn act(p: &Rc<Page>, what: &str, v: &Value) {
    let _ = unsafe { on(p, what, v) }.noted(what);
}
unsafe fn on(p: &Rc<Page>, what: &str, v: &Value) -> Result<()> {
    let (view, ctl) = {
        let l = p.live.borrow();
        let Some(l) = &*l else { return Ok(()) };
        (l.view.clone(), l.ctl.clone())
    };
    match what {
        "dress" => {
            for s in list(v, "scripts") {
                view.AddScriptToExecuteOnDocumentCreated(&h(&s), None)?;
            }
            block(&view, &list(v, "hosts"))
        }
        "block" => block(&view, &list(v, "hosts")),
        "load" => view.Navigate(&h(text(v, "url"))),
        "html" => {
            let f = text(v, "folder");
            if !f.is_empty() {
                view.cast::<ICoreWebView2_3>()?.SetVirtualHostNameToFolderMapping(&h("nook.files"), &h(&path(f)), COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_ALLOW)?;
            }
            // Given as an address of its own, so what it shows sees an ordinary page.
            let first = p.html.replace(text(v, "html").into()).is_empty();
            if first {
                view.AddWebResourceRequestedFilter(&h("https://nook.page/*"), COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)?;
            }
            view.Navigate(&h("https://nook.page/"))
        }
        "reload" => view.Reload(),
        "back" => view.GoBack(),
        "ahead" => view.GoForward(),
        "stop" => view.Stop(),
        "agent" => {
            let s = text(v, "value");
            if s.is_empty() { Ok(()) } else { view.Settings()?.cast::<ICoreWebView2Settings2>()?.SetUserAgent(&h(s)) }
        }
        "zoom" => ctl.SetZoomFactor(num(v, "value").max(0.25)),
        "hold" => view.ExecuteScript(&h(if yes(v, "on") { "document.querySelectorAll('video,audio').forEach(m=>{if(!m.paused){m.dataset.nookHeld='1';m.pause()}})" } else { "document.querySelectorAll('[data-nook-held]').forEach(m=>{delete m.dataset.nookHeld;m.play()})" }), None),
        "run" => view.ExecuteScript(&h(text(v, "js")), None),
        "ask" => {
            let ask = int(v, "ask");
            view.ExecuteScript(
                &h(text(v, "js")),
                &ExecuteScriptCompletedHandler::create(Box::new(move |_, s| {
                    answer(ask, serde_json::from_str(&s).unwrap_or(Value::Null));
                    Ok(())
                })),
            )
        }
        "wait" => {
            // The debugging door is the only one that waits for a promise.
            let ask = int(v, "ask");
            let q = json!({"expression": text(v, "js"), "awaitPromise": true, "returnByValue": true, "userGesture": true});
            view.CallDevToolsProtocolMethod(
                &h("Runtime.evaluate"),
                &h(&q.to_string()),
                &CallDevToolsProtocolMethodCompletedHandler::create(Box::new(move |r, s| {
                    let s: Value = serde_json::from_str(&s).unwrap_or(Value::Null);
                    let bad = &s["exceptionDetails"];
                    answer(
                        ask,
                        if r.is_err() || !bad.is_null() {
                            json!({"error": bad["exception"]["description"].as_str().or(bad["text"].as_str()).unwrap_or("The page couldn’t do that.")})
                        } else {
                            json!({"value": s["result"]["value"]})
                        },
                    );
                    Ok(())
                })),
            )
        }
        "focus" => ctl.MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC),
        "blur" => {
            if let Some(w) = window::get(p.owner.get()) {
                window::typing_here(w.hwnd);
            }
            Ok(())
        }
        "leave" => {
            if OVER.get().0 == p.id {
                OVER.set((0, 0));
            }
            mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_LEAVE, COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_NONE, 0, (0., 0.))
        }
        "down" | "move" | "up" | "right" | "wheel" => {
            if OVER.get().0 != p.id {
                OVER.set((p.id, 0));
            }
            let mut k = COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_NONE.0;
            if yes(v, "shift") {
                k |= COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_SHIFT.0;
            }
            if yes(v, "command") {
                k |= COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_CONTROL.0;
            }
            if what != "up" && window::buttons() & 1 != 0 {
                k |= COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_LEFT_BUTTON.0;
            }
            let (k, at) = (COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS(k), (num(v, "x"), num(v, "y")));
            match what {
                "down" if int(v, "clicks") == 2 => mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_LEFT_BUTTON_DOUBLE_CLICK, k, 0, at),
                "down" => mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_LEFT_BUTTON_DOWN, k, 0, at),
                "up" => mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_LEFT_BUTTON_UP, k, 0, at),
                "right" => {
                    mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_RIGHT_BUTTON_DOWN, COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS(k.0 | COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_RIGHT_BUTTON.0), 0, at)?;
                    mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_RIGHT_BUTTON_UP, k, 0, at)
                }
                "wheel" => {
                    let (dx, dy) = (num(v, "dx"), num(v, "dy"));
                    // A notch of the wheel is 120, which Nook counts as 48 points.
                    let n = |d: f64| (d * 120. / 48.).round() as i32 as u32;
                    if dy.abs() > 0.05 {
                        mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_WHEEL, k, n(dy), at)?;
                    }
                    if dx.abs() > 0.05 {
                        mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_HORIZONTAL_WHEEL, k, n(-dx), at)?;
                    }
                    Ok(())
                }
                _ => mouse(p, COREWEBVIEW2_MOUSE_EVENT_KIND_MOVE, k, 0, at),
            }
        }
        "forget" => {
            let (ask, id) = (int(v, "ask"), p.id);
            view.cast::<ICoreWebView2_13>()?.Profile()?.cast::<ICoreWebView2Profile2>()?.ClearBrowsingDataAll(&ClearBrowsingDataCompletedHandler::create(Box::new(move |_| {
                answer(ask, json!(true));
                if id < 0 {
                    call("close", &json!({"id": id}));
                }
                Ok(())
            })))
        }
        _ => Ok(()),
    }
}
unsafe fn mouse(p: &Page, kind: COREWEBVIEW2_MOUSE_EVENT_KIND, keys: COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS, data: u32, at: (f64, f64)) -> Result<()> {
    let k = p.scale.get() as f64;
    match p.live.borrow().as_ref().map(|l| l.comp.clone()) {
        Some(c) => c.SendMouseInput(kind, keys, data, POINT { x: (at.0 * k).round() as i32, y: (at.1 * k).round() as i32 }),
        None => Ok(()),
    }
}
/// The pointer a page wants while it is over one.
pub fn shape() -> Option<u32> {
    let (id, s) = OVER.get();
    (id != 0 && s != 0).then_some(s)
}
unsafe fn block(view: &ICoreWebView2, hosts: &[String]) -> Result<()> {
    for x in hosts {
        view.AddWebResourceRequestedFilter(&h(&format!("*://{x}/*")), COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)?;
        view.AddWebResourceRequestedFilter(&h(&format!("*://*.{x}/*")), COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)?;
    }
    Ok(())
}
fn forget(ask: i64) {
    let open = PAGES.with(|p| p.borrow().values().find(|p| p.kept && p.live.borrow().is_some()).cloned());
    if let Some(p) = open {
        return act(&p, "forget", &json!({"ask": ask}));
    }
    if ENGINE.with(|e| matches!(&*e.borrow(), Engine::None)) {
        let _ = std::fs::remove_dir_all(util::data().join("Web"));
        return answer(ask, json!(true));
    }
    // The engine is running with nothing open: one page is opened just for this.
    let id = -1 - ask;
    call("open", &json!({"id": id, "kept": true, "hold": true}));
    call("do", &json!({"id": id, "what": "forget", "ask": ask}));
}

// MARK: What it says

unsafe fn listen(env: &ICoreWebView2Environment, p: &Rc<Page>, ctl: &ICoreWebView2Controller, comp: &ICoreWebView2CompositionController, view: &ICoreWebView2) -> Result<()> {
    let id = p.id;
    let say = move |what: &str, mut v: Value| {
        if v.is_null() {
            v = json!({});
        }
        v["id"] = json!(id);
        v["what"] = json!(what);
        tell("web", v)
    };
    let mut t = 0i64;
    let q = Rc::downgrade(p);
    view.add_NavigationStarting(
        &NavigationStartingEventHandler::create(Box::new(move |_, a| {
            let (Some(a), Some(p)) = (a, q.upgrade()) else { return Ok(()) };
            let url = read(|s| a.Uri(s));
            p.refused.set(false);
            say("go", json!({"url": url, "main": true, "clicked": flag(|b| a.IsUserInitiated(b)) && !flag(|b| a.IsRedirected(b))}));
            if p.refused.replace(false) {
                return a.SetCancel(true);
            }
            p.showing.set(false);
            say("start", Value::Null);
            Ok(())
        })),
        &mut t,
    )?;
    let q = Rc::downgrade(p);
    view.add_ContentLoading(
        &ContentLoadingEventHandler::create(Box::new(move |_, _| {
            if let Some(p) = q.upgrade() {
                p.showing.set(true);
            }
            say("commit", Value::Null);
            Ok(())
        })),
        &mut t,
    )?;
    view.cast::<ICoreWebView2_2>()?.add_DOMContentLoaded(
        &DOMContentLoadedEventHandler::create(Box::new(move |_, _| {
            say("ready", Value::Null);
            Ok(())
        })),
        &mut t,
    )?;
    let q = Rc::downgrade(p);
    view.add_NavigationCompleted(
        &NavigationCompletedEventHandler::create(Box::new(move |v, a| {
            let Some(a) = a else { return Ok(()) };
            if flag(|b| a.IsSuccess(b)) {
                say("finish", Value::Null);
                return Ok(());
            }
            let mut e = COREWEBVIEW2_WEB_ERROR_STATUS::default();
            a.WebErrorStatus(&mut e)?;
            // The numbers macOS uses, which is how Nook knows them.
            let (code, words) = match e {
                COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED | COREWEBVIEW2_WEB_ERROR_STATUS_CONNECTION_ABORTED => (-999, "Stopped."),
                COREWEBVIEW2_WEB_ERROR_STATUS_DISCONNECTED => (-1009, "The Internet connection appears to be offline."),
                COREWEBVIEW2_WEB_ERROR_STATUS_HOST_NAME_NOT_RESOLVED => (-1003, "A server with the specified hostname could not be found."),
                COREWEBVIEW2_WEB_ERROR_STATUS_TIMEOUT => (-1001, "The request timed out."),
                COREWEBVIEW2_WEB_ERROR_STATUS_CANNOT_CONNECT | COREWEBVIEW2_WEB_ERROR_STATUS_SERVER_UNREACHABLE => (-1004, "Could not connect to the server."),
                COREWEBVIEW2_WEB_ERROR_STATUS_CONNECTION_RESET => (-1005, "The network connection was lost."),
                COREWEBVIEW2_WEB_ERROR_STATUS_CERTIFICATE_IS_INVALID | COREWEBVIEW2_WEB_ERROR_STATUS_CERTIFICATE_EXPIRED | COREWEBVIEW2_WEB_ERROR_STATUS_CERTIFICATE_COMMON_NAME_IS_INCORRECT | COREWEBVIEW2_WEB_ERROR_STATUS_CERTIFICATE_REVOKED => (-1202, "The certificate for this server is invalid."),
                _ => (-1, "The page didn’t load."),
            };
            let url = v.map(|v| read(|s| v.Source(s))).unwrap_or_default();
            say("fail", json!({"code": code, "words": words, "url": url, "shown": q.upgrade().is_some_and(|p| p.showing.get())}));
            Ok(())
        })),
        &mut t,
    )?;
    view.add_SourceChanged(
        &SourceChangedEventHandler::create(Box::new(move |v, _| {
            if let Some(v) = v {
                say("url", json!({"url": read(|s| v.Source(s))}));
            }
            Ok(())
        })),
        &mut t,
    )?;
    view.add_HistoryChanged(
        &HistoryChangedEventHandler::create(Box::new(move |v, _| {
            if let Some(v) = v {
                say("history", json!({"back": flag(|b| v.CanGoBack(b)), "ahead": flag(|b| v.CanGoForward(b))}));
            }
            Ok(())
        })),
        &mut t,
    )?;
    view.add_DocumentTitleChanged(
        &DocumentTitleChangedEventHandler::create(Box::new(move |v, _| {
            if let Some(v) = v {
                say("title", json!({"title": read(|s| v.DocumentTitle(s))}));
            }
            Ok(())
        })),
        &mut t,
    )?;
    view.add_WebMessageReceived(
        &WebMessageReceivedEventHandler::create(Box::new(move |_, a| {
            let Some(a) = a else { return Ok(()) };
            let v: Value = serde_json::from_str(&read(|s| a.WebMessageAsJson(s))).unwrap_or(Value::Null);
            if v["nook"] == 1 {
                say("message", json!({"body": v["m"]}));
            }
            Ok(())
        })),
        &mut t,
    )?;
    view.add_ProcessFailed(
        &ProcessFailedEventHandler::create(Box::new(move |_, a| {
            let mut k = COREWEBVIEW2_PROCESS_FAILED_KIND::default();
            if let Some(a) = a {
                a.ProcessFailedKind(&mut k)?;
            }
            util::log(&format!("page process: {}", k.0));
            if k == COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED {
                // The engine itself went: the next page starts another.
                ENGINE.with(|e| e.replace(Engine::None));
            }
            if matches!(k, COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED | COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED) {
                say("crash", Value::Null);
            }
            Ok(())
        })),
        &mut t,
    )?;
    view.add_NewWindowRequested(
        &NewWindowRequestedEventHandler::create(Box::new(move |_, a| {
            let Some(a) = a else { return Ok(()) };
            a.SetHandled(true)?;
            say("popup", json!({"url": read(|s| a.Uri(s)), "clicked": flag(|b| a.IsUserInitiated(b))}));
            Ok(())
        })),
        &mut t,
    )?;
    view.add_PermissionRequested(
        &PermissionRequestedEventHandler::create(Box::new(move |_, a| {
            let Some(a) = a else { return Ok(()) };
            let mut k = COREWEBVIEW2_PERMISSION_KIND::default();
            a.PermissionKind(&mut k)?;
            // The camera and microphone are asked about by the engine. The rest a Mac's pages never get.
            match k {
                COREWEBVIEW2_PERMISSION_KIND_CAMERA | COREWEBVIEW2_PERMISSION_KIND_MICROPHONE => {
                    say("devices", json!({"camera": k == COREWEBVIEW2_PERMISSION_KIND_CAMERA, "microphone": k == COREWEBVIEW2_PERMISSION_KIND_MICROPHONE}));
                    Ok(())
                }
                COREWEBVIEW2_PERMISSION_KIND_AUTOPLAY | COREWEBVIEW2_PERMISSION_KIND_CLIPBOARD_READ => Ok(()),
                _ => a.SetState(COREWEBVIEW2_PERMISSION_STATE_DENY),
            }
        })),
        &mut t,
    )?;
    let (q, e) = (Rc::downgrade(p), env.clone());
    view.add_WebResourceRequested(
        &WebResourceRequestedEventHandler::create(Box::new(move |_, a| {
            let (Some(a), Some(p)) = (a, q.upgrade()) else { return Ok(()) };
            let url = read(|s| a.Request()?.Uri(s));
            let r = if url == "https://nook.page/" {
                e.CreateWebResourceResponse(SHCreateMemStream(Some(p.html.borrow().as_bytes())).as_ref(), 200, &h("OK"), &h("Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store"))?
            } else {
                e.CreateWebResourceResponse(None, 403, &h("Blocked"), &h(""))?
            };
            a.SetResponse(&r)
        })),
        &mut t,
    )?;
    view.cast::<ICoreWebView2_4>()?.add_DownloadStarting(
        &DownloadStartingEventHandler::create(Box::new(move |_, a| {
            let Some(a) = a else { return Ok(()) };
            a.SetHandled(true)?;
            let key = LAST.get() + 1;
            LAST.set(key);
            let op = a.DownloadOperation()?;
            let name = read(|s| a.ResultFilePath(s));
            let name = name.rsplit('\\').next().unwrap_or("Download").to_string();
            let mut t = 0;
            op.add_StateChanged(
                &StateChangedEventHandler::create(Box::new(move |o, _| {
                    let Some(o) = o else { return Ok(()) };
                    let mut s = COREWEBVIEW2_DOWNLOAD_STATE::default();
                    o.State(&mut s)?;
                    if s == COREWEBVIEW2_DOWNLOAD_STATE_COMPLETED {
                        say("saved", json!({"key": key}));
                    } else if s == COREWEBVIEW2_DOWNLOAD_STATE_INTERRUPTED {
                        let mut r = COREWEBVIEW2_DOWNLOAD_INTERRUPT_REASON::default();
                        o.InterruptReason(&mut r)?;
                        say("unsaved", json!({"key": key, "stopped": r == COREWEBVIEW2_DOWNLOAD_INTERRUPT_REASON_USER_CANCELED}));
                    }
                    Ok(())
                })),
                &mut t,
            )?;
            // Held until Nook says where it goes; one it has no place for isn't kept.
            let d = a.GetDeferral()?;
            SAVING.with(|s| s.borrow_mut().insert(key, (a.clone(), None)));
            say("saving", json!({"key": key, "url": read(|s| op.Uri(s)), "name": name}));
            SAVING.with(|s| {
                let mut s = s.borrow_mut();
                match s.get_mut(&key) {
                    Some(x) => x.1 = Some(d),
                    None => {
                        let _ = d.Complete();
                    }
                }
            });
            Ok(())
        })),
        &mut t,
    )?;
    let (q, e) = (Rc::downgrade(p), env.clone());
    if let Ok(v11) = view.cast::<ICoreWebView2_11>() {
        v11.add_ContextMenuRequested(
            &ContextMenuRequestedEventHandler::create(Box::new(move |_, a| {
                let (Some(a), Some(p)) = (a, q.upgrade()) else { return Ok(()) };
                p.lines.borrow_mut().clear();
                say("menu", Value::Null);
                let items = a.MenuItems()?;
                let e: ICoreWebView2Environment9 = e.cast()?;
                for (i, l) in p.lines.take().into_iter().enumerate() {
                    let m = e.CreateContextMenuItem(&h(&l), None, COREWEBVIEW2_CONTEXT_MENU_ITEM_KIND_COMMAND)?;
                    let mut t = 0;
                    m.add_CustomItemSelected(
                        &CustomItemSelectedEventHandler::create(Box::new(move |_, _| {
                            crate::post("web", json!({"id": id, "what": "chosen", "item": i}));
                            Ok(())
                        })),
                        &mut t,
                    )?;
                    items.InsertValueAtIndex(i as u32, &m)?;
                }
                Ok(())
            })),
            &mut t,
        )?;
    }
    comp.add_CursorChanged(
        &CursorChangedEventHandler::create(Box::new(move |c, _| {
            let mut n = 0;
            if let Some(c) = c {
                c.SystemCursorId(&mut n)?;
            }
            if OVER.get().0 == id {
                OVER.set((id, n));
                crate::input::point();
            }
            Ok(())
        })),
        &mut t,
    )?;
    let q = Rc::downgrade(p);
    ctl.add_AcceleratorKeyPressed(
        &AcceleratorKeyPressedEventHandler::create(Box::new(move |_, a| {
            let (Some(a), Some(p)) = (a, q.upgrade()) else { return Ok(()) };
            let (mut k, mut vk) = (COREWEBVIEW2_KEY_EVENT_KIND::default(), 0);
            a.KeyEventKind(&mut k)?;
            a.VirtualKey(&mut vk)?;
            if matches!(k, COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN | COREWEBVIEW2_KEY_EVENT_KIND_SYSTEM_KEY_DOWN) {
                // Nook's own shortcuts come first, as they do on a Mac.
                if let Some(w) = window::get(p.owner.get()) {
                    if window::shortcut(&w, vk) {
                        a.SetHandled(true)?;
                    }
                }
            }
            Ok(())
        })),
        &mut t,
    )?;
    if p.hold {
        view.AddScriptToExecuteOnDocumentCreated(&h("document.addEventListener('play',e=>{if(!navigator.userActivation.hasBeenActive)e.target.pause()},true)"), None)?;
    }
    Ok(())
}

// MARK: Where it is

fn away(v: &ContainerVisual) {
    if let Ok(p) = v.Parent() {
        let _ = p.Children().and_then(|c| c.Remove(v));
    }
}
/// Puts each page where the drawing left room for it, and takes the others away.
pub fn place(w: &Rc<Win>, into: &ContainerVisual, all: Vec<(i32, f32, f32, Matrix3x2, Option<ID2D1Geometry>, f32)>) {
    let mut here = vec![];
    for (id, wide, tall, t, shape, opacity) in all {
        let Some(p) = page(id as i64) else { continue };
        here.push(p.id);
        let _ = unsafe { put(w, into, &p, (wide, tall), &t, shape, opacity) }.noted("placing a page");
    }
    for p in PAGES.with(|a| a.borrow().values().filter(|p| p.owner.get() == w.id && !here.contains(&p.id)).cloned().collect::<Vec<_>>()) {
        p.owner.set(0);
        if let Some((f, _)) = &*p.frame.borrow() {
            away(f);
        }
        if let Some(l) = &*p.live.borrow() {
            unsafe {
                let _ = l.ctl.SetIsVisible(false);
            }
        }
    }
}
unsafe fn put(w: &Rc<Win>, into: &ContainerVisual, p: &Rc<Page>, (wide, tall): (f32, f32), t: &Matrix3x2, shape: Option<ID2D1Geometry>, opacity: f32) -> Result<()> {
    let c = into.Compositor()?;
    if p.frame.borrow().is_none() {
        let (f, i) = (c.CreateContainerVisual()?, c.CreateContainerVisual()?);
        f.Children()?.InsertAtTop(&i)?;
        root(p, &i);
        *p.frame.borrow_mut() = Some((f, i));
    }
    let (f, i) = p.frame.borrow().clone().unwrap();
    let r = w.rect.get();
    f.SetSize(Vector2 { X: (r.right - r.left) as f32, Y: (r.bottom - r.top) as f32 })?;
    f.SetOpacity(opacity.clamp(0., 1.))?;
    match shape {
        Some(g) => f.SetClip(&crate::draw::clip(&c, &g)?)?,
        None => f.SetClip(None)?,
    }
    let k = w.scale.get();
    let (pw, ph) = ((wide * k).round().max(1.) as i32, (tall * k).round().max(1.) as i32);
    i.SetSize(Vector2 { X: pw as f32, Y: ph as f32 })?;
    window::set(&i.cast::<Visual>()?, t, k)?;
    p.scale.set(k);
    let new = p.owner.replace(w.id) != w.id;
    if new {
        away(&f);
        into.Children()?.InsertAtTop(&f)?;
    }
    let l = p.live.borrow();
    let Some(l) = &*l else { return Ok(()) };
    if new || p.size.get() == (0, 0, 0) {
        l.ctl.SetParentWindow(w.hwnd)?;
        l.ctl.SetIsVisible(true)?;
    }
    if p.size.replace((pw, ph, k.to_bits())) != (pw, ph, k.to_bits()) {
        if let Ok(c) = l.ctl.cast::<ICoreWebView2Controller3>() {
            c.SetRasterizationScale(k as f64)?;
        }
        l.ctl.SetBounds(RECT { left: 0, top: 0, right: pw, bottom: ph })?;
    }
    Ok(())
}
/// Nook is quitting: the engine is let go in good order.
pub fn gone() {
    for p in PAGES.with(|a| a.take()).into_values() {
        if let Some(l) = p.live.take() {
            unsafe {
                let _ = l.ctl.Close();
            }
        }
    }
}
