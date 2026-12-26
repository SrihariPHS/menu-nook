//! Ids, written as Swift writes them: capitals with dashes.

use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error};
use std::{fmt, fs::File, io::Read, str::FromStr};

#[derive(Clone, Copy, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Uuid([u8; 16]);

impl Uuid {
    pub const fn from_bytes(bytes: [u8; 16]) -> Self {
        Self(bytes)
    }

    /// A new random one (version 4).
    pub fn new() -> Self {
        let mut b = [0u8; 16];
        if File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut b)).is_err() {
            // Never expected on a Mac. The clock still tells two apart.
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_nanos());
            b = now.to_le_bytes();
        }
        b[6] = b[6] & 0x0f | 0x40;
        b[8] = b[8] & 0x3f | 0x80;
        Self(b)
    }
}

impl fmt::Display for Uuid {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        for (i, b) in self.0.iter().enumerate() {
            if matches!(i, 4 | 6 | 8 | 10) {
                f.write_str("-")?;
            }
            write!(f, "{b:02X}")?;
        }
        Ok(())
    }
}

impl fmt::Debug for Uuid {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Display::fmt(self, f)
    }
}

impl FromStr for Uuid {
    type Err = ();
    fn from_str(s: &str) -> Result<Self, ()> {
        let b = s.as_bytes();
        if b.len() != 36 || [8, 13, 18, 23].iter().any(|&i| b[i] != b'-') {
            return Err(());
        }
        let hex: Vec<u8> = b.iter().copied().filter(|c| *c != b'-').collect();
        if hex.len() != 32 {
            return Err(());
        }
        let digit = |c: u8| (c as char).to_digit(16).map(|d| d as u8).ok_or(());
        let mut out = [0u8; 16];
        for (i, o) in out.iter_mut().enumerate() {
            *o = digit(hex[2 * i])? << 4 | digit(hex[2 * i + 1])?;
        }
        Ok(Self(out))
    }
}

impl Serialize for Uuid {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        s.collect_str(self)
    }
}

impl<'de> Deserialize<'de> for Uuid {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        String::deserialize(d)?.parse().map_err(|()| D::Error::custom("not an id"))
    }
}
