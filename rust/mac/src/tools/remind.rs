//! "Remind me about this": whatever it was, with a way back to it. It becomes an ordinary to-do in Plan.

use super::plan;
use crate::{app, ax::Element, notch::notch, when};
use nook_core::{
    Calendar, Date,
    clip::Clip,
    plan::{Kind, PlanAbout, parse_line},
};
use objc2_app_kit::{NSWorkspace, NSWorkspaceOpenConfiguration};
use objc2_foundation::{NSArray, NSString, NSURL};
use std::path::Path;

pub fn opens(a: &PlanAbout) -> bool {
    a.url.is_some() || a.bundle.is_some()
}
pub fn at(words: &str) -> Option<Date> {
    if words.trim().is_empty() {
        return None;
    }
    parse_line(&format!("x {words}"), Date::now(), &Calendar::here()).1
}

/// `words`: a time typed with it, like "tomorrow 4pm". Without one, it asks.
pub fn about(this: PlanAbout, words: &str) {
    if let Some(at) = at(words) {
        let title = this.title.clone();
        return keep(&this, &title, Some(at), false);
    }
    crate::pages::remind::take(this);
    notch().ask("remind");
}

/// `in_app`: when its app next comes forward, rather than at a time.
pub fn keep(this: &PlanAbout, title: &str, at: Option<Date>, in_app: bool) {
    let title = if title.trim().is_empty() { &this.title } else { title };
    let Some(id) = plan::make(title, Kind::Todo, None) else { return };
    plan::about(id, this.clone(), at, this.bundle.clone().filter(|_| in_app));
    let said = match at {
        _ if in_app => format!("Next time you’re in {}", this.app.as_deref().unwrap_or("it")),
        Some(d) => format!("Reminder for {}", when::due(d)),
        None => "Added to Plan".into(),
    };
    notch().answered(&said, "bell.fill");
}

fn plain(title: String) -> PlanAbout {
    PlanAbout { title, url: None, bundle: None, app: None }
}
fn first(words: &str) -> String {
    words.replace('\n', " ").trim().chars().take(120).collect()
}
pub fn clip(c: &Clip) -> PlanAbout {
    let url = |p: &str| NSURL::fileURLWithPath(&NSString::from_str(p)).absoluteString().map(|u| u.to_string());
    let link = c.text.as_deref().and_then(nook_core::link::pasted).map(|l| l.text);
    PlanAbout {
        title: first(&c.text.clone().unwrap_or_else(|| c.title())),
        url: link.or_else(|| super::clipboard::paths(c).first().and_then(|p| url(p))),
        bundle: c.bundle.clone(),
        app: c.app.clone(),
    }
}
#[allow(dead_code)]
pub fn file(path: &Path) -> PlanAbout {
    let url = NSURL::fileURLWithPath(&NSString::from_str(&path.to_string_lossy())).absoluteString();
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    PlanAbout { url: url.map(|u| u.to_string()), ..plain(name) }
}

/// The page, document or app in front of you. With Accessibility on it is the page or file itself and any words you
/// selected; without it, the app.
pub fn in_front() -> PlanAbout {
    let mine = std::process::id() as i32;
    let Some(front) = app::front().filter(|a| a.processIdentifier() != mine) else { return plain(String::new()) };
    let name = front.localizedName().map_or_else(|| "this app".into(), |n| n.to_string());
    let mut about = PlanAbout {
        title: format!("Go back to {name}"),
        url: None,
        bundle: front.bundleIdentifier().map(|b| b.to_string()),
        app: Some(name),
    };
    if !crate::ax::allowed() {
        return about;
    }
    let Some(target) = Element::app(front.processIdentifier()) else { return about };
    let Some(window) = target.part("AXFocusedWindow") else { return about };
    if let Some(t) = window.text("AXTitle") {
        about.title = t;
    }
    about.url =
        window.text("AXDocument").filter(|d| ["http://", "https://", "file://"].iter().any(|s| d.starts_with(s)));
    let words = target.part("AXFocusedUIElement").and_then(|f| f.text("AXSelectedText")).map(|w| first(&w));
    if let Some(w) = words.filter(|w| !w.is_empty()) {
        about.title = w;
    }
    about
}

/// Back to what a to-do is about. False when it has gone.
pub fn open(a: &PlanAbout) -> bool {
    let space = NSWorkspace::sharedWorkspace();
    let n = notch();
    let home = a.bundle.as_ref().and_then(|b| space.URLForApplicationWithBundleIdentifier(&NSString::from_str(b)));
    let how = NSWorkspaceOpenConfiguration::configuration();
    if let Some(url) = a.url.as_ref().and_then(|u| NSURL::URLWithString(&NSString::from_str(u))) {
        let text = a.url.as_deref().unwrap_or_default();
        // One of Nook's own pages.
        if let Some(c) = nook_core::Command::from_url(text) {
            super::perform(&c);
            return true;
        }
        if url.isFileURL() {
            if url.path().is_none_or(|p| !Path::new(&p.to_string()).exists()) {
                n.confirm("That file has moved or been deleted", "questionmark.folder.fill");
                return false;
            }
        } else if let Some(browser) = home.as_ref().filter(|_| a.bundle.as_deref() != Some("com.apple.mail")) {
            // A page goes back to the browser it was in.
            if space.URLsForApplicationsToOpenURL(&url).iter().any(|u| u.path() == browser.path()) {
                n.hide(true);
                if !cfg!(feature = "check") {
                    let all = NSArray::from_slice(&[&*url]);
                    space.openURLs_withApplicationAtURL_configuration_completionHandler(&all, browser, &how, None);
                }
                return true;
            }
        }
        n.hide(true);
        app::open(&url);
        return true;
    }
    let Some(home) = home else { return false };
    n.hide(true);
    if !cfg!(feature = "check") {
        space.openApplicationAtURL_configuration_completionHandler(&home, &how, None);
    }
    true
}
