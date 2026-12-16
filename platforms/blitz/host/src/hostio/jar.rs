//! The cookie jar of `credentials(Include)` (F12; docs/gpu/DESIGN.md 5.3, rule H6
//! `boink-credentials`): `Set-Cookie` of a response is kept and sent back by the RFC 6265
//! rules, in memory for the run. The DVUI host has the same rules in `jar.zig`, and both run
//! the case table `tests/dvui/net/cookie_cases.txt`.
//!
//! - A cookie is **host-only** (no `Domain`) or a **domain cookie**. A `Domain` is accepted only
//!   when the request host is that domain or a subdomain of it, and the domain is not
//!   single-label (`com`, `localhost`), not an IP address and not a public suffix (`co.uk`,
//!   `github.io`; `hostlib/psl.zig`, called through the C ABI); otherwise the whole cookie is
//!   refused. A public suffix that is the request host itself gives a host-only cookie, as in
//!   browsers.
//! - `Path` (the default path is the request path up to its last `/`) matches on a `/`
//!   boundary. `Secure` cookies are neither stored from nor sent over plain `http`.
//! - `Max-Age` wins over `Expires`; a cookie that is expired when it arrives deletes the cookie
//!   of its name, domain and path. `HttpOnly` and `SameSite` are ignored: app code never reads
//!   cookies, and a native app has no site to be same-site with.
//! - At most `MAX_COOKIES`; the oldest go first. Cookies are sent longest path first, then
//!   oldest first.

use std::sync::Mutex;

/// The most cookies kept; a new one over this evicts the oldest.
const MAX_COOKIES: usize = 512;

#[derive(Debug, Clone, PartialEq, Eq)]
struct Cookie {
    name: String,
    value: String,
    /// The host (host-only) or the `Domain` attribute, lowercase.
    domain: String,
    host_only: bool,
    path: String,
    secure: bool,
    /// Unix seconds; `None` lasts for the run.
    expires: Option<i64>,
}

#[derive(Debug, Default)]
pub struct Jar {
    /// Oldest first.
    cookies: Vec<Cookie>,
}

/// The parts of an absolute URL that cookies look at.
struct Target<'a> {
    https: bool,
    host: String,
    path: &'a str,
}

impl<'a> Target<'a> {
    #[inline(never)]
    fn parse(url: &'a str) -> Option<Target<'a>> {
        let (scheme, rest) = url.split_once("://")?;
        let https = scheme.eq_ignore_ascii_case("https");
        if !https && !scheme.eq_ignore_ascii_case("http") {
            return None;
        }
        let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
        let (auth, tail) = rest.split_at(end);
        let hostport = auth.rsplit('@').next().unwrap_or(auth);
        let host = if let Some(v6) = hostport.strip_prefix('[') { v6.split(']').next()? } else { hostport.split(':').next()? };
        if host.is_empty() {
            return None;
        }
        let path = tail.split(['?', '#']).next().unwrap_or("");
        Some(Target { https, host: host.to_ascii_lowercase(), path: if path.is_empty() { "/" } else { path } })
    }
}

unsafe extern "C" {
    /// `hostlib/psl.zig`, in the engine library: the length in bytes of the public suffix at
    /// the end of a lowercase ASCII host.
    fn boink_psl_suffix_len(host: *const u8, len: usize) -> usize;
}

/// Whether `host` is a public suffix itself (`co.uk`, `github.io`), by the Public Suffix List.
fn is_public_suffix(host: &str) -> bool {
    // SAFETY: the pointer and length are those of a live `str`; the function only reads them.
    !host.is_empty() && unsafe { boink_psl_suffix_len(host.as_ptr(), host.len()) } == host.len()
}

fn is_ip(host: &str) -> bool {
    host.contains(':') || (host.contains('.') && host.split('.').all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit())))
}

fn domain_matches(host: &str, domain: &str) -> bool {
    host == domain || (!is_ip(host) && host.len() > domain.len() && host.ends_with(domain) && host.as_bytes()[host.len() - domain.len() - 1] == b'.')
}

fn path_matches(request: &str, cookie: &str) -> bool {
    request == cookie || (request.starts_with(cookie) && (cookie.ends_with('/') || request.as_bytes()[cookie.len()] == b'/'))
}

/// The default path of a cookie: the request path up to, not including, its last `/`.
fn default_path(path: &str) -> &str {
    match path.rfind('/') {
        Some(i) if i > 0 => &path[..i],
        _ => "/",
    }
}

/// Days from 1970-01-01 of a civil date (proleptic Gregorian).
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
    era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468
}

/// An `Expires` date (`Sun, 06 Nov 1994 08:49:37 GMT`, and the `06-Nov-94` and asctime forms,
/// RFC 6265 5.1.1 without its error cases) as Unix seconds.
#[inline(never)]
fn parse_date(s: &str) -> Option<i64> {
    let (mut time, mut day, mut month, mut year) = (None, None, None, None);
    for tok in s.split(|c: char| !(c.is_ascii_alphanumeric() || c == ':')).filter(|t| !t.is_empty()) {
        if time.is_none() && tok.contains(':') {
            let mut p = tok.split(':').map(|x| x.parse::<i64>().ok());
            if let (Some(Some(h)), Some(Some(m)), Some(Some(s))) = (p.next(), p.next(), p.next()) {
                time = Some(h * 3600 + m * 60 + s);
            }
        } else if day.is_none() && tok.len() <= 2 && tok.bytes().all(|b| b.is_ascii_digit()) {
            day = tok.parse::<i64>().ok();
        } else if month.is_none() && tok.len() >= 3 && tok.is_char_boundary(3) && tok.as_bytes()[..3].iter().all(u8::is_ascii_alphabetic) {
            const M: [&str; 12] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
            month = M.iter().position(|m| tok[..3].eq_ignore_ascii_case(m)).map(|i| i as i64 + 1);
        } else if year.is_none() && tok.len() >= 2 && tok.len() <= 4 && tok.bytes().all(|b| b.is_ascii_digit()) {
            year = tok.parse::<i64>().ok().map(|y| if tok.len() <= 2 { if y >= 70 { 1900 + y } else { 2000 + y } } else { y });
        }
    }
    let (time, day, month, year) = (time?, day?, month?, year?);
    if !(1..=31).contains(&day) || year < 1601 {
        return None;
    }
    Some(days_from_civil(year, month, day) * 86400 + time)
}

impl Jar {
    pub const fn new() -> Jar {
        Jar { cookies: Vec::new() }
    }

    pub fn clear(&mut self) {
        self.cookies.clear();
    }

    /// Keep the cookie of one `Set-Cookie` value, received for `url` at Unix time `now` (or
    /// refuse it, or delete the cookie it expires).
    #[inline(never)]
    pub fn set(&mut self, url: &str, set_cookie: &str, now: i64) {
        let Some(t) = Target::parse(url) else { return };
        let mut parts = set_cookie.split(';');
        let Some((name, value)) = parts.next().and_then(|nv| nv.split_once('=')) else { return };
        let (name, value) = (name.trim(), value.trim());
        if name.is_empty() {
            return;
        }
        let (mut domain, mut path, mut secure) = (None, None, false);
        let (mut max_age, mut expires) = (None, None);
        for attr in parts {
            let (k, v) = attr.split_once('=').map_or((attr, ""), |(k, v)| (k, v));
            let v = v.trim();
            match k.trim().to_ascii_lowercase().as_str() {
                "domain" => domain = Some(v.trim_start_matches('.').to_ascii_lowercase()).filter(|d| !d.is_empty()),
                "path" => path = Some(v).filter(|p| p.starts_with('/')),
                "secure" => secure = true,
                "max-age" => max_age = v.parse::<i64>().ok(),
                "expires" => expires = parse_date(v),
                _ => {}
            }
        }
        let (cdomain, host_only) = match domain {
            Some(d) => {
                if !d.contains('.') || is_ip(&d) {
                    return;
                }
                if is_public_suffix(&d) {
                    // A public suffix is no cookie domain: only the host that is that suffix
                    // may set it, and then for itself alone (as browsers do).
                    if d != t.host {
                        return;
                    }
                    (d, true)
                } else if domain_matches(&t.host, &d) {
                    (d, false)
                } else {
                    return;
                }
            }
            None => (t.host.clone(), true),
        };
        if secure && !t.https {
            return;
        }
        let expires = match max_age {
            Some(n) => Some(if n <= 0 { i64::MIN } else { now.saturating_add(n) }),
            None => expires,
        };
        let cpath = path.unwrap_or_else(|| default_path(t.path)).to_string();
        let same = |c: &Cookie| c.name == name && c.domain == cdomain && c.host_only == host_only && c.path == cpath;
        let at = self.cookies.iter().position(same);
        if expires.is_some_and(|e| e <= now) {
            if let Some(i) = at {
                self.cookies.remove(i);
            }
            return;
        }
        let c = Cookie { name: name.to_string(), value: value.to_string(), domain: cdomain, host_only, path: cpath, secure, expires };
        match at {
            Some(i) => self.cookies[i] = c,
            None => {
                if self.cookies.len() == MAX_COOKIES {
                    self.cookies.remove(0);
                }
                self.cookies.push(c);
            }
        }
    }

    /// The `Cookie` header value for a request to `url` at `now`, if any cookie applies.
    #[inline(never)]
    pub fn header(&mut self, url: &str, now: i64) -> Option<String> {
        let t = Target::parse(url)?;
        self.cookies.retain(|c| c.expires.is_none_or(|e| e > now));
        let mut hits: Vec<&Cookie> = self
            .cookies
            .iter()
            .filter(|c| (if c.host_only { t.host == c.domain } else { domain_matches(&t.host, &c.domain) }) && path_matches(t.path, &c.path) && (t.https || !c.secure))
            .collect();
        if hits.is_empty() {
            return None;
        }
        // Longest path first, oldest first among equals (a stable insertion sort: few cookies).
        for k in 1..hits.len() {
            let mut m = k;
            while m > 0 && hits[m - 1].path.len() < hits[m].path.len() {
                hits.swap(m - 1, m);
                m -= 1;
            }
        }
        let mut out = String::new();
        for (n, c) in hits.iter().enumerate() {
            if n != 0 {
                out.push_str("; ");
            }
            out.push_str(&c.name);
            out.push('=');
            out.push_str(&c.value);
        }
        Some(out)
    }
}

/// The jar of the run, shared by every request that says `credentials(Include)`.
static JAR: Mutex<Jar> = Mutex::new(Jar::new());

pub fn now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64)
}

/// Empty the run's jar (the wire tests share one process).
#[cfg(test)]
pub fn reset() {
    JAR.lock().unwrap_or_else(|e| e.into_inner()).clear();
}

/// The `Cookie` header value of the run's jar for `url`.
#[inline(never)]
pub fn header_for(url: &str) -> Option<String> {
    JAR.lock().unwrap_or_else(|e| e.into_inner()).header(url, now())
}

/// Keep the `Set-Cookie` values of a response to `url` in the run's jar.
#[inline(never)]
pub fn store<'a>(url: &str, set_cookies: impl Iterator<Item = &'a str>) {
    let mut j = JAR.lock().unwrap_or_else(|e| e.into_inner());
    let now = now();
    for sc in set_cookies {
        j.set(url, sc, now);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The case table shared with the DVUI host (`tests/dvui/net/cookie_cases.txt`): `reset`,
    /// `time SECS`, `set URL | SET-COOKIE`, `get URL => COOKIE-HEADER` (`-`: none).
    #[test]
    fn the_shared_case_table() {
        let table = include_str!("../../../../../tests/dvui/net/cookie_cases.txt");
        let (mut jar, mut now, mut checks) = (Jar::new(), 0, 0);
        for (n, line) in table.lines().enumerate().map(|(i, l)| (i + 1, l.trim())) {
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let (cmd, rest) = line.split_once(' ').unwrap_or((line, ""));
            match cmd {
                "reset" => jar.clear(),
                "time" => now = rest.parse().unwrap(),
                "set" => {
                    let (url, sc) = rest.split_once(" | ").unwrap();
                    jar.set(url.trim(), sc.trim(), now);
                }
                "get" => {
                    let (url, want) = rest.split_once(" => ").unwrap();
                    let want = if want.trim() == "-" { None } else { Some(want.trim().to_string()) };
                    assert_eq!(jar.header(url.trim(), now), want, "cookie_cases.txt line {n}: {line}");
                    checks += 1;
                }
                _ => panic!("cookie_cases.txt line {n}: {line}"),
            }
        }
        assert!(checks >= 30, "{checks} checks");
    }

    #[test]
    fn dates_and_paths() {
        assert_eq!(parse_date("Sun, 06 Nov 1994 08:49:37 GMT"), Some(784111777));
        assert_eq!(parse_date("Sunday, 06-Nov-94 08:49:37 GMT"), Some(784111777));
        assert_eq!(parse_date("Sun Nov  6 08:49:37 1994"), Some(784111777));
        assert_eq!(parse_date("soon"), None);
        assert_eq!((default_path("/a/b"), default_path("/a"), default_path("/")), ("/a", "/", "/"));
        assert!(is_ip("10.0.0.1") && is_ip("::1") && !is_ip("a.test") && !is_ip("1.test"));
    }
}
