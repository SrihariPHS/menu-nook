//! Ported from ArrangeTests, HomeGridTests, HoodTests, NotchFeelTests, NotchGestureTests, NotchTests, SectionSwipeTests,
//! ShelfStripTests, FloatTests and PaintTests.
use nook_core::{
    Point, Rect, Size, Uuid, arrange,
    float::{self, FloatKind, FloatState, FloatWindow, VideoStatus},
    gesture::{self, Arrival, Direction, NotchSwipe, Phase, Scroll, SectionSwipe},
    home::{self, Placed, Tile},
    hood::{self, Hood, Opening},
    layout::{self, IslandForm, IslandLook},
    lens::{Lens, Mark},
    link::{self, Link, Place, Site, x_sign_in},
    shelf::{self, ShelfStrip},
    sky::Scene,
    sky_paint::{self, Picture},
    subtitles::{self, Cue},
};

#[test]
fn your_order_is_kept_and_new_things_fit_in() {
    let all = ["timer", "book", "plan", "stats"];
    let order = |s: &str| arrange::order(s, &all).join(",");
    assert_eq!(order(""), "timer,book,plan,stats");
    assert_eq!(order("stats,timer,gone,timer"), "stats,timer,book,plan");
    assert_eq!(order("plan,stats,book"), "timer,plan,stats,book");
    let have = arrange::order("", &all);
    assert_eq!(arrange::put("stats", 0, &have)[0], "stats");
    assert_eq!(arrange::put("timer", 99, &have)[3], "timer");

    let mut row: Vec<Rect> = (0..4).map(|i| Rect::new(f64::from(i) * 40.0, 0.0, 36.0, 36.0)).collect();
    row.push(Rect::new(0.0, 40.0, 36.0, 36.0));
    let slot = |x, y| arrange::slot(Point::new(x, y), &row);
    assert_eq!((slot(-5.0, 10.0), slot(70.0, 10.0), slot(30.0, 50.0)), (0, 2, 5));
    let sizes = arrange::sizes("sky:200,timer:,x,book:nan,next:210.4");
    assert_eq!(arrange::sizes_text(&sizes), "next:210,sky:200");
}

#[test]
fn beside_the_camera() {
    let fit = |w: &[f64], room| layout::live_fit(w, 24.0, 6.0, room);
    assert_eq!(fit(&[80.0, 120.0], 300.0), [80.0, 120.0]);
    assert_eq!(fit(&[80.0, 120.0], 130.0), [80.0, 24.0]);
    assert_eq!(fit(&[80.0, 120.0, 60.0], 62.0), [24.0, 24.0]);
    assert_eq!(fit(&[80.0], 0.0), [24.0]);
    assert!(fit(&[], 100.0).is_empty());
    assert_eq!(layout::live_starts(&[24.0, 80.0], 6.0), [6.0, 36.0]);
}

fn tiles() -> Vec<Tile> {
    home::tiles("sky:0.6.6,timer:0.9.6,next:0.7.3,clips:3.7.3")
}

#[test]
fn tiles_slide_left_and_never_overlap() {
    let mut all = tiles();
    assert_eq!(home::place(&all, 6).iter().map(|p| p.column).collect::<Vec<_>>(), [0, 6, 15, 15]);
    for (i, (w, t)) in [(2, 2), (7, 2), (3, 6), (14, 9), (5, 4), (2, 5)].into_iter().enumerate() {
        let new = Tile::new(&format!("n{i}"), i as i32, w, t);
        all = home::put(&new, (i * 3) as f64, (i % 4) as f64, &all, 6);
    }
    let rects: Vec<Rect> = home::place(&all, 6).iter().map(home::rect).collect();
    assert_eq!(rects.len(), 10);
    for (i, a) in rects.iter().enumerate() {
        for b in &rects[i + 1..] {
            let apart = a.max_x() <= b.x || b.max_x() <= a.x || a.max_y() <= b.y || b.max_y() <= a.y;
            assert!(apart, "{a:?} {b:?}");
        }
        assert!(a.y >= 0.0 && a.max_y() <= home::length(6) + 0.1);
    }
}

#[test]
fn a_tile_goes_where_it_is_dropped() {
    let t = tiles();
    let ids = |v: Vec<Tile>| v.into_iter().map(|t| t.id).collect::<Vec<_>>();
    assert_eq!(ids(home::put(&t[0], 9.0, 0.0, &t, 6)), ["timer", "sky", "next", "clips"]);
    let up = home::put(&t[3], 15.0, -0.4, &t, 6);
    assert_eq!(up.iter().find(|t| t.id == "clips").unwrap().row, 0);
    assert_eq!(home::put(&t[1], 6.4, 0.2, &t, 6), t);

    let some = home::tiles("sky:0.6.6,music:0.7.2");
    let new = home::add(&Tile::new("stats", 0, 6, 2), &some, 6);
    assert_eq!((home::width(&new, 6), new[2].row), (13, 2));
    assert_eq!(home::add(&Tile::new("book", 0, 5, 6), &some, 6)[2].row, 0);
}

#[test]
fn home_survives_bad_text_and_older_nooks() {
    assert_eq!(home::text(&tiles()), "sky:0.6.6,timer:0.9.6,next:0.7.3,clips:3.7.3");
    assert_eq!(home::tiles("sky:1.2,x,book:a.b.c,next:0.7.3,next:0.2.2"), [Tile::new("next", 0, 7, 3)]);
    assert!(home::place(&tiles(), 3).iter().all(|p| p.tile.row + p.tile.tall <= 3));
    let huge = home::place(&[Tile::new("a", 99, 99, 99)], 4);
    assert_eq!(huge, [Placed { tile: Tile::new("a", 0, 14, 4), column: 0 }]);

    let usual = home::tiles("sky:0.6.6,timer:0.9.6,next:0.7.3,clips:0.7.3,music:0.7.2");
    let usual = |id: &str| usual.iter().find(|t| t.id == id).cloned();
    let carried = |o: &str, w: &str| home::text(&home::carried(&arrange::list(o), &arrange::sizes(w), 6, usual));
    assert_eq!(carried("sky,timer,next,clips", ""), home::text(&tiles()));
    assert_eq!(carried("music,next,gone,sky", "music:246,sky:246"), "music:0.8.2,next:2.8.4,sky:0.8.6");
}

const REST: Size = Size::new(179.0, 32.0);
const OPEN: Size = Size::new(780.0, 220.0);

#[test]
fn the_hood_pours_out_of_the_camera() {
    let at = |p, way, gather| Hood::at(p, REST, OPEN, way, gather, 0.0);
    for way in [Opening::Pour, Opening::Bloom] {
        let (shut, full) = (at(0.0, way, 0.0), at(1.0, way, 0.0));
        assert_eq!((shut.width, shut.height, shut.sag), (179.0, 32.0, 0.0));
        assert!((full.width - 780.0).abs() < 0.01 && (full.height - 220.0).abs() < 0.01 && full.sag < 0.01);
        assert!((0..4).all(|o| Hood::content_opacity(1.0, o, way) == 1.0));
    }
    let mut last = at(0.0, Opening::Pour, 0.0);
    for i in 1..=200 {
        let p = f64::from(i) / 200.0;
        let h = at(p, Opening::Pour, 0.0);
        assert!(h.width >= last.width && h.height >= last.height);
        assert!(h.radius + h.flare <= h.height + 0.001 && h.radius * 2.0 <= h.width);
        last = h;
        // Closing, it is wide only while it is also deep: never a long strip along the menu bar.
        let c = at(p, Opening::Pour, 1.0);
        let (wide, deep) = ((c.width - 179.0) / 601.0, (c.height - 32.0) / 188.0);
        assert!((wide - deep).abs() < 0.02);
    }
    let past = at(1.05, Opening::Pour, 0.0);
    assert!(past.height > 220.0 && (past.width - 780.0).abs() < 0.01 && at(0.5, Opening::Pour, 0.0).sag > 20.0);
    assert_eq!(Hood::content_opacity(0.45, 0, Opening::Pour), 0.0);
    assert!(Hood::content_opacity(0.7, 3, Opening::Pour) < Hood::content_opacity(0.7, 0, Opening::Pour));
}

#[test]
fn the_dial() {
    let n = hood::MINUTES.len();
    assert_eq!(
        (hood::landing(12.0, 0.0, n), hood::landing(2.0, -400.0, n), hood::landing(20.0, 400.0, n)),
        (12, 0, n - 1)
    );
    assert!(hood::landing(12.0, 30.0, n) > 14);
    assert!(hood::rubber(-100.0, n) > -1.7 && hood::rubber(5.0, n) == 5.0);
    assert_eq!(hood::MINUTES[hood::index_of(25)], 25);
    let marks: Vec<(usize, i32)> = hood::MINUTES.iter().copied().enumerate().filter(|m| hood::labelled(m.1)).collect();
    assert_eq!(marks.iter().map(|m| m.1).collect::<Vec<_>>(), [5, 15, 30, 45, 60, 90, 120, 150, 180]);
    // At 17 points a stop, two numbers need two stops between them.
    assert!(marks.windows(2).all(|w| w[1].0 - w[0].0 >= 2));
}

#[test]
fn how_the_pointer_arrives() {
    assert_eq!(gesture::arrival(1.0, -6.0), Some(Arrival::Upward));
    assert_eq!(gesture::arrival(-6.0, 1.0), Some(Arrival::Sideways));
    assert_eq!((gesture::arrival(1.0, -1.0), gesture::arrival(0.0, 6.0)), (None, None));
    for d in [0.11, 0.32] {
        assert!(
            gesture::hover_delay(d, Some(Arrival::Upward)) < d && gesture::hover_delay(d, Some(Arrival::Sideways)) > d
        );
        assert_eq!(gesture::hover_delay(d, None), d);
    }
    assert_eq!(gesture::hover_delay(0.0, Some(Arrival::Sideways)), 0.0);
}

fn fingers(phase: Phase, dx: f64, dy: f64) -> Scroll {
    Scroll { phase, precise: true, momentum: false, eligible: true, dx, dy, inverted: false }
}

#[test]
fn swiping_the_notch() {
    use Direction::{Down, Up};
    use Phase::{Began, Changed, Other};
    for inverted in [false, true] {
        let down = if inverted { 1.0 } else { -1.0 };
        let mut g = NotchSwipe::default();
        let mut go = |phase, y: f64, way| g.update(Scroll { inverted, ..fingers(phase, 0.0, y * down) }, way);
        assert!(!go(Began, 8.0, Down) && !go(Changed, 25.0, Down) && go(Changed, 1.0, Down));
        assert!(!go(Changed, 50.0, Down) && go(Began, -34.0, Up));
    }
    let mut g = NotchSwipe::default();
    let mut go = |phase, x, y| g.update(fingers(phase, x, y), Down);
    // Sideways, or the wrong way, spoils the whole movement.
    assert!(!go(Began, -10.0, -2.0) && !go(Changed, 0.0, -80.0));
    assert!(!go(Began, 0.0, 10.0) && !go(Changed, 0.0, -80.0));
    assert!(!go(Began, 24.0, -34.0) && go(Changed, 0.0, -3.0));
    assert!(!go(Began, 0.0, -20.0) && !go(Other, 0.0, -20.0) && !go(Changed, 0.0, -80.0));
    assert!(!go(Began, 0.0, -20.0) && !go(Began, 0.0, -20.0) && go(Changed, 0.0, -14.0));
    // Neither a wheel, nor what carries on after the fingers lift, nor anywhere else.
    let far = fingers(Began, 0.0, -80.0);
    for no in [Scroll { precise: false, ..far }, Scroll { momentum: true, ..far }, Scroll { eligible: false, ..far }] {
        assert!(!g.update(no, Down) && !g.update(fingers(Changed, 0.0, -80.0), Down));
    }
}

#[test]
fn swiping_between_pages() {
    let run = |moves: &[(f64, f64)]| {
        let mut s = SectionSwipe::default();
        moves
            .iter()
            .map(|m| {
                s.go(m.0, m.1);
                s.step()
            })
            .collect::<Vec<_>>()
    };
    assert_eq!(run(&[(0.0, 0.0), (-8.0, 2.0), (-26.0, 0.0), (30.0, 1.0), (44.0, 0.0)]), [0, 0, 1, 0, -1]);
    assert_eq!(run(&[(1.0, 7.0), (-66.0, 4.0)]), [0, 0]);
    assert_eq!(run(&[(-12.0, 3.0), (-8.0, 2.0)]), [0, 1]);
    assert_eq!(run(&[(5.0, 5.0), (20.0, 6.0)]), [0, -1]);
}

#[test]
fn where_the_camera_is() {
    let screen = Rect::new(-1470.0, 70.0, 1470.0, 956.0);
    let left = Rect::new(-1470.0, 994.0, 649.0, 32.0);
    let right = Rect::new(-649.0, 994.0, 649.0, 32.0);
    let gap = layout::cutout(screen, Some(left), Some(right), 32.0);
    assert_eq!(gap, Some(Rect::new(-821.0, 994.0, 172.0, 32.0)));
    let g = gap.unwrap();
    assert!(layout::hover_hit(Point::new(g.mid_x(), screen.max_y()), gap));
    assert!(!layout::hover_hit(Point::new(g.max_x() + 1.0, g.mid_y()), gap));
    assert!(!layout::hover_hit(Point::new(g.mid_x(), g.y - 1.0), gap) && !layout::hover_hit(Point::default(), None));
    for (l, r, top) in [
        (Some(left), None, 32.0),
        (Some(left), Some(right), 0.0),
        (Some(right), Some(left), 32.0),
        (Some(left), Some(right.moved(2000.0, 0.0)), 32.0),
    ] {
        assert_eq!(layout::cutout(screen, l, r, top), None);
    }
    assert_eq!((layout::depth(32.0, 33.0), layout::depth(38.0, 0.0), layout::depth(0.0, 24.0)), (33.0, 39.0, 0.0));
}

const FORMS: [IslandForm; 5] =
    [IslandForm::Dip, IslandForm::Pill, IslandForm::Dot, IslandForm::Dynamic, IslandForm::Notch];

#[test]
fn an_island_without_a_camera() {
    let screen = Rect::new(0.0, 0.0, 1440.0, 900.0);
    let visible = Rect::new(0.0, 70.0, 1440.0, 806.0);
    let at = |v, form, camera| layout::island(screen, v, form, camera, 0.0);
    let dip = at(visible, IslandForm::Dip, false).unwrap();
    assert_eq!((dip.max_y(), dip.height, dip.mid_x()), (900.0, 24.0, 720.0));
    let pill = at(visible, IslandForm::Pill, false).unwrap();
    assert!(pill.y >= visible.max_y() && pill.max_y() < 900.0 && pill.height == 21.0);
    let under = at(visible, IslandForm::Dip, true).unwrap();
    assert_eq!((visible.max_y() - under.max_y(), under.height), (6.0, 32.0));
    assert_eq!(at(screen, IslandForm::Pill, false).unwrap().max_y(), 894.0);
    assert_eq!(at(screen, IslandForm::Dip, false).unwrap().max_y(), 900.0);
    assert_eq!(at(Rect::new(0.0, 0.0, 300.0, 800.0), IslandForm::Pill, false), None);

    let (screen, visible) = (Rect::new(-1440.0, 0.0, 1440.0, 900.0), Rect::new(-1400.0, 0.0, 1400.0, 868.0));
    for camera in [true, false] {
        let mut widths: Vec<f64> = FORMS
            .into_iter()
            .map(|f| {
                let left = layout::island(screen, visible, f, camera, -2.0).unwrap();
                let right = layout::island(screen, visible, f, camera, 2.0).unwrap();
                assert_eq!((left.x, right.max_x()), (visible.x, visible.max_x()));
                IslandLook::new(f, left.size(), None).rect.width
            })
            .collect();
        widths.sort_by(f64::total_cmp);
        widths.dedup();
        assert_eq!(widths.len(), 5);
    }

    let window = Size::new(layout::ISLAND_REACH, 21.0);
    let dot = IslandLook::new(IslandForm::Dot, window, None);
    assert!(dot.rect.width == dot.rect.height && dot.rect.width < 15.0 && dot.rect.mid_y() == 10.5 && !dot.live);
    assert_eq!((dot.target(window).width, dot.target(window).height), (72.0, 21.0));
    let dip = IslandLook::new(IslandForm::Dip, window, None);
    assert!(dip.rect.max_y() == 21.0 && dip.sag > 0.0 && dip.rect.height < 5.0);
    for f in FORMS {
        let live = IslandLook::new(f, window, Some(150.0));
        assert!(live.live && live.rect == Rect::new(85.0, 0.0, 150.0, 21.0) && live.sag == 0.0);
        assert_eq!(IslandLook::new(f, window, Some(900.0)).rect.width, window.width);
    }
}

#[test]
fn the_shelf_strip_keeps_travelling() {
    let ids: Vec<Uuid> = (0..4).map(|_| Uuid::new()).collect();
    let at = |i: usize| ShelfStrip::default().landing(Some(ids[i]), &ids, 0);
    let s = at(2);
    assert_eq!([0, 1, -1, 2].map(|k| s.id_at(k, &ids).unwrap()), [ids[2], ids[3], ids[1], ids[0]]);
    let mut s = at(3);
    assert_eq!(
        (s.land(Some(ids[0]), &ids, 1), s.land(Some(ids[3]), &ids, -1), s.land(Some(ids[1]), &ids, -1)),
        (1, -1, -2)
    );
    let mut s = at(0);
    for k in 1..=9 {
        s.land(Some(ids[k % 4]), &ids, 1);
    }
    assert_eq!((s.slot, s.id_at(8, &ids)), (9, Some(ids[0])));
    assert_eq!(ShelfStrip::window(6.4), 5..=7);
    let mut s = at(0);
    assert_eq!(
        (s.land(Some(ids[3]), &ids, 0), s.land(Some(ids[1]), &ids, 0), s.land(Some(ids[1]), &ids, 0)),
        (-1, 2, 0)
    );
    let mut s = at(1);
    assert_eq!(s.id_at(0, &[ids[0], ids[2]]), None);
    assert_eq!((s.land(Some(Uuid::new()), &ids, 1), s.land(Some(ids[2]), &ids, 1), s.shown), (0, 0, Some(ids[2])));

    // Every point of a swipe moves the shelf by the same amount, however many books it goes past.
    let (mut s, mut passed, mut last, mut current) = (at(0), 0.0, 0.0, 0usize);
    for i in 1..=300 {
        let mut drag = -f64::from(i) / 100.0 + passed;
        let by = shelf::passing(drag);
        if by != 0 {
            current = (current as i64 + by).rem_euclid(4) as usize;
            s.land(Some(ids[current]), &ids, by);
            passed += by as f64;
            drag += by as f64;
        }
        assert!((s.position(drag) - last - 0.01).abs() < 0.0001);
        last = s.position(drag);
    }
    assert_eq!(current, 3);
    assert_eq!([-0.59, -0.6, 0.6].map(shelf::passing), [0, 1, -1]);
}

fn web(p: Option<Place>) -> Option<String> {
    match p {
        Some(Place::Web(l)) => Some(l.text),
        _ => None,
    }
}
fn l(s: &str) -> Link {
    Link::parse(s).unwrap()
}

#[test]
fn links_files_and_searches() {
    assert_eq!(web(link::entry("  youtu.be/abc ")).unwrap(), "https://youtu.be/abc");
    assert_eq!(link::entry("/tmp/My movie.mp4"), Some(Place::File("/tmp/My movie.mp4".into())));
    assert!(matches!(link::entry("~/Movies/a.mov"), Some(Place::File(_))));
    let search = web(link::entry("C++ & Swift")).unwrap();
    assert_eq!(l(&search).value("search_query").unwrap(), "C++ & Swift");
    for no in [" ", "twitter://timeline", "https://private:example@localhost/", "mailto:example@example.com"] {
        assert_eq!(link::entry(no), None, "{no}");
    }
    assert_eq!(web(link::normalize("x.com")).unwrap(), "https://x.com");
    assert!(web(link::normalize("swift concurrency")).unwrap().starts_with("https://duckduckgo.com/"));
    assert_eq!(link::normalize("  "), None);
    for (u, id) in [
        ("https://www.youtube.com/watch?v=dQw4&t=1", Some("dQw4")),
        ("https://youtu.be/xyz", Some("xyz")),
        ("https://m.youtube.com/shorts/s1", Some("s1")),
        ("https://x.com/home", None),
    ] {
        assert_eq!(l(u).youtube_id().as_deref(), id);
    }
    assert!(l("https://a.com/a/b.MOV").looks_like_video());
    for no in ["https://x.com", "https://notyoutube.com/watch?v=xyz", "https://nottwitch.tv/abc"] {
        assert!(!l(no).looks_like_video());
    }
    let host = |s: &str| link::pasted(s).map(|l| l.host);
    assert_eq!(host("  HTTPS://example.com/video?a=1&b=2\n").as_deref(), Some("example.com"));
    assert_eq!(host("https://archive.zip").as_deref(), Some("archive.zip"));
    assert_eq!(link::pasted("youtu.be/xyz").unwrap().text, "https://youtu.be/xyz");
    for no in [
        "holiday.mov",
        "readme.pdf",
        "file:///etc/passwd",
        "just words",
        "javascript:alert(1)",
        "user@example.com",
        "https://",
        "https://one.com\nhttps://two.com",
        "secret.token.value!",
        "https://user:pass@example.com",
    ] {
        assert_eq!(link::pasted(no), None, "{no}");
    }
}

#[test]
fn sites() {
    let of = |s: &str| Site::of(&l(s));
    assert_eq!(of("https://web.whatsapp.com/"), Some(Site::Whatsapp));
    assert_eq!(of("https://au.pinterest.com/"), Some(Site::Pinterest));
    assert_eq!((of("https://notinstagram.com/"), of("https://notx.com/")), (None, None));
    for s in Site::ALL {
        assert_eq!(of(s.home()), Some(s));
        assert_eq!(Site::from_id(s.id()), Some(s));
    }
    let gsi = "https://accounts.google.com/gsi/select?origin=https%3A%2F%2Fx.com&state=temporary";
    let mut w = FloatWindow { x: 787.0, ..FloatWindow::new(FloatKind::Web, gsi) };
    assert!(w.recover_x_sign_in() && !w.recover_x_sign_in());
    assert_eq!((w.site, w.url.as_str(), w.x), (Some(Site::X), x_sign_in::LOGIN, 787.0));
    for no in [
        "https://accounts.google.com/gsi/select?origin=https://x.com.example.org",
        "https://accounts.google.com.example.org/gsi/select?origin=https://x.com",
        "https://accounts.google.com/gsi/select?origin=https://pinterest.com",
        "https://mail.google.com/mail/u/0",
    ] {
        assert!(!x_sign_in::belongs_to_x(&l(no)));
    }
    let google = l("https://accounts.google.com/o/oauth2/auth");
    assert!(x_sign_in::intercept(&google, Some(&l("https://x.com"))));
    assert!(!x_sign_in::intercept(&google, Some(&l("https://calendar.google.com"))));
}

#[test]
fn windows_stay_where_they_can_be_reached() {
    let s = Rect::new(0.0, 0.0, 1000.0, 800.0);
    assert_eq!(float::corner(1, (200.0, 100.0), s, 16.0), Point::new(784.0, 684.0));
    let snap = |x, y| float::snap(Rect::new(x, y, 200.0, 100.0), s, 48.0);
    assert_eq!((snap(790.0, 690.0), snap(400.0, 300.0)), (Some(Point::new(784.0, 684.0)), None));
    assert_eq!(snap(5.0, 30.0), Some(Point::new(16.0, 16.0)));

    let inside = |o: Rect, i: Rect| i.x >= o.x && i.y >= o.y && i.max_x() <= o.max_x() && i.max_y() <= o.max_y();
    let screen = Rect::new(-1280.0, 30.0, 1280.0, 720.0);
    let tall = float::fitted(Rect::new(-500.0, 50.0, 480.0, 270.0), screen, Some(9.0 / 16.0));
    assert!(inside(screen, tall) && (tall.width / tall.height - 9.0 / 16.0).abs() < 0.002);
    let lost = float::fitted(Rect::new(1200.0, -1300.0, 420.0, 640.0), screen, None);
    assert!(inside(screen, lost) && lost.width == 420.0);

    let screen = Rect::new(0.0, 0.0, 1470.0, 923.0);
    for bad in [
        Rect::new(786.0, f64::NAN, 397.0, f64::NAN),
        Rect::new(0.0, 0.0, 10.0, -20.0),
        Rect::new(f64::INFINITY, 10.0, 320.0, 400.0),
    ] {
        let safe = float::restored(bad, screen);
        assert!(!float::valid(&bad) && inside(screen, safe) && safe.width >= 230.0);
    }

    let screen = Rect::new(-1440.0, 72.0, 1440.0, 900.0);
    let to = |x, y, on, option, command| float::snap_target(Rect::new(x, y, 400.0, 280.0), screen, on, option, command);
    assert_eq!(to(-1060.0, 350.0, true, false, false), None);
    assert_eq!(to(-1060.0, 350.0, false, false, true).map(|r| (r.x, r.y)), Some((-1424.0, 88.0)));
    assert_eq!(to(-1060.0, 350.0, true, true, true), None);
    assert_eq!(to(-402.0, 691.0, true, false, false).map(|r| (r.x, r.y)), Some((-416.0, 676.0)));
    assert_eq!(to(f64::NAN, 691.0, true, false, true), None);

    let (left, right) = (Rect::new(-1200.0, 0.0, 1200.0, 800.0), Rect::new(0.0, 0.0, 1400.0, 920.0));
    for stays in [Rect::new(-181.0, 540.0, 360.0, 200.0), Rect::new(-1240.0, -42.0, 360.0, 200.0)] {
        assert_eq!(float::reachable(stays, &[left, right]), stays);
    }
    let back = float::reachable(Rect::new(-1610.0, 700.0, 360.0, 200.0), &[left, right]);
    assert!(back.width == 360.0 && back.max_y() <= 800.0 && back.mid_x() >= -1168.0);

    let mut state: FloatState = serde_json::from_str(r#"{"windows":[],"bookmarks":[]}"#).unwrap();
    state.remember(Site::X, Rect::new(100.0, 80.0, 370.0, 660.0));
    let again: FloatState = serde_json::from_str(&nook_core::json::text(&state)).unwrap();
    assert_eq!(again.saved_frames.unwrap()["x"].height, 660.0);
}

#[test]
fn video_words() {
    assert_eq!([5.9, 187.0, 3723.0, f64::NAN].map(float::video_time), ["0:05", "3:07", "1:02:03", "0:00"]);
    assert_eq!([1.0, 1.5, 0.75].map(float::video_rate), ["1×", "1.5×", "0.75×"]);
    let v = |duration| VideoStatus { time: 30.0, duration, paused: true, rate: 1.0, muted: false, ad: false };
    assert_eq!((v(Some(60.0)).progress(), v(None).progress()), (0.5, 0.0));
    assert_eq!([-1.0, 0.25, 3.0].map(|f| v(Some(90.0)).seek(f)), [Some(0.0), Some(22.5), Some(90.0)]);
    assert_eq!((v(None).seek(0.5), v(Some(f64::INFINITY)).seek(0.5)), (None, None));
}

#[test]
fn subtitle_files() {
    let srt = "1\n00:00:01,000 --> 00:00:03,500\nHello <i>there</i>\n\n2\n00:00:03,000 --> 00:00:05,000\n{\\an8}Second\nline\n";
    let cues = subtitles::parse(srt);
    assert_eq!(cues[0], Cue { start: 1.0, end: 3.5, text: "Hello there".into() });
    let at = |t| subtitles::text_at(t, &cues);
    assert_eq!([0.5, 2.0, 3.2, 5.0].map(at), ["", "Hello there", "Hello there\nSecond\nline", ""]);
    assert_eq!(subtitles::boundaries(&cues), [1.0, 3.0, 3.5, 5.0]);
    let vtt = "WEBVTT\n\nintro\n01:02.250 --> 01:04.000 align:start\n<c.yellow>Hi</c> &amp; bye\n\n1:00:00.000 --> 1:00:01.000\nLate";
    let v = subtitles::parse(vtt);
    assert_eq!((v[0].start, v[1].start, v[0].text.as_str()), (62.25, 3600.0, "Hi & bye"));
}

fn average(p: &Picture) -> [f64; 4] {
    let n = p.pixels.len() as f64 / 4.0 * 255.0;
    let of = |k: usize| p.pixels.iter().skip(k).step_by(4).map(|v| f64::from(*v)).sum::<f64>() / n;
    [of(2), of(1), of(0), of(3)]
}

#[test]
fn skies_look_like_their_weather() {
    let clear = Scene { cloud: 0.08, rain: 0.0, snow: 0.0, storm: false, sun: 1.0, travel: 0.5 };
    let paint = |s: Scene| sky_paint::paint(&s, 60.0, 40.0, 1.4, 0.0).unwrap();
    let sky = |sun| average(&paint(Scene { sun, ..clear }).sky);
    let (noon, night, dusk) = (sky(0.9), sky(-0.8), sky(0.05));
    assert!(noon[2] > noon[0] && noon[2] > night[2] * 3.0 && dusk[0] > dusk[2] * 0.9);
    let cover = |cloud| average(&paint(Scene { cloud, ..clear }).clouds.unwrap())[3];
    assert!(cover(0.95) > cover(0.25) + 0.2);
    assert!(paint(clear).fall.is_none());
    let rain = paint(Scene { cloud: 0.9, rain: 0.8, ..clear }).fall.unwrap();
    let snow = paint(Scene { cloud: 0.9, snow: 0.8, ..clear }).fall.unwrap();
    assert!(rain.height > 100 && average(&rain)[3] > 0.002 && average(&snow)[3] > 0.002);
    assert!(sky_paint::paint(&clear, 0.0, 0.0, 1.4, 0.0).is_none());
}

#[test]
fn glass_over_the_marks() {
    let draw = |lens: Lens, w: usize, h: usize| {
        let mut out = vec![255u8; w * h * 4];
        lens.draw(&mut out, w, h, w * 4, 2.0);
        out
    };
    let mark = |x, tall| Mark { x, half: (1.0, tall), colour: [1.0; 4] };
    let lens = Lens::new([10.0, 50.0, 90.0].map(|x| mark(x, 8.0)).to_vec(), (50.0, 20.0), (20.0, 15.0));
    let out = draw(lens, 200, 80);
    let alpha = |x: usize, y: usize| out[(y * 200 + x) * 4 + 3];
    assert_eq!((alpha(20, 40), alpha(30, 40), alpha(0, 0)), (255, 0, 0));
    assert!(alpha(100, 40) > 250 && (5..=30).contains(&alpha(110, 40)));
    // Nothing is drawn outside.
    draw(Lens::new(vec![mark(-3.0, 8.0), mark(400.0, 80.0)], (0.0, 0.0), (40.0, 30.0)), 60, 20);
    assert!(draw(Lens::new(vec![], (0.0, 0.0), (0.0, 0.0)), 8, 8).iter().all(|b| *b == 0));
}
