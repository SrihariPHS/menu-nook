//! One small JSON file per tool, in exactly the form Swift's `JSONEncoder` gives them (pretty, sorted, ISO dates), so
//! the two apps can take turns with the same folder and an agent can read either's.

use crate::Date;
use serde::{Deserialize, Deserializer, Serialize, de::DeserializeOwned};
use serde_json::{Value, ser::Formatter};
use std::{
    fs, io,
    marker::PhantomData,
    path::{Path, PathBuf},
};

/// `null` is the same as not being there, as it is in Swift.
pub fn or_default<'de, D: Deserializer<'de>, T: Deserialize<'de> + Default>(d: D) -> Result<T, D::Error> {
    Ok(Option::<T>::deserialize(d)?.unwrap_or_default())
}

pub enum Loaded<T> {
    Missing,
    Value(T),
    /// It couldn't be read, so it was moved aside: the tool starts fresh without losing it.
    Corrupt(PathBuf),
}

impl<T> Loaded<T> {
    pub fn value(self) -> Option<T> {
        match self {
            Loaded::Value(v) => Some(v),
            _ => None,
        }
    }
}

#[derive(Clone, Debug)]
pub struct Store<T> {
    pub path: PathBuf,
    kind: PhantomData<fn() -> T>,
}

impl<T: Serialize + DeserializeOwned> Store<T> {
    pub fn at(path: impl Into<PathBuf>) -> Self {
        Self { path: path.into(), kind: PhantomData }
    }
    /// `<folder>/<name>.json`
    pub fn named(folder: &Path, name: &str) -> Self {
        Self::at(folder.join(format!("{name}.json")))
    }

    pub fn load(&self) -> Loaded<T> {
        match fs::read(&self.path) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Loaded::Missing,
            // There, but it can't be opened. Starting fresh would save over it, so it is moved aside like a damaged one.
            Err(_) => {}
            Ok(data) => {
                if let Ok(value) = serde_json::from_slice(&data) {
                    return Loaded::Value(value);
                }
            }
        }
        let aside = self.path.with_extension(format!("corrupt-{}.json", Date::now().0 as i64));
        // If it can't even be moved, saving will replace it, exactly as if it had been.
        let _ = fs::rename(&self.path, &aside);
        Loaded::Corrupt(aside)
    }

    /// Whole or not at all: written beside the file, then put in its place.
    pub fn save(&self, value: &T) -> io::Result<()> {
        write_whole(&self.path, text(value).as_bytes())
    }
}

/// Replaces a file in one step, so nobody ever reads half of it.
pub fn write_whole(path: &Path, data: &[u8]) -> io::Result<()> {
    if let Some(folder) = path.parent() {
        fs::create_dir_all(folder)?;
    }
    let name = path.file_name().unwrap_or_default().to_string_lossy();
    let beside = path.with_file_name(format!(".{name}.{}", crate::Uuid::new()));
    let done = fs::write(&beside, data).and_then(|()| fs::rename(&beside, path));
    if done.is_err() {
        let _ = fs::remove_file(&beside);
    }
    done
}

/// A value as Swift writes it.
pub fn text<T: Serialize + ?Sized>(value: &T) -> String {
    // By way of `Value`, whose keys are sorted.
    let value = serde_json::to_value(value).unwrap_or(Value::Null);
    let mut out = Vec::new();
    let mut to = serde_json::Serializer::with_formatter(&mut out, Swift { depth: 0, any: false });
    if value.serialize(&mut to).is_err() {
        return "null".into();
    }
    String::from_utf8(out).unwrap_or_else(|_| "null".into())
}

/// The same, with dates to the second, as `--json` prints them.
pub fn text_with_seconds<T: Serialize + ?Sized>(value: &T) -> String {
    // Asked of the dates themselves: words you copied can look just like one, and those stay as they are.
    crate::date::to_the_second(|| text(value))
}

struct Swift {
    depth: usize,
    any: bool,
}

impl Swift {
    fn line<W: ?Sized + io::Write>(&self, w: &mut W) -> io::Result<()> {
        w.write_all(b"\n")?;
        (0..self.depth).try_for_each(|_| w.write_all(b"  "))
    }
    fn open<W: ?Sized + io::Write>(&mut self, w: &mut W, c: &[u8]) -> io::Result<()> {
        self.depth += 1;
        self.any = false;
        w.write_all(c)
    }
    fn close<W: ?Sized + io::Write>(&mut self, w: &mut W, c: &[u8]) -> io::Result<()> {
        self.depth -= 1;
        // An empty one has a blank line in it.
        if !self.any {
            w.write_all(b"\n")?;
        }
        self.line(w)?;
        self.any = true;
        w.write_all(c)
    }
    fn next<W: ?Sized + io::Write>(&mut self, w: &mut W, first: bool) -> io::Result<()> {
        if !first {
            w.write_all(b",")?;
        }
        self.line(w)
    }
}

impl Formatter for Swift {
    fn begin_array<W: ?Sized + io::Write>(&mut self, w: &mut W) -> io::Result<()> {
        self.open(w, b"[")
    }
    fn end_array<W: ?Sized + io::Write>(&mut self, w: &mut W) -> io::Result<()> {
        self.close(w, b"]")
    }
    fn begin_array_value<W: ?Sized + io::Write>(&mut self, w: &mut W, first: bool) -> io::Result<()> {
        self.next(w, first)
    }
    fn end_array_value<W: ?Sized + io::Write>(&mut self, _: &mut W) -> io::Result<()> {
        self.any = true;
        Ok(())
    }
    fn begin_object<W: ?Sized + io::Write>(&mut self, w: &mut W) -> io::Result<()> {
        self.open(w, b"{")
    }
    fn end_object<W: ?Sized + io::Write>(&mut self, w: &mut W) -> io::Result<()> {
        self.close(w, b"}")
    }
    fn begin_object_key<W: ?Sized + io::Write>(&mut self, w: &mut W, first: bool) -> io::Result<()> {
        self.next(w, first)
    }
    fn begin_object_value<W: ?Sized + io::Write>(&mut self, w: &mut W) -> io::Result<()> {
        w.write_all(b" : ")
    }
    fn end_object_value<W: ?Sized + io::Write>(&mut self, _: &mut W) -> io::Result<()> {
        self.any = true;
        Ok(())
    }
    /// A whole number has no ".0", and very small and very large ones have a power.
    fn write_f64<W: ?Sized + io::Write>(&mut self, w: &mut W, v: f64) -> io::Result<()> {
        if v == v.trunc() && v.abs() < 1e16 {
            write!(w, "{v:.0}")
        } else if (1e-4..1e16).contains(&v.abs()) {
            write!(w, "{v}")
        } else {
            // 1e-05 and 1.5e+20
            let text = format!("{v:e}");
            let (digits, power) = text.split_once('e').unwrap_or((&text, "0"));
            write!(w, "{digits}e{:+03}", power.parse::<i32>().unwrap_or(0))
        }
    }
    fn write_string_fragment<W: ?Sized + io::Write>(&mut self, w: &mut W, s: &str) -> io::Result<()> {
        let mut rest = s;
        while let Some(i) = rest.find('/') {
            w.write_all(&rest.as_bytes()[..i])?;
            w.write_all(b"\\/")?;
            rest = &rest[i + 1..];
        }
        w.write_all(rest.as_bytes())
    }
}
