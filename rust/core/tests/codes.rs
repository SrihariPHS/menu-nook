//! The square a phone's camera reads.

use nook_core::qr::make;

#[test]
fn grows_with_what_is_in_it() {
    assert_eq!(make("https://a.b").unwrap().len(), 21);
    assert_eq!(make(&"a".repeat(213)).unwrap().len(), 57);
    assert!(make(&"a".repeat(214)).is_none());
    let d = make("http://192.168.1.20:43822/#k=abcdefghijklmnop").unwrap();
    // The three corners are there, and the fourth isn't.
    let n = d.len();
    let corner = |r: usize, c: usize| (0..7).all(|i| d[r][c + i] && d[r + 6][c + i] && d[r + i][c] && d[r + i][c + 6]);
    assert!(corner(0, 0) && corner(0, n - 7) && corner(n - 7, 0) && !corner(n - 7, n - 7));
}
