//! Each site owns an STA and message loop, independent of the island's input handling.
use crate::win;
use std::{cell::RefCell, sync::mpsc};
use webview2_com::{Microsoft::Web::WebView2::Win32::*, *};
use webwin::Win32::Foundation as bridge;
use windows::{
    core::{w, PCWSTR},
    Win32::{Foundation::*, System::Com::*, UI::WindowsAndMessaging::*},
};
thread_local! {static VIEW:RefCell<Option<ICoreWebView2Controller>>=const{RefCell::new(None)};}
unsafe extern "system" fn proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match m {
        WM_SIZE => {
            VIEW.with(|v| {
                if let Some(c) = v.borrow().clone() {
                    resize(h, &c)
                }
            });
        }
        WM_CLOSE => {
            let _ = DestroyWindow(h);
        }
        WM_DESTROY => {
            PostQuitMessage(0);
        }
        _ => return DefWindowProcW(h, m, w, l),
    }
    LRESULT(0)
}
unsafe fn resize(h: HWND, c: &ICoreWebView2Controller) {
    let mut bounds = RECT::default();
    if GetClientRect(h, &mut bounds).is_ok() {
        let _ = c.SetBounds(bridge::RECT {
            top: 0,
            left: 0,
            right: bounds.right,
            bottom: bounds.bottom,
        });
    }
}
fn controller(h: HWND) -> Result<ICoreWebView2Controller> {
    let (send, rx) = mpsc::channel();
    let path = crate::store::dir()
        .join("Web")
        .to_string_lossy()
        .into_owned();
    CreateCoreWebView2EnvironmentCompletedHandler::wait_for_async_operation(
        Box::new(move |handler| unsafe {
            let folder = webwin::core::HSTRING::from(path);
            CreateCoreWebView2EnvironmentWithOptions(
                webwin::core::PCWSTR::null(),
                &folder,
                None,
                &handler,
            )
            .map_err(Into::into)
        }),
        Box::new(move |err, value| {
            let _ = send.send(err.map(|_| value));
            Ok(())
        }),
    )?;
    let env = rx
        .recv()
        .map_err(|_| webview2_com::Error::SendError)??
        .ok_or(webview2_com::Error::TaskCanceled)?;
    let (send, rx) = mpsc::channel();
    let parent = bridge::HWND(h.0);
    CreateCoreWebView2ControllerCompletedHandler::wait_for_async_operation(
        Box::new(move |handler| unsafe {
            env.CreateCoreWebView2Controller(parent, &handler)
                .map_err(Into::into)
        }),
        Box::new(move |err, value| {
            let _ = send.send(err.map(|_| value));
            Ok(())
        }),
    )?;
    rx.recv()
        .map_err(|_| webview2_com::Error::SendError)??
        .ok_or(webview2_com::Error::TaskCanceled)
}
unsafe fn show(h: HWND, url: &str) -> Result<()> {
    let controller = controller(h)?;
    VIEW.with(|v| *v.borrow_mut() = Some(controller.clone()));
    let view = controller.CoreWebView2()?;
    let settings = view.Settings()?;
    settings.SetIsWebMessageEnabled(false)?;
    settings.SetAreHostObjectsAllowed(false)?;
    resize(h, &controller);
    controller.SetIsVisible(true)?;
    let mut token = 0;
    view.add_SourceChanged(
        &SourceChangedEventHandler::create(Box::new(move |source, _| {
            if let Some(site) = source {
                let mut raw = webwin::core::PWSTR::null();
                site.Source(&mut raw)?;
                let address = take_pwstr(raw);
                let origin = address
                    .split(['?', '#'])
                    .next()
                    .unwrap_or("")
                    .split('/')
                    .take(3)
                    .collect::<Vec<_>>()
                    .join("/");
                let title = win::wide(&format!("Nook · {origin}"));
                let _ = SetWindowTextW(h, PCWSTR(title.as_ptr()));
            }
            Ok(())
        })),
        &mut token,
    )?;
    if url == "about:blank" {
        view.add_NavigationCompleted(
            &NavigationCompletedEventHandler::create(Box::new(move |_, args| {
                if let Some(args) = args {
                    let mut ok = webwin::core::BOOL::default();
                    args.IsSuccess(&mut ok)?;
                    if ok.as_bool() {
                        crate::trace("Local site ready");
                    }
                }
                win::post(h, WM_CLOSE, 0, 0);
                Ok(())
            })),
            &mut token,
        )?;
        view.NavigateToString(&webwin::core::HSTRING::from(
            "<!doctype html><title>Nook test</title>Local test page",
        ))?;
    } else {
        view.Navigate(&webwin::core::HSTRING::from(url))?;
    }
    let _ = ShowWindow(h, SW_SHOW);
    let _ = SetForegroundWindow(h);
    let mut msg = MSG::default();
    while GetMessageW(&mut msg, None, 0, 0).0 > 0 {
        let _ = TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    Ok(())
}
pub fn open(url: &str) {
    let url = url.to_owned();
    let video = url.starts_with("https://www.youtube.com") || url.starts_with("https://vimeo.com");
    let title = win::wide(&format!("Nook · {}", nook_core::link::host(&url)));
    std::thread::spawn(move || unsafe {
        if CoInitializeEx(None, COINIT_APARTMENTTHREADED).is_err() {
            return;
        }
        let class = w!("NookSite");
        win::register_class(class, Some(proc));
        let screen = win::primary_screen();
        let width = if video { 720. } else { 980. };
        let height = if video { 460. } else { 740. };
        let window = CreateWindowExW(
            if video {
                WS_EX_TOPMOST
            } else {
                WINDOW_EX_STYLE(0)
            },
            class,
            PCWSTR(title.as_ptr()),
            WS_OVERLAPPEDWINDOW,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            ((width * screen.scale) as i32).min(screen.work.right - screen.work.left),
            ((height * screen.scale) as i32).min(screen.work.bottom - screen.work.top),
            None,
            None,
            Some(win::instance()),
            None,
        );
        if let Ok(h) = window {
            let result = show(h, &url);
            let view = VIEW.with(|v| v.borrow_mut().take());
            if let Some(c) = view {
                let _ = c.Close();
            }
            if result.is_err() && url == "about:blank" {
                crate::trace("Local site failed");
                let _ = DestroyWindow(h);
            } else if result.is_err() {
                let _ = DestroyWindow(h);
                win::message_box(
                    "Couldn’t open this site. Check Microsoft Edge WebView2 Runtime and try again.",
                    "Nook",
                );
            }
        } else {
            win::message_box("Couldn’t open a window.", "Nook");
        }
        CoUninitialize();
        if url == "about:blank" {
            crate::trace("Local site closed");
        }
    });
}

pub fn smoke() {
    unsafe {
        let mut raw = webwin::core::PWSTR::null();
        if GetAvailableCoreWebView2BrowserVersionString(webwin::core::PCWSTR::null(), &mut raw)
            .is_err()
        {
            crate::trace("WebView2 unavailable");
            return;
        }
        let _ = take_pwstr(raw);
    }
    open("about:blank")
}
