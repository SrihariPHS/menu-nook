//! Menus, written as lists of what each line does.

use super::node::Act;
use crate::app;
use objc2::{DefinedClass, MainThreadOnly, define_class, msg_send, rc::Retained, sel};
use objc2_app_kit::{NSControlStateValueOn, NSImage, NSMenu, NSMenuItem};
use objc2_foundation::{NSObject, NSPoint, NSString};
use std::rc::Rc;

pub enum Line {
    Do(String, &'static str, Act),
    /// Ticked, or not.
    Tick(String, bool, Act),
    /// Can't be used now.
    Off(String, &'static str),
    More(String, &'static str, Vec<Line>),
    Rule,
}
impl Line {
    /// Grey when it can't be used now.
    pub fn when(self, on: bool) -> Self {
        match self {
            _ if on => self,
            Self::Do(w, s, _) | Self::More(w, s, _) => Self::Off(w, s),
            Self::Tick(w, ..) => Self::Off(w, ""),
            other => other,
        }
    }
}
/// `symbol` may be empty.
pub fn line(words: impl Into<String>, symbol: &'static str, act: impl Fn() + 'static) -> Line {
    Line::Do(words.into(), symbol, Rc::new(act))
}

struct Ivars {
    act: Act,
}
define_class!(
    // SAFETY: an object with only the method below.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookMenuAct"]
    #[ivars = Ivars]
    struct Target;
    impl Target {
        #[unsafe(method(chosen:))]
        fn chosen(&self, _sender: &NSMenuItem) {
            // Once the menu has gone, so what it does can open something of its own.
            let act = self.ivars().act.clone();
            app::after(0.0, move || act());
        }
    }
);

pub fn menu(lines: Vec<Line>) -> Retained<NSMenu> {
    let mtm = app::mtm();
    let out = NSMenu::new(mtm);
    out.setAutoenablesItems(false);
    let item = |words: &str, symbol: &str, act: Option<Act>| {
        let i = NSMenuItem::new(mtm);
        i.setTitle(&NSString::from_str(words));
        if !symbol.is_empty() {
            i.setImage(
                NSImage::imageWithSystemSymbolName_accessibilityDescription(&NSString::from_str(symbol), None)
                    .as_deref(),
            );
        }
        if let Some(act) = act {
            let t = Target::alloc(mtm).set_ivars(Ivars { act });
            // SAFETY: NSObject's own initialiser.
            let t: Retained<Target> = unsafe { msg_send![super(t), init] };
            // SAFETY: the action is the target's own method. The item doesn't keep its target, so it is kept as what
            // the item stands for.
            unsafe {
                i.setTarget(Some(&t));
                i.setAction(Some(sel!(chosen:)));
                i.setRepresentedObject(Some(&t));
            }
        }
        i
    };
    for l in lines {
        let new = match l {
            Line::Do(words, symbol, act) => item(&words, symbol, Some(act)),
            Line::Off(words, symbol) => {
                let i = item(&words, symbol, None);
                i.setEnabled(false);
                i
            }
            Line::Tick(words, on, act) => {
                let i = item(&words, "", Some(act));
                if on {
                    i.setState(NSControlStateValueOn);
                }
                i
            }
            Line::More(words, symbol, lines) => {
                let i = item(&words, symbol, None);
                i.setSubmenu(Some(&menu(lines)));
                i
            }
            Line::Rule => NSMenuItem::separatorItem(mtm),
        };
        out.addItem(&new);
    }
    out
}

/// Opens under the pointer.
pub fn pop(lines: Vec<Line>) {
    #[cfg(feature = "check")]
    {
        fn say(lines: &[Line], edge: &str) {
            for l in lines {
                match l {
                    Line::Do(w, ..) => println!("menu: {edge}{w}"),
                    Line::Off(w, _) => println!("menu: {edge}({w})"),
                    Line::Tick(w, on, _) => println!("menu: {edge}{w}{}", if *on { " ✓" } else { "" }),
                    Line::More(w, _, all) => {
                        println!("menu: {edge}{w}");
                        say(all, "  ");
                    }
                    Line::Rule => {}
                }
            }
        }
        say(&lines, "");
        crate::check::MENU.set(lines);
    }
    #[cfg(not(feature = "check"))]
    {
        let p = app::pointer();
        crate::notch::notch().with_menu(|| {
            menu(lines).popUpMenuPositioningItem_atLocation_inView(None, NSPoint::new(p.x - 8.0, p.y - 6.0), None);
        });
    }
}
#[allow(dead_code)]
type Here = NSPoint;
