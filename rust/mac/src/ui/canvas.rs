//! Puts a tree of nodes on screen as Core Animation layers, and changes only what changed since last time.

use super::{
    motion::{self, Spring},
    node::{Act, Grab, Ink, Kind, Node, white},
    text,
};
use nook_core::{Point, Rect, Size};
use objc2::{
    AnyThread, DefinedClass, MainThreadMarker, MainThreadOnly, define_class, msg_send,
    rc::Retained,
    runtime::{NSObjectProtocol, ProtocolObject, Sel},
    sel,
};
use objc2_app_kit::{
    NSAccessibility, NSAccessibilityButtonRole, NSAccessibilityElement, NSAccessibilityStaticTextRole, NSControl,
    NSControlTextEditingDelegate, NSFocusRingType, NSSecureTextField, NSTextField, NSTextFieldDelegate, NSTextView,
    NSView,
};
use objc2_core_foundation::{CFRetained, CGPoint, CGRect, CGSize};
use objc2_core_graphics::{CGColor, CGImage, CGPath};
use objc2_foundation::{NSArray, NSNotification, NSNumber, NSObject, NSString, NSValue};
use objc2_quartz_core::{
    CALayer, CAShapeLayer, CATextLayer, CATransaction, CATransform3D, CATransform3DIdentity, CATransition,
    kCACornerCurveContinuous, kCATransitionFade,
};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

pub fn cg(i: Ink) -> CFRetained<CGColor> {
    CGColor::new_srgb(i.0, i.1, i.2, i.3)
}
pub fn cgr(r: Rect) -> CGRect {
    CGRect::new(CGPoint::new(r.x, r.y), CGSize::new(r.width, r.height))
}
/// Changes layers at once, without the little fades they do by themselves.
pub fn still<T>(work: impl FnOnce() -> T) -> T {
    CATransaction::begin();
    CATransaction::setDisableActions(true);
    let out = work();
    CATransaction::commit();
    out
}

// What VoiceOver finds.

#[derive(Clone)]
struct Spoken {
    label: String,
    rect: Rect,
    act: Option<Act>,
    chosen: bool,
}

pub struct SaidIvars {
    act: Option<Act>,
}
define_class!(
    // SAFETY: NSAccessibilityElement may be subclassed, and nothing here needs dropping specially.
    #[unsafe(super(NSAccessibilityElement))]
    #[name = "NookSaid"]
    #[ivars = SaidIvars]
    struct Said;
    impl Said {
        #[unsafe(method(accessibilityPerformPress))]
        fn press(&self) -> bool {
            let act = self.ivars().act.clone();
            act.inspect(|a| a()).is_some()
        }
    }
);

#[derive(Default)]
pub struct FlippedIvars {
    said: RefCell<Vec<Spoken>>,
}
define_class!(
    // SAFETY: a plain view that counts down from the top and tells VoiceOver what is in it.
    #[unsafe(super(NSView))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookFlipped"]
    #[ivars = FlippedIvars]
    pub struct Flipped;
    impl Flipped {
        #[unsafe(method(isFlipped))]
        fn is_flipped(&self) -> bool {
            true
        }
        #[unsafe(method(isAccessibilityElement))]
        fn is_element(&self) -> bool {
            false
        }
        #[unsafe(method_id(accessibilityChildren))]
        fn children(&self) -> Option<Retained<NSArray>> {
            Some(self.spoken())
        }
    }
);

impl Flipped {
    pub fn new(mtm: MainThreadMarker, r: Rect) -> Retained<Self> {
        let this = Self::alloc(mtm).set_ivars(FlippedIvars::default());
        // SAFETY: NSView's own initialiser, with the frame it takes.
        let this: Retained<Self> = unsafe { msg_send![super(this), initWithFrame: cgr(r)] };
        this.setWantsLayer(true);
        this
    }
    fn spoken(&self) -> Retained<NSArray> {
        let all: Vec<Retained<NSObject>> = self.ivars().said.borrow().iter().map(|s| self.say(s)).collect();
        let fields = self.subviews().to_vec().into_iter().map(|v| Retained::into_super(Retained::into_super(v)));
        let array = NSArray::from_retained_slice(&all.into_iter().chain(fields).collect::<Vec<_>>());
        // SAFETY: an array of objects is an array of anything.
        unsafe { Retained::cast_unchecked(array) }
    }
    fn say(&self, s: &Spoken) -> Retained<NSObject> {
        let e = Said::alloc().set_ivars(SaidIvars { act: s.act.clone() });
        // SAFETY: NSObject's own initialiser.
        let e: Retained<Said> = unsafe { msg_send![super(e), init] };
        e.setAccessibilityLabel(Some(&NSString::from_str(&s.label)));
        // SAFETY: constants that live as long as AppKit.
        let role = unsafe { if s.act.is_some() { NSAccessibilityButtonRole } else { NSAccessibilityStaticTextRole } };
        e.setAccessibilityRole(Some(role));
        e.setAccessibilitySelected(s.chosen);
        let there = self.convertRect_toView(cgr(s.rect), None);
        if let Some(w) = self.window() {
            e.setAccessibilityFrame(w.convertRectToScreen(there));
        }
        // SAFETY: a view is a valid parent, and it outlives the elements asked of it.
        unsafe { e.setAccessibilityParent(Some(self)) };
        Retained::into_super(Retained::into_super(e))
    }
}

// Fields.

/// Told what is typed: which field, the words so far, and whether Return was pressed.
pub type Typed = Rc<dyn Fn(&'static str, String, bool)>;

pub struct TypingIvars {
    id: &'static str,
    typed: Typed,
}
define_class!(
    // SAFETY: a delegate with only the methods below.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookTyping"]
    #[ivars = TypingIvars]
    struct Typing;
    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for Typing {}
    // SAFETY: the signatures are the protocol's.
    unsafe impl NSControlTextEditingDelegate for Typing {
        #[unsafe(method(controlTextDidChange:))]
        fn changed(&self, n: &NSNotification) {
            if let Some(f) = n.object().and_then(|o| o.downcast::<NSTextField>().ok()) {
                let v = self.ivars();
                (v.typed)(v.id, f.stringValue().to_string(), false);
            }
        }
        #[unsafe(method(control:textView:doCommandBySelector:))]
        fn command(&self, c: &NSControl, view: &NSTextView, what: Sel) -> bool {
            let enter = what == sel!(insertNewline:);
            // Another line, where there is room for one.
            let lines = c.cell().is_some_and(|c| c.wraps());
            let another = enter && lines && crate::app::shift_held();
            if another {
                // SAFETY: the same action ⌥Return sends, with nothing passed.
                let _: () = unsafe { msg_send![view, insertNewlineIgnoringFieldEditor: None::<&NSObject>] };
            } else if enter {
                let v = self.ivars();
                (v.typed)(v.id, view.string().to_string(), true);
            }
            enter
        }
    }
    // SAFETY: nothing of its own to implement.
    unsafe impl NSTextFieldDelegate for Typing {}
);

struct Field {
    id: &'static str,
    view: Retained<NSTextField>,
    _typing: Retained<Typing>,
    prompt: String,
    /// Where it is on the page before any scrolling, and the list it is in.
    rect: Rect,
    list: Option<&'static str>,
}

// The layers.

struct Live {
    key: String,
    layer: Retained<CALayer>,
    /// What a list's rows are in, which is what moves.
    inner: Option<Retained<CALayer>>,
    kids: Vec<Live>,
    /// Without its children.
    node: Node,
    /// In the space its layer sits in.
    rect: Rect,
    hovered: bool,
    /// How tall all of a list is.
    tall: f64,
    sign: u64,
}

struct Flat {
    key: String,
    node: Node,
    kids: Vec<Flat>,
}

fn is_box(n: &Node) -> bool {
    n.fill.is_some()
        || n.hot.is_some()
        || n.edge.is_some()
        || n.clip
        || n.press.is_some()
        || n.over.is_some()
        || n.menu.is_some()
        || n.grab.is_some()
        || n.key.is_some()
        || n.opacity != 1.0
        || !n.label.is_empty()
}
fn holds(k: &Kind) -> bool {
    matches!(k, Kind::Row(..) | Kind::Col(..) | Kind::Over | Kind::Space(_))
}

/// Rows and columns that only arrange things have no layer of their own.
fn flatten(mut n: Node, path: &str, out: &mut Vec<Flat>) {
    let children = std::mem::take(&mut n.children);
    if holds(&n.kind) && !is_box(&n) {
        for (i, c) in children.into_iter().enumerate() {
            flatten(c, &format!("{path}.{i}"), out);
        }
        return;
    }
    if matches!(n.kind, Kind::Space(_)) && n.fill.is_none() && n.press.is_none() && n.grab.is_none() {
        return;
    }
    let mut kids = Vec::new();
    for (i, c) in children.into_iter().enumerate() {
        flatten(c, &i.to_string(), &mut kids);
    }
    let sort = std::mem::discriminant(&n.kind);
    let key = n.key.clone().map_or_else(|| format!("{path}{sort:?}"), |k| format!("={k}"));
    out.push(Flat { key, node: n, kids });
}

/// What is under the pointer.
pub struct Hit {
    pub press: Option<Act>,
    pub grab: Option<Grab>,
    /// What two fingers move there, whatever a drag would take hold of.
    pub swipe: Option<Grab>,
    pub menu: Option<Rc<dyn Fn() -> Vec<super::menu::Line>>>,
    /// The list it is in, if that has anywhere to scroll.
    pub list: Option<&'static str>,
    pub path: Vec<String>,
}

pub struct Canvas {
    pub view: Retained<Flipped>,
    base: Retained<CALayer>,
    live: Vec<Live>,
    fields: Vec<Field>,
    offsets: HashMap<&'static str, f64>,
    typed: Typed,
    pointer: Option<Point>,
    /// How much larger than its own size everything is drawn.
    scale: f64,
    dots: f64,
    pub size: Size,
    /// How things move to new places, when not like a page.
    pub spring: Option<Spring>,
}

type Told = Vec<(Rc<dyn Fn(bool)>, bool)>;

impl Canvas {
    pub fn new(mtm: MainThreadMarker, r: Rect, dots: f64, typed: Typed) -> Self {
        let view = Flipped::new(mtm, r);
        let base = CALayer::new();
        base.setAnchorPoint(CGPoint::ZERO);
        if let Some(l) = view.layer() {
            l.addSublayer(&base);
        }
        Self {
            view,
            base,
            live: Vec::new(),
            fields: Vec::new(),
            offsets: HashMap::new(),
            typed,
            pointer: None,
            scale: 1.0,
            dots,
            size: Size::default(),
            spring: None,
        }
    }

    /// Shows `page` with its top left corner at `origin`, at its own size times `scale`.
    pub fn show(&mut self, mut page: Node, origin: Point, scale: f64, animated: bool) -> Size {
        let size = page.measure(f64::INFINITY);
        page.place(Rect::new(0.0, 0.0, size.width, size.height));
        let mut flat = Vec::new();
        flatten(page, "", &mut flat);
        let redrawn = scale != self.scale;
        self.scale = scale;
        still(|| {
            self.base.setPosition(CGPoint::new(origin.x, origin.y));
            self.base.setTransform(CATransform3D::new_scale(scale, scale, 1.0));
            let old = std::mem::take(&mut self.live);
            let spring = animated.then(|| self.spring.unwrap_or_else(motion::page));
            let base = self.base.clone();
            let mut seen = Vec::new();
            self.live = self.put(&base, Point::default(), flat, old, spring, redrawn, None, &mut seen);
            self.fields.retain(|f| {
                let stays = seen.contains(&f.id);
                if !stays {
                    f.view.removeFromSuperview();
                }
                stays
            });
        });
        self.size = Size::new(size.width * scale, size.height * scale);
        self.arrange_fields();
        self.tell_voice();
        self.size
    }
    /// What VoiceOver finds, where it is now.
    fn tell_voice(&self) {
        let mut said = Vec::new();
        self.speak(&self.live, Point::default(), &mut said);
        *self.view.ivars().said.borrow_mut() = said;
    }

    fn put(
        &mut self,
        parent: &CALayer,
        origin: Point,
        flat: Vec<Flat>,
        mut old: Vec<Live>,
        spring: Option<Spring>,
        redrawn: bool,
        list: Option<&'static str>,
        seen: &mut Vec<&'static str>,
    ) -> Vec<Live> {
        let mut out = Vec::with_capacity(flat.len());
        for (i, f) in flat.into_iter().enumerate() {
            let r = f.node.frame;
            let rect = r.moved(-origin.x, -origin.y);
            if let Kind::Field { id, .. } = &f.node.kind {
                seen.push(id);
                self.field(&f.node.kind, r, list);
                continue;
            }
            let had = old.iter().position(|l| l.key == f.key).map(|at| old.swap_remove(at));
            let fresh = had.is_none();
            let mut live = had.unwrap_or_else(|| {
                let layer = make(&f.node.kind);
                parent.addSublayer(&layer);
                Live {
                    key: f.key,
                    layer,
                    inner: None,
                    kids: Vec::new(),
                    node: Node::new(Kind::Over),
                    rect,
                    hovered: false,
                    tall: 0.0,
                    sign: 0,
                }
            });
            live.layer.setZPosition(i as f64);
            place(&live.layer, live.rect, rect, spring.filter(|_| !fresh));
            live.rect = rect;
            self.dress(&mut live, &f.node, fresh, spring.is_some(), redrawn);
            live.node = f.node;
            let inside = match live.node.scroll {
                Some(id) => {
                    let tall = f.kids.iter().map(|k| k.node.frame.max_y() - r.y).fold(0.0, f64::max);
                    live.tall = tall + live.node.pad[2];
                    let inner = live.inner.get_or_insert_with(|| {
                        let l = CALayer::new();
                        live.layer.addSublayer(&l);
                        l
                    });
                    let most = (live.tall - r.height).max(0.0);
                    let at = self.offsets.entry(id).or_default();
                    *at = at.min(most);
                    inner.setAnchorPoint(CGPoint::ZERO);
                    inner.setPosition(CGPoint::new(0.0, -*at));
                    inner.clone()
                }
                None => live.layer.clone(),
            };
            let list = live.node.scroll.or(list);
            let kids = std::mem::take(&mut live.kids);
            let at = Point::new(r.x, r.y);
            live.kids = self.put(&inside, at, f.kids, kids, spring, redrawn, list, seen);
            if fresh && let Some(s) = spring {
                motion::arrive(&live.layer, "opacity", 0.0, live.node.opacity, s, 0.03, "came");
            }
            out.push(live);
        }
        for gone in old {
            if spring.is_some() {
                goodbye(gone.layer);
            } else {
                gone.layer.removeFromSuperlayer();
            }
        }
        out
    }

    /// Everything about a layer but where it is.
    fn dress(&self, l: &mut Live, n: &Node, fresh: bool, fades: bool, redrawn: bool) {
        let layer = &l.layer;
        if fresh || n.opacity != l.node.opacity {
            layer.setOpacity(n.opacity as f32);
        }
        if n.turn != l.node.turn || fresh && n.turn != 0.0 {
            layer.setTransform(CATransform3D::new_rotation(n.turn.to_radians(), 0.0, 0.0, 1.0));
        }
        if fresh || (n.fill, n.hot) != (l.node.fill, l.node.hot) {
            tint(layer, n, l.hovered);
        }
        if fresh || n.round != l.node.round {
            layer.setCornerRadius(n.round);
            // SAFETY: a constant that lives as long as the framework.
            layer.setCornerCurve(unsafe { kCACornerCurveContinuous });
        }
        layer.setMasksToBounds(n.clip);
        if n.edge != l.node.edge {
            layer.setBorderWidth(n.edge.map_or(0.0, |e| e.1));
            layer.setBorderColor(n.edge.map(|e| cg(e.0)).as_deref());
        }
        let dots = self.dots * self.scale;
        match &n.kind {
            Kind::Text { words, font, ink, lines, middle } => {
                // The words as they are cut to fit, which a new width can change as well.
                let shown = text::fit(words, font, *lines, Size::new(l.rect.width, l.rect.height));
                // Drawn again when it is wrapped another way.
                let wide = if font.gap > 0.0 { l.rect.width.to_bits() } else { 5381 };
                let sign = shown.bytes().fold(wide, |h: u64, b| h.wrapping_mul(33) ^ u64::from(b));
                let same = !fresh
                    && !redrawn
                    && sign == l.sign
                    && matches!(&l.node.kind, Kind::Text { font: f, ink: i, lines: n, middle: m, .. }
                        if (f, i, n, m) == (font, ink, lines, middle));
                l.sign = sign;
                if font.gap > 0.0 {
                    let size = Size::new(l.rect.width.ceil(), l.rect.height.ceil());
                    if !same && let Some(p) = text::drawn(&shown, font, *ink, *middle, size, dots) {
                        contents(layer, &p);
                        layer.setContentsScale(dots);
                    }
                    return;
                }
                let Some(t) = l.layer.downcast_ref::<CATextLayer>().filter(|_| !same) else { return };
                if fades && !fresh {
                    fade(t);
                }
                t.setContentsScale(dots);
                t.setWrapped(*lines != 1);
                // SAFETY: an attributed string is one of the two kinds it takes.
                unsafe { t.setString(Some(&text::attributed(&shown, font, *ink, *middle))) };
            }
            Kind::Icon { name, size, weight, ink } => {
                let same = !fresh
                    && matches!(&l.node.kind, Kind::Icon { name: n, size: s, weight: w, ink: i }
                        if (n, s, w, i) == (name, size, weight, ink));
                if same {
                    return;
                }
                if fades && !fresh {
                    fade(layer);
                }
                let (image, natural) = text::icon(name, *size, *weight, *ink);
                contents(layer, &image);
                // Never stretched: it sits in the middle of whatever room it was given.
                layer.setContentsScale(image_scale(&image, natural));
                // SAFETY: a constant that lives as long as the framework.
                layer.setContentsGravity(unsafe { objc2_quartz_core::kCAGravityCenter });
            }
            Kind::Picture(image) => contents(layer, image),
            Kind::Paint(p) => {
                let sign = p.sign() ^ (l.rect.width.to_bits().rotate_left(9)) ^ l.rect.height.to_bits();
                if fresh || redrawn || sign != l.sign {
                    l.sign = sign;
                    if let Some(image) = paint(&**p, Size::new(l.rect.width, l.rect.height), dots) {
                        contents(layer, &image);
                    }
                }
            }
            Kind::Bars(b) => {
                let had = motion::inside(layer);
                for extra in had.iter().skip(b.len()) {
                    extra.removeFromSuperlayer();
                }
                for (i, (r, ink)) in b.iter().enumerate() {
                    let bar = had.get(i).cloned().unwrap_or_else(|| {
                        let new = CALayer::new();
                        layer.addSublayer(&new);
                        new
                    });
                    bar.setFrame(cgr(*r));
                    bar.setCornerRadius(r.width.min(r.height) / 2.0);
                    bar.setBackgroundColor(Some(&cg(*ink)));
                }
            }
            Kind::Sky(scene) => {
                let size = Size::new(l.rect.width.round(), l.rect.height.round());
                let sign = [scene.cloud, scene.rain, scene.snow, scene.sun, scene.travel, size.width, size.height];
                let sign = sign.iter().fold(1, |a: u64, v| a.rotate_left(7) ^ v.to_bits());
                if sign != l.sign
                    && let Some(made) = super::sky::made(*scene, size, dots, || crate::notch::notch().refresh(false))
                {
                    l.sign = sign;
                    super::sky::show(layer, &made);
                }
            }
            Kind::App(path) => {
                let same = !fresh && !redrawn && matches!(&l.node.kind, Kind::App(p) if p == path);
                let size = Size::new(l.rect.width, l.rect.height);
                if !same && let Some(image) = text::image(&crate::apps::icon(path), size, dots) {
                    contents(layer, &image);
                }
            }
            Kind::Beats(ink) => beats(layer, *ink, l.rect),
            Kind::Dashes(round, ink) => dashes(layer, *round, *ink, l.rect),
            Kind::Ring(part, ink, wide) => ring(layer, *part, *ink, *wide, l.rect),
            _ => {}
        }
    }

    fn field(&mut self, k: &Kind, rect: Rect, list: Option<&'static str>) {
        let Kind::Field { id, prompt, text: words, size, lines, ink, secret } = k else { return };
        let id = *id;
        let at = self.fields.iter().position(|f| f.id == id).unwrap_or_else(|| {
            self.fields.push(self.make_field(id, *secret));
            self.fields.len() - 1
        });
        let scale = self.scale;
        let f = &mut self.fields[at];
        (f.rect, f.list) = (rect, list);
        let font = text::Font { size: size * scale, weight: text::Weight::Medium, ..Default::default() };
        if f.prompt != *prompt {
            f.prompt.clone_from(prompt);
            f.view.setTextColor(Some(&text::color(*ink)));
            if let Some(cell) = f.view.cell().filter(|_| *lines > 1) {
                cell.setScrollable(false);
                cell.setWraps(true);
            }
            f.view.setFont(Some(&text::font(&font)));
            f.view.setPlaceholderAttributedString(Some(&text::attributed(
                prompt,
                &font,
                Ink(ink.0, ink.1, ink.2, 0.5 * ink.3),
                false,
            )));
        }
        if f.view.stringValue().to_string() != *words {
            f.view.setStringValue(&NSString::from_str(words));
        }
    }

    fn make_field(&self, id: &'static str, secret: bool) -> Field {
        let mtm = self.view.mtm();
        let view = if secret { Retained::into_super(NSSecureTextField::new(mtm)) } else { NSTextField::new(mtm) };
        view.setBezeled(false);
        view.setBordered(false);
        view.setDrawsBackground(false);
        view.setFocusRingType(NSFocusRingType::None);
        view.setTextColor(Some(&text::color(white(1.0))));
        if let Some(cell) = view.cell() {
            cell.setScrollable(true);
            cell.setWraps(false);
        }
        let t = Typing::alloc(mtm).set_ivars(TypingIvars { id, typed: self.typed.clone() });
        // SAFETY: NSObject's own initialiser.
        let t: Retained<Typing> = unsafe { msg_send![super(t), init] };
        // SAFETY: the field keeps no hold on its delegate, and `Field` keeps both together.
        unsafe { view.setDelegate(Some(ProtocolObject::from_ref(&*t))) };
        self.view.addSubview(&view);
        Field { id, view, _typing: t, prompt: String::new(), rect: Rect::default(), list: None }
    }

    fn arrange_fields(&self) {
        let o = self.base.position();
        for f in &self.fields {
            let up = f.list.and_then(|l| self.offsets.get(l)).copied().unwrap_or(0.0);
            let s = self.scale;
            let r = Rect::new(o.x + f.rect.x * s, o.y + (f.rect.y - up) * s, f.rect.width * s, f.rect.height * s);
            // Its own margin either side of the words, taken back.
            let r = Rect::new(r.x - 2.0, r.y, r.width + 4.0, r.height + 1.0);
            f.view.setFrame(cgr(r));
            // It isn't inside its list's layer, so it is cut off where the list ends by hand.
            let window = f.list.and_then(|l| Self::window(&self.live, Point::default(), l));
            let (top, end) =
                window.map_or((r.y, r.max_y()), |w| ((o.y + w.y * s).max(r.y), (o.y + w.max_y() * s).min(r.max_y())));
            f.view.setHidden(end - top < 1.0);
            f.view.setWantsLayer(true);
            let Some(l) = f.view.layer() else { continue };
            let mask = (end - top < r.height - 0.5).then(|| {
                let m = CALayer::new();
                let y = if l.contentsAreFlipped() { top - r.y } else { r.max_y() - end };
                m.setFrame(cgr(Rect::new(0.0, y, r.width, (end - top).max(0.0))));
                m.setBackgroundColor(Some(&cg(crate::ui::white(1.0))));
                m
            });
            // SAFETY: a layer of its own, in no other tree.
            unsafe { l.setMask(mask.as_deref()) };
        }
    }

    /// Where a list can be seen, on the page.
    fn window(all: &[Live], origin: Point, id: &str) -> Option<Rect> {
        all.iter().find_map(|l| {
            let r = l.rect.moved(origin.x, origin.y);
            if l.node.scroll == Some(id) { Some(r) } else { Self::window(&l.kids, Point::new(r.x, r.y), id) }
        })
    }
    /// The caret is in a field whose name starts like this.
    pub fn writes_in(&self, start: &str) -> bool {
        self.fields.iter().any(|f| f.id.starts_with(start) && f.view.currentEditor().is_some())
    }

    /// Gives a field the keyboard, with the caret after what is there.
    pub fn focus(&self, id: &str) -> bool {
        let Some(f) = self.fields.iter().find(|f| f.id == id) else { return false };
        let took = self.view.window().is_some_and(|w| w.makeFirstResponder(Some(&f.view)));
        self.caret_to_end(id);
        took
    }
    pub fn caret_to_end(&self, id: &str) {
        if let Some(e) = self.fields.iter().find(|f| f.id == id).and_then(|f| f.view.currentEditor()) {
            e.setSelectedRange(objc2_foundation::NSRange::new(e.string().length(), 0));
        }
    }

    // Finding things.

    fn local(&self, p: Point) -> Point {
        let o = self.base.position();
        Point::new((p.x - o.x) / self.scale, (p.y - o.y) / self.scale)
    }

    /// The topmost thing at `p` (in the view's own points) that does anything.
    pub fn hit(&self, p: Point) -> Option<Hit> {
        let mut best = Hit { press: None, grab: None, swipe: None, menu: None, list: None, path: Vec::new() };
        self.dig(&self.live, self.local(p), &mut Vec::new(), &mut best);
        (best.press.is_some() || best.grab.is_some() || best.menu.is_some() || best.list.is_some()).then_some(best)
    }
    fn dig(&self, all: &[Live], p: Point, path: &mut Vec<String>, best: &mut Hit) -> bool {
        for l in all.iter().rev().filter(|l| l.rect.contains(p)) {
            path.push(l.key.clone());
            let n = &l.node;
            if let Some(id) = n.scroll.filter(|_| l.tall > l.rect.height + 1.0) {
                best.list = Some(id);
            }
            if n.menu.is_some() {
                best.menu.clone_from(&n.menu);
            }
            if n.grab.is_some() {
                best.grab.clone_from(&n.grab);
                if matches!(n.grab, Some(Grab::Dial | Grab::Swipe(_))) {
                    best.swipe.clone_from(&n.grab);
                }
            }
            if n.press.is_some() {
                best.press.clone_from(&n.press);
                best.path.clone_from(path);
            }
            let acts = n.press.is_some() || n.grab.is_some() || n.menu.is_some() || n.scroll.is_some();
            let deeper = self.dig(&l.kids, self.inward(l, p), path, best);
            path.pop();
            if acts || deeper {
                return true;
            }
        }
        false
    }
    fn inward(&self, l: &Live, p: Point) -> Point {
        let up = l.node.scroll.and_then(|id| self.offsets.get(id)).copied().unwrap_or(0.0);
        Point::new(p.x - l.rect.x, p.y - l.rect.y + up)
    }

    /// Presses a thing down, or lets it up again with a little bounce.
    pub fn squeeze(&self, path: &[String], down: bool) {
        fn find<'a>(all: &'a [Live], path: &[String]) -> Option<&'a Live> {
            let l = all.iter().find(|l| Some(&l.key) == path.first())?;
            if path.len() == 1 { Some(l) } else { find(&l.kids, &path[1..]) }
        }
        let Some(l) = find(&self.live, path).filter(|_| motion::moves()) else { return };
        let (to, spring) =
            if down { (l.node.give, Spring { duration: 0.12, bounce: 0.0 }) } else { (1.0, motion::tuned(0.42, 0.34)) };
        let now = motion::shown(&l.layer).unwrap_or_else(|| l.layer.clone()).transform().m11;
        still(|| {
            // SAFETY: a constant matrix.
            l.layer.setTransform(if down {
                CATransform3D::new_scale(to, to, 1.0)
            } else {
                unsafe { CATransform3DIdentity }
            });
        });
        motion::arrive(&l.layer, "transform.scale", now, to, spring, 0.0, "give");
    }

    /// Where the pointer is, or that it has gone. What to tell comes back, for when nothing is borrowed.
    pub fn moved(&mut self, p: Option<Point>) -> Told {
        self.pointer = p;
        let mut told = Vec::new();
        let offsets = &self.offsets;
        fn walk(all: &mut [Live], p: Option<Point>, offsets: &HashMap<&'static str, f64>, told: &mut Told) {
            for l in all {
                let inside = p.filter(|p| l.rect.contains(*p));
                if l.hovered != inside.is_some() {
                    l.hovered = inside.is_some();
                    if l.node.hot.is_some() {
                        CATransaction::begin();
                        CATransaction::setAnimationDuration(0.16);
                        tint(&l.layer, &l.node, l.hovered);
                        CATransaction::commit();
                    }
                    if let Some(f) = &l.node.over {
                        told.push((f.clone(), l.hovered));
                    }
                }
                let up = l.node.scroll.and_then(|id| offsets.get(id)).copied().unwrap_or(0.0);
                let inner = inside.map(|p| Point::new(p.x - l.rect.x, p.y - l.rect.y + up));
                walk(&mut l.kids, inner, offsets, told);
            }
        }
        let local = p.map(|p| self.local(p));
        walk(&mut self.live, local, offsets, &mut told);
        // Leaving one thing comes before arriving at the next.
        told.sort_by_key(|(_, on)| *on);
        told
    }
    /// The page changed under a pointer that didn't move.
    pub fn look_again(&mut self) -> Told {
        self.moved(self.pointer)
    }

    // Lists.

    fn list<'a>(all: &'a [Live], id: &str) -> Option<&'a Live> {
        all.iter().find_map(|l| if l.node.scroll == Some(id) { Some(l) } else { Self::list(&l.kids, id) })
    }
    /// Moves a list by this many points; whether it moved.
    pub fn scroll(&mut self, id: &'static str, by: f64, animated: bool) -> bool {
        let Some((most, inner)) =
            Self::list(&self.live, id).and_then(|l| Some(((l.tall - l.rect.height).max(0.0), l.inner.clone()?)))
        else {
            return false;
        };
        let at = self.offsets.entry(id).or_default();
        let (from, to) = (*at, (*at + by).clamp(0.0, most));
        if from == to {
            return false;
        }
        *at = to;
        still(|| inner.setPosition(CGPoint::new(0.0, -to)));
        if animated && motion::moves() {
            motion::arrive(&inner, "position.y", -from, -to, Spring { duration: 0.24, bounce: 0.0 }, 0.0, "scroll");
        }
        self.arrange_fields();
        self.tell_voice();
        true
    }
    /// How far down a list is.
    pub fn offset(&self, id: &str) -> f64 {
        self.offsets.get(id).copied().unwrap_or(0.0)
    }
    /// Moves a list just far enough to show what is between these, counted from its top.
    pub fn uncover(&mut self, id: &'static str, top: f64, bottom: f64) -> bool {
        let Some(tall) = Self::list(&self.live, id).map(|l| l.rect.height) else { return false };
        let at = self.offset(id);
        let by = if top < at { top - at } else { (bottom - at - tall).max(0.0) };
        self.scroll(id, by, true)
    }
    pub fn rewind(&mut self, id: &'static str) {
        self.offsets.insert(id, 0.0);
    }
    /// The page's first list with somewhere to go.
    pub fn first_list(&self) -> Option<&'static str> {
        fn find(all: &[Live]) -> Option<&'static str> {
            all.iter().find_map(|l| l.node.scroll.filter(|_| l.tall > l.rect.height + 1.0).or_else(|| find(&l.kids)))
        }
        find(&self.live)
    }
    /// Brings the thing with this key into view.
    pub fn reveal(&mut self, id: &'static str, key: &str) {
        let key = format!("={key}");
        let Some(l) = Self::list(&self.live, id) else { return };
        let Some(r) = l.kids.iter().find(|k| k.key == key).map(|k| k.rect) else { return };
        let (at, tall) = (self.offsets.get(id).copied().unwrap_or(0.0), l.rect.height);
        let by = if r.y < at { r.y - at } else { (r.max_y() - at - tall).max(0.0) };
        self.scroll(id, by, true);
    }

    fn speak(&self, all: &[Live], origin: Point, out: &mut Vec<Spoken>) {
        for l in all {
            let r = l.rect.moved(origin.x, origin.y);
            let (o, s) = (self.base.position(), self.scale);
            let here = Rect::new(o.x + r.x * s, o.y + r.y * s, r.width * s, r.height * s);
            let n = &l.node;
            if n.press.is_some() || !n.label.is_empty() {
                let mut label = n.label.clone();
                if label.is_empty() {
                    words(&l.kids, &mut label);
                }
                out.push(Spoken { label, rect: here, act: n.press.clone(), chosen: n.chosen });
            } else if let Kind::Text { words, font, .. } = &n.kind
                && !words.is_empty()
            {
                out.push(Spoken { label: spoken(words, font), rect: here, act: None, chosen: false });
            }
            // What is inside a button is its name, unless it can be pressed itself.
            let up = n.scroll.and_then(|id| self.offsets.get(id)).copied().unwrap_or(0.0);
            let inner = Point::new(r.x, r.y - up);
            if n.press.is_none() && n.label.is_empty() {
                self.speak(&l.kids, inner, out);
            } else {
                self.speak_buttons(&l.kids, inner, out);
            }
        }
    }
    fn speak_buttons(&self, all: &[Live], origin: Point, out: &mut Vec<Spoken>) {
        for l in all {
            if l.node.press.is_some() {
                self.speak(std::slice::from_ref(l), origin, out);
            } else {
                self.speak_buttons(&l.kids, Point::new(origin.x + l.rect.x, origin.y + l.rect.y), out);
            }
        }
    }

    /// For the checks: every button on the page by name, and the middle of it in the view's points.
    #[cfg(feature = "check")]
    pub fn buttons(&self) -> Vec<(String, Point)> {
        let said = self.view.ivars().said.borrow();
        said.iter()
            .filter(|s| s.act.is_some())
            .map(|s| (s.label.clone(), Point::new(s.rect.mid_x(), s.rect.mid_y())))
            .collect()
    }
    #[cfg(feature = "check")]
    pub fn words(&self) -> Vec<String> {
        self.view.ivars().said.borrow().iter().map(|s| s.label.clone()).collect()
    }
}

/// As it is read out: what it says, not how that is written.
fn spoken(words: &str, f: &text::Font) -> String {
    if f.marks { nook_core::marks::plain(words) } else { words.into() }
}
fn words(all: &[Live], out: &mut String) {
    for l in all {
        if let Kind::Text { words, font, .. } = &l.node.kind {
            if !out.is_empty() {
                out.push_str(", ");
            }
            out.push_str(&spoken(words, font));
        }
        self::words(&l.kids, out);
    }
}

fn make(k: &Kind) -> Retained<CALayer> {
    match k {
        Kind::Text { font, .. } if font.gap == 0.0 => Retained::into_super(CATextLayer::new()),
        _ => CALayer::new(),
    }
}

fn tint(layer: &CALayer, n: &Node, hovered: bool) {
    let ink = if hovered { n.hot.or(n.fill) } else { n.fill };
    layer.setBackgroundColor(ink.map(cg).as_deref());
}

fn contents(layer: &CALayer, image: &CGImage) {
    // SAFETY: an image is one of the kinds of contents a layer documents.
    unsafe { layer.setContents(Some(image.as_ref())) };
}
fn image_scale(image: &CGImage, points: Size) -> f64 {
    CGImage::width(Some(image)) as f64 / points.width.max(1.0)
}

/// Bounds and position rather than a frame, which would be wrong while it is pressed.
fn place(layer: &CALayer, from: Rect, to: Rect, spring: Option<Spring>) {
    let mid = |r: Rect| CGPoint::new(r.x + r.width / 2.0, r.y + r.height / 2.0);
    let size = |r: Rect| CGRect::new(CGPoint::ZERO, CGSize::new(r.width, r.height));
    if let Some(s) = spring.filter(|_| from != to && motion::moves()) {
        let shown = motion::shown(layer);
        let (p, b) = shown.map_or((mid(from), size(from)), |l| (l.position(), l.bounds()));
        // SAFETY: plain numbers in a box.
        let point = |p: CGPoint| unsafe { NSValue::valueWithPoint(p) };
        motion::spring(layer, "position", Some(&point(p)), Some(&point(mid(to))), s, 0.0, "went");
        if from.size() != to.size() {
            // SAFETY: plain numbers in a box.
            let rect = |r: CGRect| unsafe { NSValue::valueWithRect(r) };
            motion::spring(layer, "bounds", Some(&rect(b)), Some(&rect(size(to))), s, 0.0, "grew");
        }
    }
    layer.setBounds(size(to));
    layer.setPosition(mid(to));
}

fn fade(layer: &CALayer) {
    let t = CATransition::new();
    // SAFETY: a constant that lives as long as the framework.
    t.setType(unsafe { kCATransitionFade });
    motion::set_length(&t, 0.14);
    motion::add(layer, &t, "words");
}

fn goodbye(layer: Retained<CALayer>) {
    motion::leave(&layer, "opacity", 0.0, 0.12);
    crate::app::after(0.13, move || layer.removeFromSuperlayer());
}

/// Three soft beats while something works. Core Animation runs them, so nothing in Nook does.
fn beats(layer: &CALayer, ink: Ink, r: Rect) {
    let had = motion::inside(layer);
    for i in 0..3 {
        let dot = had.get(i).cloned().unwrap_or_else(|| {
            let dot = CALayer::new();
            dot.setCornerRadius(2.5);
            layer.addSublayer(&dot);
            if motion::moves() {
                motion::beat(&dot, i as f64 * 0.17);
            }
            dot
        });
        let x = r.width / 2.0 - 2.5 + (i as f64 - 1.0) * 7.0;
        dot.setFrame(cgr(Rect::new(x, r.height / 2.0 - 2.5, 5.0, 5.0)));
        dot.setBackgroundColor(Some(&cg(ink)));
    }
}
fn dashes(layer: &CALayer, round: f64, ink: Ink, r: Rect) {
    let had = motion::inside(layer).first().cloned().and_then(|l| l.downcast::<CAShapeLayer>().ok());
    let s = had.unwrap_or_else(|| {
        let s = CAShapeLayer::new();
        s.setFillColor(None);
        s.setLineWidth(1.5);
        s.setLineDashPattern(Some(&NSArray::from_retained_slice(&[NSNumber::new_f64(6.0), NSNumber::new_f64(5.0)])));
        layer.addSublayer(&s);
        s
    });
    let inside = CGRect::new(CGPoint::new(0.75, 0.75), CGSize::new(r.width - 1.5, r.height - 1.5));
    // SAFETY: the corners are smaller than the box, and no transform is given, which means none.
    let path = unsafe { CGPath::with_rounded_rect(inside, round, round, std::ptr::null()) };
    s.setPath(Some(&path));
    s.setStrokeColor(Some(&cg(ink)));
}
fn ring(layer: &CALayer, part: f64, ink: Ink, wide: f64, r: Rect) {
    let had = motion::inside(layer);
    let shape = |i: usize| -> Retained<CAShapeLayer> {
        had.get(i).cloned().and_then(|l| l.downcast::<CAShapeLayer>().ok()).unwrap_or_else(|| {
            let s = CAShapeLayer::new();
            s.setFillColor(None);
            // SAFETY: a constant that lives as long as the framework.
            s.setLineCap(unsafe { objc2_quartz_core::kCALineCapRound });
            layer.addSublayer(&s);
            s
        })
    };
    let round = CGRect::new(CGPoint::new(-r.width / 2.0, -r.height / 2.0), CGSize::new(r.width, r.height));
    // SAFETY: no transform is given, which means none.
    let path = unsafe { CGPath::with_ellipse_in_rect(round, std::ptr::null()) };
    for (i, (s, ink)) in [(shape(0), Ink(ink.3.min(ink.0), ink.1, ink.2, 0.3)), (shape(1), ink)].into_iter().enumerate()
    {
        s.setPath(Some(&path));
        s.setLineWidth(wide);
        s.setStrokeColor(Some(&cg(ink)));
        s.setPosition(CGPoint::new(r.width / 2.0, r.height / 2.0));
        if i == 1 {
            s.setAffineTransform(objc2_core_foundation::CGAffineTransform {
                a: 0.0,
                b: -1.0,
                c: 1.0,
                d: 0.0,
                tx: 0.0,
                ty: 0.0,
            });
            s.setStrokeEnd(part.clamp(0.0, 1.0));
        }
    }
}

fn paint(p: &dyn super::node::Painter, size: Size, dots: f64) -> Option<CFRetained<CGImage>> {
    use objc2_core_graphics::{
        CGBitmapContextGetBytesPerRow, CGBitmapContextGetData, CGBitmapContextGetHeight, CGBitmapContextGetWidth,
    };
    text::picture(size, dots, |cx| {
        let cx = Some(cx);
        let (w, h, row) =
            (CGBitmapContextGetWidth(cx), CGBitmapContextGetHeight(cx), CGBitmapContextGetBytesPerRow(cx));
        let data = CGBitmapContextGetData(cx).cast::<u8>();
        if data.is_null() {
            return;
        }
        // SAFETY: the context owns `row * h` bytes, only this has them while it draws, and they are set before use.
        let out = unsafe { std::slice::from_raw_parts_mut(data, row * h) };
        p.paint(out, w, h, row, dots);
    })
}
