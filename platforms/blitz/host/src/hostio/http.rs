//! HTTP(S) requests (call kind 1, docs/gpu/DESIGN.md 5.3; blitz-design.md 6.2): one
//! pool job per request with ureq 3 on rustls. The answer:
//!
//!   status   the HTTP status (a 4xx or 5xx is a response too), 0 network error (`text`
//!            the reason: `ConnectionRefused`, `UnknownHostName`, `BodyTooLarge`, ...),
//!            1 timeout, 2 canceled
//!   text     the response headers as `name\tvalue\n` lines, then `boink-url\t` the final URL
//!   body     the response body (gzip decoded)
//!
//! The kind-1 text is `"METHOD URL\nname\tvalue\n..."`. `num` is the timeout in ms (0: none)
//! for the whole exchange. A name that starts with `boink-` is a directive (core `Http`, rule
//! H6), never sent: `boink-max-bytes` bounds the body (default 256 MiB); `boink-redirect`
//! `follow` (the default: at most 20, http(s) only, as fetch: 303 and a POST's 301 or 302
//! become a GET without a body or its `content-*` headers, `authorization` is dropped when
//! the origin changes), `error` (a redirect is the network error `redirect`) or `manual`
//! (the 3xx itself); `boink-file` `ID` or `ID\tSTART\tLEN` makes the picked file, or that part
//! of it, the body (read into memory on the request's thread; status 4 for an unknown file);
//! `boink-init` (the web's own fetch options) is ignored, with one line on standard error
//! per run; `boink-credentials` `include` makes the request send and keep cookies (the run's
//! jar, `jar.rs`, on every hop of a redirect; any other value: none); any other is dropped.
//!
//! **Cancellation.** Each request has its own `Agent` (they share one connector, so the
//! TLS configuration is built once), and a cancel calls `Agent::shutdown`, which shuts the
//! request's socket down: a blocked read returns at once and the server sees the client
//! go (the R6 cancel of a task in a request, the timeout, and the exit all do this).

use super::{Cancel, kind_name, post, status};
use crate::completion::{Queue, Waiter};
use std::fmt::Debug;
use std::sync::{Arc, OnceLock};
use std::time::Duration;
use ureq::unversioned::resolver::DefaultResolver;
use ureq::unversioned::transport::{ConnectionDetails, Connector, DefaultConnector, Transport};

/// The default bound of a response body.
pub const MAX_BODY: u64 = 256 << 20;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Request {
    pub method: String,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
    pub timeout_ms: u64,
    pub max_body: u64,
    pub redirect: Redirect,
    /// `boink-credentials` `include`: the run's cookie jar (`jar.rs`) is sent and kept.
    pub credentials: bool,
    /// `boink-file`: the picked file that is the body (`load_file` reads it).
    pub file: Option<FilePart>,
}

/// `boink-file`: the picked file `id` (`Http.file_body`), or a part of it
/// (`Http.file_part_body`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FilePart {
    pub id: u64,
    /// "" the whole file, else `START\tLEN` (as kind 80).
    pub range: String,
}

/// `boink-redirect`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Redirect {
    #[default]
    Follow,
    Error,
    Manual,
}

/// Fetch's redirect limit.
pub const MAX_REDIRECTS: usize = 20;

static INIT_LOGGED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Parse the kind-1 text.
pub fn parse(text: &str, body: Vec<u8>, timeout_ms: u64) -> Result<Request, &'static str> {
    let mut lines = text.split('\n');
    let first = lines.next().unwrap_or("");
    let Some((method, url)) = first.split_once(' ') else { return Err("BadRequestLine") };
    if method.is_empty() || url.is_empty() {
        return Err("BadRequestLine");
    }
    let mut headers = Vec::new();
    let mut max_body = MAX_BODY;
    let mut redirect = Redirect::Follow;
    let mut credentials = false;
    let mut file = None;
    for l in lines {
        if l.is_empty() {
            continue;
        }
        let Some((n, v)) = l.split_once('\t') else { return Err("BadHeader") };
        match n.strip_prefix("boink-") {
            None => headers.push((n.to_string(), v.to_string())),
            Some("max-bytes") => max_body = v.parse().map_err(|_| "BadHeader")?,
            Some("redirect") => redirect = if v == "error" { Redirect::Error } else if v == "manual" { Redirect::Manual } else { Redirect::Follow },
            Some("credentials") => credentials = v == "include",
            Some("file") => {
                let (id, range) = v.split_once('\t').unwrap_or((v, ""));
                file = Some(FilePart { id: id.parse().map_err(|_| "BadHeader")?, range: range.to_string() });
            }
            Some("init") => {
                if !INIT_LOGGED.swap(true, std::sync::atomic::Ordering::Relaxed) {
                    eprintln!("[host] http: the Http.web options (boink-init) are the web's own; ignored");
                }
            }
            Some(_) => {}
        }
    }
    Ok(Request { method: method.to_string(), url: url.to_string(), headers, body, timeout_ms, max_body, redirect, credentials, file })
}

/// Read the file of `boink-file`, if any, into the body. A part ends at the end of the file,
/// as the web's `slice`; a whole file brings its `content-type`, as on the web.
pub(super) fn load_file(req: &mut Request) -> Result<(), Answer> {
    let Some(file) = &req.file else { return Ok(()) };
    let Some((name, src)) = crate::store::named_source(file.id) else { return Err((status::NOT_FOUND, Vec::new(), Vec::new())) };
    let (st, _, why, data) = crate::store::answer_now(80, &src, &file.range);
    match st {
        status::OK => {}
        status::TOO_LARGE => return Err(network("FileTooLarge")),
        _ => return Err((status::NETWORK, why, Vec::new())),
    }
    if file.range.is_empty() && !req.headers.iter().any(|(n, _)| n.eq_ignore_ascii_case("content-type")) {
        req.headers.push(("content-type".into(), crate::store::mime_of(&name).into()));
    }
    req.body = data;
    Ok(())
}

/// One connector for every request's agent (its rustls configuration is cached).
#[derive(Debug, Clone)]
struct Shared(Arc<DefaultConnector>);

impl Connector for Shared {
    type Out = Box<dyn Transport>;
    fn connect(&self, details: &ConnectionDetails, chained: Option<()>) -> Result<Option<Self::Out>, ureq::Error> {
        self.0.connect(details, chained)
    }
}

static CONNECTOR: OnceLock<Shared> = OnceLock::new();
static TLS: OnceLock<ureq::tls::TlsConfig> = OnceLock::new();

/// An agent whose timeout bounds the whole exchange, or (`head_only`, a transfer) the steps up to
/// the response head: connect, send the request line and headers, receive the head.
pub(super) fn agent(timeout_ms: u64, head_only: bool) -> ureq::Agent {
    let tls = TLS
        .get_or_init(|| ureq::tls::TlsConfig::builder().root_certs(ureq::tls::RootCerts::new_with_certs(&super::tls::ureq_roots())).build())
        .clone();
    let t = if timeout_ms == 0 { None } else { Some(Duration::from_millis(timeout_ms)) };
    let b = ureq::Agent::config_builder().http_status_as_error(false).max_redirects(0).tls_config(tls);
    let b = if head_only { b.timeout_resolve(t).timeout_connect(t).timeout_send_request(t).timeout_recv_response(t) } else { b.timeout_global(t) };
    let cfg = b.build();
    let conn = CONNECTOR.get_or_init(|| Shared(Arc::new(DefaultConnector::new()))).clone();
    ureq::Agent::with_parts(cfg, conn, DefaultResolver::default())
}

/// Start a request; the completion goes to `w`. The handle cancels it.
pub fn submit(w: Waiter, text: &str, body: Vec<u8>, timeout_ms: u64) -> Arc<Cancel> {
    let c = Cancel::new();
    let q = super::queue();
    match parse(text, body, timeout_ms) {
        Err(why) => post(&q, w, status::NETWORK, 0, why, Vec::new()),
        Ok(req) => {
            let cc = c.clone();
            super::submit(move || run(&q, w, req, &cc));
        }
    }
    c
}

/// The result of one exchange: status, headers text, body.
pub type Answer = (u16, Vec<u8>, Vec<u8>);

fn run(q: &Queue, w: Waiter, mut req: Request, c: &Cancel) {
    if c.is_canceled() {
        return post(q, w, status::CANCELED, 0, Vec::new(), Vec::new());
    }
    if let Err((st, text, body)) = load_file(&mut req) {
        return post(q, w, st, 0, text, body);
    }
    let (st, text, body) = exchange(&req, Some(c));
    if c.is_canceled() {
        return post(q, w, status::CANCELED, 0, Vec::new(), Vec::new());
    }
    post(q, w, st, 0, text, body)
}

/// Run one request on this thread (also the net tests' entry).
pub fn exchange(req: &Request, c: Option<&Cancel>) -> Answer {
    let a = agent(req.timeout_ms, false);
    if let Some(c) = c {
        let a2 = a.clone();
        c.on_cancel(move || a2.shutdown());
    }
    let r = send(&a, req);
    if let Some(c) = c {
        c.clear();
    }
    match r {
        Ok(x) => x,
        Err(e) => error_answer(&e),
    }
}

pub(super) fn network(why: &str) -> Answer {
    (status::NETWORK, why.as_bytes().to_vec(), Vec::new())
}

/// The exchange, its redirects followed here (`boink-redirect`; ureq follows none).
fn send(a: &ureq::Agent, req: &Request) -> Result<Answer, ureq::Error> {
    let mut hop = |b: ureq::http::request::Builder, dropped: bool| if dropped || req.body.is_empty() { a.run(b.body(())?) } else { a.run(b.body(req.body.clone())?) };
    let (st, text, mut resp) = match follow(req, &mut hop)? {
        Ok(x) => x,
        Err(answer) => return Ok(answer),
    };
    let body = resp.body_mut().with_config().limit(req.max_body).read_to_vec()?;
    Ok((st, text, body))
}

/// One hop of `follow`: send the request of the builder (method, URL, headers), with the body
/// unless a redirect dropped it (`true`).
pub(super) type Hop<'a> = dyn FnMut(ureq::http::request::Builder, bool) -> Result<ureq::http::Response<ureq::Body>, ureq::Error> + 'a;

/// The hops of a request, its redirects followed by `boink-redirect`: the final response (its
/// status, its header lines with `boink-url`, the response with the body not read yet), or the
/// answer of a redirect that ends the request.
pub(super) fn follow(req: &Request, hop: &mut Hop) -> Result<Result<(u16, Vec<u8>, ureq::http::Response<ureq::Body>), Answer>, ureq::Error> {
    let (mut method, mut url) = (req.method.clone(), req.url.clone());
    // Fetch's rules: `authorization` stays within the origin; a body dropped takes its headers.
    let (mut auth, mut bodyless) = (true, false);
    let mut hops = 0;
    loop {
        let mut b = ureq::http::Request::builder().method(method.as_str()).uri(url.as_str());
        for (n, v) in &req.headers {
            let l = n.to_ascii_lowercase();
            if (auth || l != "authorization") && !(bodyless && l.starts_with("content-")) {
                b = b.header(n.as_str(), v.as_str());
            }
        }
        if req.credentials && !req.headers.iter().any(|(n, _)| n.eq_ignore_ascii_case("cookie")) {
            if let Some(c) = super::jar::header_for(&url) {
                b = b.header("cookie", c);
            }
        }
        let resp = hop(b, bodyless)?;
        let st = resp.status().as_u16();
        if req.credentials {
            super::jar::store(&url, resp.headers().get_all("set-cookie").iter().filter_map(|v| v.to_str().ok()));
        }
        let location = resp.headers().get("location").and_then(|v| v.to_str().ok());
        if let (true, Some(loc)) = (matches!(st, 301 | 302 | 303 | 307 | 308) && req.redirect != Redirect::Manual, location) {
            if req.redirect == Redirect::Error {
                return Ok(Err(network("redirect")));
            }
            if hops == MAX_REDIRECTS {
                return Ok(Err(network("TooManyHttpRedirects")));
            }
            let next = resolve(&url, loc);
            if !(next.starts_with("http://") || next.starts_with("https://")) {
                return Ok(Err(network("RedirectNotHttp")));
            }
            if st == 303 && method != "HEAD" || matches!(st, 301 | 302) && method == "POST" {
                (method, bodyless) = ("GET".into(), true);
            }
            auth &= origin(&next) == origin(&url);
            url = next;
            hops += 1;
            continue;
        }
        let mut text = Vec::new();
        for (n, v) in resp.headers() {
            text.extend_from_slice(n.as_str().as_bytes());
            text.push(b'\t');
            text.extend_from_slice(v.as_bytes());
            text.push(b'\n');
        }
        text.extend_from_slice(format!("boink-url\t{url}\n").as_bytes());
        return Ok(Ok((st, text, resp)));
    }
}

/// The scheme and authority of an absolute URL (`http://a:1`).
fn origin(url: &str) -> &str {
    let start = url.find("://").map_or(0, |i| i + 3);
    &url[..url[start..].find(['/', '?', '#']).map_or(url.len(), |i| start + i)]
}

/// A `Location` value against the URL it answered (RFC 3986 5.2, dot segments kept).
fn resolve(base: &str, loc: &str) -> String {
    if loc.split(['/', '?', '#']).next().is_some_and(|s| s.contains(':')) {
        return loc.to_string();
    }
    if loc.starts_with("//") {
        return format!("{}{loc}", &base[..base.find(':').map_or(0, |i| i + 1)]);
    }
    let o = origin(base);
    if loc.starts_with('/') {
        return format!("{o}{loc}");
    }
    let path = &base[o.len()..base.find(['?', '#']).unwrap_or(base.len())];
    if loc.is_empty() || loc.starts_with('?') {
        return format!("{o}{path}{loc}");
    }
    format!("{o}{}{loc}", path.rfind('/').map_or("/", |i| &path[..i + 1]))
}

pub(super) fn error_answer(e: &ureq::Error) -> Answer {
    let why = match e {
        ureq::Error::Timeout(_) => return (status::TIMEOUT, Vec::new(), Vec::new()),
        ureq::Error::Io(io) => {
            if matches!(io.kind(), std::io::ErrorKind::TimedOut) {
                return (status::TIMEOUT, Vec::new(), Vec::new());
            }
            kind_name(io)
        }
        ureq::Error::HostNotFound => "UnknownHostName".into(),
        ureq::Error::ConnectionFailed => "ConnectionRefused".into(),
        ureq::Error::BodyExceedsLimit(_) => "BodyTooLarge".into(),
        ureq::Error::TooManyRedirects => "TooManyHttpRedirects".into(),
        ureq::Error::BadUri(_) | ureq::Error::Http(_) => "InvalidUrl".into(),
        ureq::Error::Rustls(r) => format!("TlsFailure: {r}"),
        ureq::Error::Tls(m) => format!("TlsFailure: {m}"),
        other => format!("{other}"),
    };
    (status::NETWORK, why.into_bytes(), Vec::new())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_the_kind_1_text() {
        let r = parse("POST http://a/x\nX-A\t1\nboink-max-bytes\t5\n", b"hi".to_vec(), 300).unwrap();
        assert_eq!(r.method, "POST");
        assert_eq!(r.url, "http://a/x");
        assert_eq!(r.headers, vec![("X-A".to_string(), "1".to_string())]);
        assert_eq!(r.max_body, 5);
        assert_eq!(r.timeout_ms, 300);
        assert_eq!(parse("GET", vec![], 0), Err("BadRequestLine"));
        assert_eq!(parse("GET http://a\nnotab", vec![], 0), Err("BadHeader"));
        assert_eq!(parse("GET http://a\n", vec![], 0).unwrap().max_body, MAX_BODY);
        // H6: every `boink-` name is the host's; none is a header.
        let r = parse("GET http://a\nboink-redirect\tmanual\nboink-init\t{}\nboink-credentials\tinclude\nboink-x\ty\nA\tb\tc", vec![], 0).unwrap();
        assert_eq!((r.redirect, r.headers), (Redirect::Manual, vec![("A".to_string(), "b\tc".to_string())]));
        assert_eq!(parse("GET http://a\nboink-redirect\terror", vec![], 0).unwrap().redirect, Redirect::Error);
        let file = |range: &str| Some(FilePart { id: 3, range: range.into() });
        assert_eq!(parse("GET http://a\nboink-file\t3", vec![], 0).unwrap().file, file(""));
        assert_eq!(parse("PUT http://a\nboink-file\t3\t10\t20", vec![], 0).unwrap().file, file("10\t20"));
        assert_eq!(parse("GET http://a\nboink-file\tx", vec![], 0), Err("BadHeader"));
        // `boink-credentials`: only `include` takes the jar.
        assert!(parse("GET http://a\nboink-credentials\tinclude", vec![], 0).unwrap().credentials);
        assert!(!parse("GET http://a\nboink-credentials\tomit", vec![], 0).unwrap().credentials);
        assert!(!parse("GET http://a", vec![], 0).unwrap().credentials);
    }

    #[test]
    fn resolves_a_location() {
        let b = "http://h:1/a/b?q#f";
        assert_eq!(resolve(b, "https://x/y"), "https://x/y");
        assert_eq!(resolve(b, "file:///etc/passwd"), "file:///etc/passwd");
        assert_eq!(resolve(b, "//x/y"), "http://x/y");
        assert_eq!(resolve(b, "/y?z"), "http://h:1/y?z");
        assert_eq!(resolve(b, "c"), "http://h:1/a/c");
        assert_eq!(resolve(b, "?r"), "http://h:1/a/b?r");
        assert_eq!(resolve("http://h", "c"), "http://h/c");
        assert_eq!((origin(b), origin("https://x")), ("http://h:1", "https://x"));
    }
}

#[cfg(test)]
mod file_tests {
    use super::*;

    fn request(value: &str, more: &str) -> Request {
        parse(&format!("PUT http://a\nboink-file\t{value}{more}"), Vec::new(), 0).unwrap()
    }

    #[test]
    fn a_picked_file_or_a_part_of_it_is_the_body() {
        let dir = std::env::var("TMPDIR").unwrap_or_else(|_| ".".into());
        let path = format!("{dir}/boink-upload-test-{}.txt", std::process::id());
        std::fs::write(&path, "0123456789").unwrap();
        let id = crate::store::add_path(&path).unwrap().split('\t').next().unwrap().to_string();
        let body = |value: &str, more: &str| {
            let mut req = request(value, more);
            load_file(&mut req).unwrap();
            (String::from_utf8(req.body).unwrap(), req.headers)
        };
        let header = |v: &str| vec![("content-type".to_string(), v.to_string())];
        assert_eq!(body(&id, ""), ("0123456789".to_string(), header("text/plain")));
        assert_eq!(body(&id, "\ncontent-type\ta/b").1, header("a/b"));
        assert_eq!(body(&format!("{id}\t2\t3"), ""), ("234".to_string(), vec![]));
        assert_eq!(body(&format!("{id}\t8\t100"), "").0, "89");
        assert_eq!(load_file(&mut request("4000000", "")).unwrap_err().0, status::NOT_FOUND);
        assert_eq!(load_file(&mut request(&format!("{id}\tx\t1"), "")).unwrap_err().0, status::NETWORK);
        let _ = std::fs::remove_file(&path);
    }
}
