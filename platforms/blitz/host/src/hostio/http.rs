//! HTTP(S) requests (call kind 1, docs/gpu/DESIGN.md 5.3; blitz-design.md 6.2): one
//! pool job per request with ureq 3 on rustls. The answer:
//!
//!   status   the HTTP status (a 4xx or 5xx is a response too), 0 network error (`text`
//!            the reason: `ConnectionRefused`, `UnknownHostName`, `BodyTooLarge`, ...),
//!            1 timeout, 2 canceled
//!   text     the response headers as `name\tvalue\n` lines
//!   body     the response body (gzip decoded)
//!
//! The kind-1 text is `"METHOD URL\nname\tvalue\n..."`; the pseudo header `boink-max-bytes`
//! (`Io.Request.max_bytes`) bounds the body (default 256 MiB) and is not sent. `num` is
//! the timeout in ms (0: none) for the whole exchange. Redirects are followed (3).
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
}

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
    for l in lines {
        if l.is_empty() {
            continue;
        }
        let Some((n, v)) = l.split_once('\t') else { return Err("BadHeader") };
        if n == "boink-max-bytes" {
            max_body = v.parse().map_err(|_| "BadHeader")?;
            continue;
        }
        headers.push((n.to_string(), v.to_string()));
    }
    Ok(Request { method: method.to_string(), url: url.to_string(), headers, body, timeout_ms, max_body })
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

fn agent(timeout_ms: u64) -> ureq::Agent {
    let tls = TLS
        .get_or_init(|| ureq::tls::TlsConfig::builder().root_certs(ureq::tls::RootCerts::new_with_certs(&super::tls::ureq_roots())).build())
        .clone();
    let cfg = ureq::Agent::config_builder()
        .http_status_as_error(false)
        .max_redirects(3)
        .timeout_global(if timeout_ms == 0 { None } else { Some(Duration::from_millis(timeout_ms)) })
        .tls_config(tls)
        .build();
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

fn run(q: &Queue, w: Waiter, req: Request, c: &Cancel) {
    if c.is_canceled() {
        return post(q, w, status::CANCELED, 0, Vec::new(), Vec::new());
    }
    let (st, text, body) = exchange(&req, Some(c));
    if c.is_canceled() {
        return post(q, w, status::CANCELED, 0, Vec::new(), Vec::new());
    }
    post(q, w, st, 0, text, body)
}

/// Run one request on this thread (also the net tests' entry).
pub fn exchange(req: &Request, c: Option<&Cancel>) -> Answer {
    let a = agent(req.timeout_ms);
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

fn send(a: &ureq::Agent, req: &Request) -> Result<Answer, ureq::Error> {
    let mut b = ureq::http::Request::builder().method(req.method.as_str()).uri(req.url.as_str());
    for (n, v) in &req.headers {
        b = b.header(n.as_str(), v.as_str());
    }
    let mut resp = if req.body.is_empty() { a.run(b.body(())?)? } else { a.run(b.body(req.body.clone())?)? };
    let st = resp.status().as_u16();
    let mut text = Vec::new();
    for (n, v) in resp.headers() {
        text.extend_from_slice(n.as_str().as_bytes());
        text.push(b'\t');
        text.extend_from_slice(v.as_bytes());
        text.push(b'\n');
    }
    let body = resp.body_mut().with_config().limit(req.max_body).read_to_vec()?;
    Ok((st, text, body))
}

fn error_answer(e: &ureq::Error) -> Answer {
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
    }
}
