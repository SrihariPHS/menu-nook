//! `nook <tool> <action> [args…] [--json]`, carried to the running app as `nook://<tool>/<action>?arg=…&arg=…`.

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Command {
    pub tool: String,
    pub action: String,
    pub args: Vec<String>,
    pub json: bool,
}

impl Command {
    pub fn new(tool: &str, action: &str, args: impl IntoIterator<Item = impl Into<String>>) -> Self {
        Self {
            tool: tool.to_lowercase(),
            action: action.into(),
            args: args.into_iter().map(Into::into).collect(),
            json: false,
        }
    }
    pub fn plain(tool: &str, action: &str) -> Self {
        Self::new(tool, action, [""; 0])
    }

    pub fn from_args(argv: &[String]) -> Option<Self> {
        let json = argv.iter().any(|a| a == "--json");
        let mut rest = argv.iter().filter(|a| *a != "--json");
        let tool = rest.next().filter(|t| !t.is_empty())?;
        let action = rest.next().cloned().unwrap_or_default();
        Some(Self { json, ..Self::new(tool, &action, rest.cloned()) })
    }

    pub fn from_url(url: &str) -> Option<Self> {
        Self::from_scheme(url, "nook")
    }
    pub fn from_scheme(url: &str, scheme: &str) -> Option<Self> {
        let rest = url.strip_prefix(scheme)?.strip_prefix("://")?;
        let rest = rest.split('#').next()?;
        let (path, query) = rest.split_once('?').unwrap_or((rest, ""));
        let (host, action) = path.split_once('/').unwrap_or((path, ""));
        if host.is_empty() {
            return None;
        }
        let args = query.split('&').filter_map(|p| p.strip_prefix("arg=")).filter_map(decode).collect::<Vec<_>>();
        Some(Self::new(&decode(host)?, &decode(action)?, args))
    }

    pub fn url(&self) -> String {
        let mut out = format!("nook://{}/{}", self.tool, encode(&self.action));
        for (i, a) in self.args.iter().enumerate() {
            out.push_str(if i == 0 { "?arg=" } else { "&arg=" });
            out.push_str(&encode(a));
        }
        out
    }

    /// Everything after the action, as one line.
    pub fn rest(&self) -> String {
        self.args.join(" ")
    }
    pub fn first(&self) -> Option<&str> {
        self.args.first().map(String::as_str)
    }
}

/// Strict: only unreserved characters pass, so `&`, `=`, `+`, `/` and `:` survive.
pub fn encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || b"-._~".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

pub fn decode(s: &str) -> Option<String> {
    let mut out = Vec::with_capacity(s.len());
    let mut b = s.bytes();
    while let Some(c) = b.next() {
        if c == b'%' {
            let hex = [b.next()?, b.next()?];
            out.push(u8::from_str_radix(std::str::from_utf8(&hex).ok()?, 16).ok()?);
        } else {
            out.push(c);
        }
    }
    String::from_utf8(out).ok()
}
