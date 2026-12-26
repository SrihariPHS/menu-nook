//! Which of two versions is newer.

/// "v1.2.0" is newer than "1.1.9"; missing parts count as 0, so "1.2" is "1.2.0".
pub fn is_newer(candidate: &str, current: &str) -> bool {
    let parts = |v: &str| -> Vec<u64> {
        let number = |p: &str| p.chars().take_while(char::is_ascii_digit).collect::<String>().parse().unwrap_or(0);
        v.trim_matches(['v', 'V', ' ']).split('.').filter(|p| !p.is_empty()).map(number).collect()
    };
    let (mut a, mut b) = (parts(candidate), parts(current));
    let n = a.len().max(b.len());
    a.resize(n, 0);
    b.resize(n, 0);
    a > b
}
