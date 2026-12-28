use nook_core::marks::{Mark, plain, read};

#[test]
fn marks_are_read_and_the_rest_is_left() {
    let bold = Mark { bold: true, ..Mark::default() };
    let none = Mark::default();
    assert_eq!(read("**Done.** Yes"), [("Done.".into(), bold), (" Yes".into(), none)]);
    let code = Mark { code: true, ..none };
    assert_eq!(read("run `a*b*c`"), [("run ".into(), none), ("a*b*c".into(), code)]);
    let link = Mark { link: true, ..none };
    assert_eq!(read("[here](https://x.y)."), [("here".into(), link), (".".into(), none)]);
    assert_eq!(read("*so* it")[0], ("so".into(), Mark { italic: true, ..none }));
    let both = Mark { bold: true, italic: true, ..none };
    assert_eq!(read("**a *b* c**")[1], ("b".into(), both));
    for same in ["2 * 3 * 4", "snake_case_name", "**open", "a ** b", "[x] (y)", "`", "``", "", "*", "5 * 4* é"] {
        assert_eq!(plain(same), same, "{same}");
    }
    assert_eq!(plain("\\*not\\* it"), "*not* it");
}
