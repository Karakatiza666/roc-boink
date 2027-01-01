//! The wire tests of the HTTP and WebSocket clients (milestone M4; the port of
//! tests/dvui/net/net_test.zig) against the local servers of tests/dvui/net/servers.py,
//! plain and TLS. `tests/blitz/net/run.sh` starts the servers and runs these with
//! `NET_HTTP`, `NET_HTTPS`, `NET_WS`, `NET_WSS` (ports), `BOINK_CA_FILE` and
//! `BOINK_WS_KEEPALIVE_MS=300`; without `NET_HTTP` each test returns at once (a plain
//! `cargo test` has no servers). One thread (`--test-threads=1`): the tests share the
//! IO layer's completion queue.

use super::{http, status, stream, ws};
use crate::completion::{Completion, Queue, Waiter, Waker};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

struct Ports {
    http: String,
    https: String,
    ws: String,
    wss: String,
}

fn ports() -> Option<Ports> {
    let p = |n: &str| std::env::var(n).ok();
    Some(Ports { http: p("NET_HTTP")?, https: p("NET_HTTPS")?, ws: p("NET_WS")?, wss: p("NET_WSS")? })
}

static QUEUE: OnceLock<Queue> = OnceLock::new();
static STASH: Mutex<Vec<Completion>> = Mutex::new(Vec::new());
static NEXT: AtomicU64 = AtomicU64::new(1);

fn queue() -> &'static Queue {
    QUEUE.get_or_init(|| {
        let q = Queue::new(Waker::headless());
        super::start(q.clone(), false);
        q
    })
}

fn waiter() -> Waiter {
    queue();
    Waiter { task: NEXT.fetch_add(1, Ordering::Relaxed), seq: 1 }
}

/// The completion for `w` (others are kept for their own waits), at most `ms`.
fn wait(w: Waiter, ms: u64) -> Option<Completion> {
    let until = Instant::now() + Duration::from_millis(ms);
    loop {
        {
            let mut st = STASH.lock().unwrap();
            st.extend(queue().drain());
            if let Some(k) = st.iter().position(|c| c.task == w.task && c.seq == w.seq) {
                return Some(st.remove(k));
            }
        }
        let left = until.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return None;
        }
        queue().wait(left.as_nanos().min(50_000_000) as u64);
    }
}

fn req(method: &str, url: String, headers: &[(&str, &str)], body: &[u8], timeout_ms: u64) -> http::Request {
    http::Request {
        method: method.into(),
        url,
        headers: headers.iter().map(|(n, v)| (n.to_string(), v.to_string())).collect(),
        body: body.to_vec(),
        timeout_ms,
        max_body: http::MAX_BODY,
        redirect: http::Redirect::Follow,
        credentials: false,
        file: None,
    }
}

fn body_of(n: usize) -> Vec<u8> {
    (0..n).map(|i| ((i * 7 + 3) % 251) as u8).collect()
}

fn aborted(p: &Ports) -> u64 {
    let (st, _, b) = http::exchange(&req("GET", format!("http://127.0.0.1:{}/stats", p.http), &[], b"", 5000), None);
    assert_eq!(st, 200);
    String::from_utf8_lossy(&b).split('=').nth(1).unwrap_or("0").trim().parse().unwrap()
}

#[test]
fn net_http_methods_bodies_gzip_redirect() {
    let Some(p) = ports() else { return };
    let u = |path: &str| format!("http://127.0.0.1:{}{path}", p.http);
    let (st, text, body) = http::exchange(&req("POST", u("/echo"), &[("X-Test", "abc"), ("Content-Type", "text/plain")], b"payload!", 5000), None);
    assert_eq!(st, 200);
    assert_eq!(body, b"POST\nabc\ntext/plain\npayload!");
    assert!(String::from_utf8_lossy(&text).contains("x-reply\tyes"), "{}", String::from_utf8_lossy(&text));
    let (st, _, body) = http::exchange(&req("GET", u("/status?code=503"), &[], b"", 5000), None);
    assert_eq!((st, body.as_slice()), (503, b"status body".as_slice()));
    let (st, _, body) = http::exchange(&req("GET", u("/big?n=5000000"), &[], b"", 20000), None);
    assert_eq!(st, 200);
    assert!(body == body_of(5_000_000), "big body differs ({} bytes)", body.len());
    let (st, _, body) = http::exchange(&req("GET", u("/chunked?n=300000&chunks=13"), &[], b"", 20000), None);
    assert_eq!(st, 200);
    assert!(body == body_of(300_000), "chunked body differs ({} bytes)", body.len());
    let (st, _, body) = http::exchange(&req("GET", u("/gzip"), &[], b"", 5000), None);
    assert_eq!(st, 200);
    assert_eq!(body, b"hello gzip ".repeat(1000));
    let (st, _, body) = http::exchange(&req("GET", u("/redirect"), &[], b"", 5000), None);
    assert_eq!(st, 200);
    assert!(body.starts_with(b"GET\n"), "{}", String::from_utf8_lossy(&body));
    let (st, _, body) = http::exchange(&req("PUT", u("/echo"), &[], b"x", 5000), None);
    assert_eq!((st, body.as_slice()), (200, b"PUT\n\n\nx".as_slice()));
    let mut small = req("GET", u("/big?n=1000"), &[], b"", 5000);
    small.max_body = 999;
    let (st, text, _) = http::exchange(&small, None);
    assert_eq!((st, text.as_slice()), (status::NETWORK, b"BodyTooLarge".as_slice()));
}

/// F3: the `boink-*` directives (rule H6) and the redirect modes, from the kind-1 text.
#[test]
fn net_http_directives_redirects() {
    let Some(p) = ports() else { return };
    let base = format!("http://127.0.0.1:{}", p.http);
    let x = |text: String, body: &[u8]| {
        let (st, text, body) = http::exchange(&http::parse(&text, body.to_vec(), 5000).unwrap(), None);
        (st, String::from_utf8_lossy(&text).into_owned(), String::from_utf8_lossy(&body).into_owned())
    };
    // No directive reaches the server, known or not.
    let (st, _, body) = x(format!("POST {base}/headers\nX-A\t1\nboink-init\t{{}}\nboink-credentials\tinclude\nboink-redirect\tfollow\nboink-max-bytes\t999\nboink-zz\t1"), b"b");
    assert!(st == 200 && body.starts_with("POST\n") && body.contains("x-a") && !body.contains("boink"), "H6: {body}");
    // Follow: 20 redirects, and the final URL.
    let (st, text, body) = x(format!("GET {base}/hops?n=20"), b"");
    assert_eq!((st, body.as_str()), (200, "hops done"), "{text}");
    assert!(text.ends_with(&format!("boink-url\t{base}/hops?n=0\n")), "final URL: {text}");
    let (st, text, _) = x(format!("GET {base}/hops?n=21"), b"");
    assert_eq!((st, text.as_str()), (status::NETWORK, "TooManyHttpRedirects"), "21 redirects");
    // Error: a redirect is a network error. Manual: the 3xx itself.
    let (st, text, _) = x(format!("GET {base}/hops?n=1\nboink-redirect\terror"), b"");
    assert_eq!((st, text.as_str()), (status::NETWORK, "redirect"), "redirect error");
    let (st, text, _) = x(format!("GET {base}/hops?n=1\nboink-redirect\tmanual"), b"");
    assert!(st == 302 && text.contains("location\thops?n=0\n") && text.ends_with(&format!("boink-url\t{base}/hops?n=1\n")), "manual: {st} {text}");
    // http(s) only.
    let (st, text, _) = x(format!("GET {base}/to?loc=file:///etc/hostname"), b"");
    assert_eq!((st, text.as_str()), (status::NETWORK, "RedirectNotHttp"));
    // 307 keeps the method and the body; 303 is a GET without one.
    let (st, _, body) = x(format!("POST {base}/to?code=307&loc=/headers"), b"kept");
    assert!(st == 200 && body.starts_with("POST\n") && body.ends_with("\nkept"), "307: {body}");
    let (st, _, body) = x(format!("POST {base}/to?code=303&loc=/headers"), b"gone");
    assert!(st == 200 && body.starts_with("GET\n") && !body.contains("gone"), "303: {body}");
}

/// F12: `boink-credentials` and the jar, on the wire (the rules themselves are the case table of
/// `jar.rs`). `/setcookie` sends the `c` values as `Set-Cookie`, `/cookies` echoes the `Cookie`
/// header.
#[test]
fn net_http_cookies() {
    let Some(p) = ports() else { return };
    super::jar::reset();
    let enc = |s: &str| s.bytes().map(|b| if b.is_ascii_alphanumeric() { (b as char).to_string() } else { format!("%{b:02X}") }).collect::<String>();
    let plain = format!("http://127.0.0.1:{}", p.http);
    let tls = format!("https://127.0.0.1:{}", p.https);
    // The `/cookies` echo of a request with `how` (`boink-credentials` line, or none).
    let cookies = |base: &str, how: &str| {
        let (st, _, body) = http::exchange(&http::parse(&format!("GET {base}/cookies\n{how}"), Vec::new(), 5000).unwrap(), None);
        assert_eq!(st, 200);
        String::from_utf8_lossy(&body).into_owned()
    };
    let set = |base: &str, how: &str, c: &[&str], to: &str| {
        let q: String = c.iter().map(|c| format!("c={}&", enc(c))).collect();
        let (st, _, body) = http::exchange(&http::parse(&format!("GET {base}/setcookie?{q}to={}\n{how}", enc(to)), Vec::new(), 5000).unwrap(), None);
        assert_eq!(st, 200);
        String::from_utf8_lossy(&body).into_owned()
    };
    let (inc, omit) = ("boink-credentials\tinclude", "boink-credentials\tomit");
    // A response read without `Include` keeps nothing.
    set(&plain, "", &["ghost=1"], "/cookies");
    set(&plain, omit, &["ghost=1"], "/cookies");
    assert_eq!(cookies(&plain, inc), "cookie: ", "the jar is empty");
    // The server sets a cookie: Include sends it back, Omit and SameOrigin (the default) do not.
    assert_eq!(set(&plain, inc, &["sid=abc"], "/cookies"), "cookie: sid=abc", "kept from the 302 and sent on its next hop");
    assert_eq!(cookies(&plain, inc), "cookie: sid=abc");
    assert_eq!(cookies(&plain, omit), "cookie: ", "Omit");
    assert_eq!(cookies(&plain, ""), "cookie: ", "SameOrigin");
    // An expired cookie is not sent; a Domain that is an IP or does not match is refused; a Path is matched (`q` is for a deeper path).
    set(&plain, inc, &["old=1; Expires=Wed, 01 Jan 2020 00:00:00 GMT", "ip=1; Domain=127.0.0.1", "other=1; Domain=other.test", "p=1; Path=/cookies", "q=1; Path=/cookies/x"], "/echo");
    assert_eq!(cookies(&plain, inc), "cookie: p=1; sid=abc");
    // Secure: set and sent over https only.
    set(&tls, inc, &["sec=1; Secure"], "/cookies");
    assert_eq!(cookies(&tls, inc), "cookie: p=1; sid=abc; sec=1");
    assert_eq!(cookies(&plain, inc), "cookie: p=1; sid=abc", "a Secure cookie is not sent over http");
    // Max-Age=0 deletes.
    set(&plain, inc, &["sid=; Max-Age=0", "p=; Max-Age=0; Path=/cookies"], "/cookies");
    assert_eq!(cookies(&plain, inc), "cookie: ", "deleted");
    assert_eq!(cookies(&tls, inc), "cookie: sec=1");
    // A transfer (`Http.open!`) shares the jar.
    let ev = events(stream::open(&format!("GET {tls}/cookies\n{inc}"), Vec::new(), 5000).unwrap());
    let body: Vec<u8> = ev.iter().filter(|e| e.1 == stream::CHUNK).flat_map(|e| e.3.clone()).collect();
    assert_eq!(String::from_utf8_lossy(&body), "cookie: sec=1", "a transfer");
    super::jar::reset();
}

/// The events of a transfer up to its end or failure (at most 10 s; polled: no scheduler here).
fn events(id: u64) -> Vec<stream::Event> {
    let until = Instant::now() + Duration::from_secs(10);
    let mut out = Vec::new();
    while Instant::now() < until {
        match stream::next(id) {
            Ok(Some(e)) => {
                let last = e.0 != status::OK || e.1 == stream::END;
                out.push(e);
                if last {
                    return out;
                }
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(2)),
            Err(()) => panic!("transfer {id} is gone"),
        }
    }
    panic!("transfer {id}: no end within 10 s ({} events)", out.len())
}

/// F10: the transfers of `Http.open!` (hostio::stream): a chunked response read as chunk events
/// (the whole body, the head first, the end last); an upload's `Sent` events up to its size,
/// all before the head; a `body_stream` sent chunked; `boink-max-bytes` counted while reading;
/// a cancel ends the reads and the server sees the client go.
#[test]
fn net_http_transfers() {
    let Some(p) = ports() else { return };
    queue();
    let base = format!("http://127.0.0.1:{}", p.http);
    let body = |ev: &[stream::Event]| ev.iter().filter(|e| e.1 == stream::CHUNK).flat_map(|e| e.3.clone()).collect::<Vec<u8>>();
    let ev = events(stream::open(&format!("GET {base}/chunked?n=300000&chunks=13"), Vec::new(), 5000).unwrap());
    assert!(ev[0].1 == stream::HEAD && ev[0].2.starts_with(b"200\n"), "head first: {:?}", String::from_utf8_lossy(&ev[0].2));
    assert!(String::from_utf8_lossy(&ev[0].2).contains(&format!("boink-url\t{base}/chunked")));
    assert_eq!(ev.last().unwrap().1, stream::END, "the end last");
    let chunks = ev.iter().filter(|e| e.1 == stream::CHUNK).count();
    assert!(chunks >= 2, "a chunked body comes as more than one chunk ({chunks})");
    assert!(body(&ev) == body_of(300_000), "the chunks are the body ({} bytes)", body(&ev).len());
    // An upload: `Sent` up to the whole body, then the head, then the echo.
    let up = body_of(300_000);
    let ev = events(stream::open(&format!("POST {base}/echo\nContent-Type\ttext/plain"), up.clone(), 5000).unwrap());
    let sent: Vec<String> = ev.iter().filter(|e| e.1 == stream::SENT).map(|e| String::from_utf8_lossy(&e.2).into_owned()).collect();
    let head_at = ev.iter().position(|e| e.1 == stream::HEAD).expect("a head");
    assert!(!sent.is_empty() && sent.last().unwrap() == "300000\t300000", "upload progress: {sent:?}");
    assert!(ev[..head_at].iter().all(|e| e.1 == stream::SENT), "every Sent before the head");
    assert!(body(&ev).ends_with(&up) && body(&ev).starts_with(b"POST\n\ntext/plain\n"), "the echo");
    // A request stream: two chunks, then the end of the body.
    let id = stream::open(&format!("POST {base}/echo\nContent-Type\ttext/plain\nboink-stream\t1"), Vec::new(), 5000).unwrap();
    stream::write(id, Some(b"ab".to_vec())).unwrap();
    stream::write(id, Some(b"cd".to_vec())).unwrap();
    stream::write(id, None).unwrap();
    let ev = events(id);
    assert_eq!(String::from_utf8_lossy(&body(&ev)), "POST\n\ntext/plain\nabcd", "the request stream");
    assert!(ev.iter().any(|e| e.1 == stream::SENT && e.2 == b"4\t"), "a stream's Sent has no total");
    assert_eq!(stream::write(id, Some(b"x".to_vec())), Err("the body has ended"));
    let plain = stream::open(&format!("GET {base}/status?code=204"), Vec::new(), 5000).unwrap();
    assert_eq!(stream::write(plain, None), Err("not a body_stream transfer"));
    stream::remove(plain);
    // The body bound, counted while reading.
    let ev = events(stream::open(&format!("GET {base}/big?n=1000\nboink-max-bytes\t999"), Vec::new(), 5000).unwrap());
    assert_eq!((ev.last().unwrap().0, ev.last().unwrap().2.as_slice()), (status::NETWORK, b"BodyTooLarge".as_slice()));
    // A cancel before the head: the reads give the end, the server sees the client go.
    let a0 = aborted(&p);
    let id = stream::open(&format!("GET {base}/slow?ms=5000"), Vec::new(), 0).unwrap();
    std::thread::sleep(Duration::from_millis(200));
    stream::cancel(id);
    assert_eq!(stream::next(id), Ok(Some((status::OK, stream::END, Vec::new(), Vec::new()))));
    let until = Instant::now() + Duration::from_secs(3);
    while aborted(&p) < a0 + 1 && Instant::now() < until {
        std::thread::sleep(Duration::from_millis(50));
    }
    assert_eq!(aborted(&p), a0 + 1, "the server did not see the canceled transfer go");
    stream::remove(id);
    assert_eq!(stream::next(id), Err(()));
    // The timeout bounds the head only.
    let ev = events(stream::open(&format!("GET {base}/slow?ms=3000"), Vec::new(), 300).unwrap());
    assert_eq!(ev.last().unwrap().0, status::TIMEOUT);
}

#[test]
fn net_https_five_requests_at_once() {
    let Some(p) = ports() else { return };
    let t0 = Instant::now();
    let ws: Vec<Waiter> = (0..5)
        .map(|_| {
            let w = waiter();
            http::submit(w, &format!("GET https://127.0.0.1:{}/slow?ms=400\n", p.https), Vec::new(), 10_000);
            w
        })
        .collect();
    for w in ws {
        let c = wait(w, 10_000).expect("no completion");
        assert_eq!(c.status, 200, "{}", String::from_utf8_lossy(&c.text));
        assert_eq!(c.body, b"slow 400");
    }
    let ms = t0.elapsed().as_millis();
    assert!(ms < 1500, "5 x 400 ms at once took {ms} ms");
}

#[test]
fn net_http_cancel_timeout_network_error() {
    let Some(p) = ports() else { return };
    // A cancel in flight: the request's socket is shut down, the server sees it go.
    let a0 = aborted(&p);
    let w = waiter();
    let c = http::submit(w, &format!("GET http://127.0.0.1:{}/slow?ms=5000\n", p.http), Vec::new(), 0);
    std::thread::sleep(Duration::from_millis(200));
    let t0 = Instant::now();
    c.cancel();
    let got = wait(w, 2000).expect("no completion after the cancel");
    assert_eq!(got.status, status::CANCELED);
    assert!(t0.elapsed() < Duration::from_millis(500));
    let until = Instant::now() + Duration::from_secs(3);
    while aborted(&p) < a0 + 1 && Instant::now() < until {
        std::thread::sleep(Duration::from_millis(50));
    }
    assert_eq!(aborted(&p), a0 + 1, "the server did not see the canceled client go");
    // A timeout.
    let t0 = Instant::now();
    let (st, _, _) = http::exchange(&req("GET", format!("http://127.0.0.1:{}/slow?ms=3000", p.http), &[], b"", 300), None);
    assert_eq!(st, status::TIMEOUT);
    assert!(t0.elapsed() < Duration::from_millis(1500));
    // A network error.
    let (st, text, _) = http::exchange(&req("GET", "http://127.0.0.1:1/".into(), &[], b"", 5000), None);
    assert_eq!((st, String::from_utf8_lossy(&text).into_owned()), (status::NETWORK, "ConnectionRefused".to_string()));
    let (st, _, _) = http::exchange(&req("GET", "not a url".into(), &[], b"", 5000), None);
    assert_eq!(st, status::NETWORK);
}

/// Connect; (id, protocol).
fn connect(url: &str, protocols: &str, max: u64) -> Result<(u64, String), (u16, String)> {
    let w = waiter();
    let (id, _) = ws::connect(w, url, protocols, Vec::new(), max);
    let c = wait(w, 10_000).expect("no connect completion");
    if c.status == 200 {
        assert_eq!(c.num, id);
        Ok((id, String::from_utf8_lossy(&c.text).into_owned()))
    } else {
        Err((c.status, String::from_utf8_lossy(&c.text).into_owned()))
    }
}

enum Got {
    Msg(bool, Vec<u8>),
    Closed(ws::Closure),
}

fn receive(id: u64, ms: u64) -> Got {
    let until = Instant::now() + Duration::from_millis(ms);
    loop {
        match ws::try_receive(id) {
            ws::Recv::Message(t, d) => return Got::Msg(t, d),
            ws::Recv::Closed(cl) => return Got::Closed(cl),
            ws::Recv::Gone => panic!("connection {id} is gone"),
            ws::Recv::Empty => {}
        }
        let w = waiter();
        if ws::arm(id, w) {
            let left = until.saturating_duration_since(Instant::now()).as_millis() as u64;
            if wait(w, left).is_none() {
                ws::disarm(id, w);
                panic!("nothing received on {id} within {ms} ms");
            }
        }
    }
}

fn text(id: u64, ms: u64) -> String {
    match receive(id, ms) {
        Got::Msg(true, d) => String::from_utf8(d).unwrap(),
        Got::Msg(false, d) => panic!("binary {} bytes, expected text", d.len()),
        Got::Closed(cl) => panic!("closed {cl:?}, expected text"),
    }
}

fn closed(id: u64, ms: u64) -> ws::Closure {
    loop {
        match receive(id, ms) {
            Got::Closed(cl) => return cl,
            Got::Msg(_, _) => {}
        }
    }
}

#[test]
fn net_ws_three_connections_with_http_at_once() {
    let Some(p) = ports() else { return };
    let (a, _) = connect(&format!("ws://127.0.0.1:{}/echo", p.ws), "", 0).unwrap();
    let (b, _) = connect(&format!("ws://127.0.0.1:{}/echo?second", p.ws), "", 0).unwrap();
    let (c, proto) = connect(&format!("wss://127.0.0.1:{}/echo", p.wss), "x,chat", 0).unwrap();
    assert_eq!(proto, "chat");
    let hs: Vec<Waiter> = (0..5)
        .map(|_| {
            let w = waiter();
            http::submit(w, &format!("GET http://127.0.0.1:{}/slow?ms=200\n", p.http), Vec::new(), 10_000);
            w
        })
        .collect();
    for i in 0..1000 {
        for (k, id) in [a, b, c].iter().enumerate() {
            ws::send(*id, true, format!("c{k}-{i}").into_bytes()).unwrap();
        }
    }
    for i in 0..1000 {
        for (k, id) in [a, b, c].iter().enumerate() {
            assert_eq!(text(*id, 10_000), format!("c{k}-{i}"));
        }
    }
    for w in hs {
        assert_eq!(wait(w, 10_000).expect("http").status, 200);
    }
    for id in [a, b, c] {
        assert!(ws::release(id));
    }
}

#[test]
fn net_ws_backpressure_and_a_canceled_receive() {
    let Some(p) = ports() else { return };
    let (f, _) = connect(&format!("ws://127.0.0.1:{}/flood?n=3000", p.ws), "", 0).unwrap();
    for i in 0..3000 {
        assert_eq!(text(f, 10_000), format!("m{i}"));
    }
    ws::release(f);
    let (e, _) = connect(&format!("ws://127.0.0.1:{}/echo", p.ws), "", 0).unwrap();
    let w = waiter();
    assert!(ws::arm(e, w));
    ws::disarm(e, w);
    ws::send(e, true, b"kept".to_vec()).unwrap();
    std::thread::sleep(Duration::from_millis(200));
    assert_eq!(text(e, 2000), "kept");
    ws::release(e);
}

#[test]
fn net_ws_fragments_pings_keepalive_pong_timeout_big() {
    let Some(p) = ports() else { return };
    let u = |path: &str| format!("ws://127.0.0.1:{}{path}", p.ws);
    let (f, _) = connect(&u("/frag"), "", 0).unwrap();
    assert_eq!(text(f, 5000), "one-two-three");
    match receive(f, 5000) {
        Got::Msg(false, d) => assert_eq!(d, vec![1, 2, 3]),
        _ => panic!("expected the binary message"),
    }
    ws::release(f);
    let (pm, _) = connect(&u("/pingme"), "", 0).unwrap();
    assert_eq!(text(pm, 5000), "pong ok p1");
    ws::release(pm);
    // Keepalive Pings after silence (BOINK_WS_KEEPALIVE_MS=300).
    let (k, _) = connect(&u("/count"), "", 0).unwrap();
    std::thread::sleep(Duration::from_millis(1000));
    ws::send(k, true, b"count?".to_vec()).unwrap();
    let n: u32 = text(k, 5000).trim_start_matches("pings=").parse().unwrap();
    assert!(n >= 1, "pings={n}");
    ws::release(k);
    // No Pong: the connection is dead (1006, by the transport).
    let (np, _) = connect(&u("/nopong"), "", 0).unwrap();
    let cl = closed(np, 5000);
    assert_eq!((cl.code, cl.clean, cl.by), (1006, false, ws::By::Transport));
    ws::release(np);
    let (big, _) = connect(&u("/big?n=1000000"), "", 0).unwrap();
    match receive(big, 10_000) {
        Got::Msg(false, d) => assert!(d == body_of(1_000_000), "big message differs"),
        _ => panic!("expected the big binary message"),
    }
    ws::release(big);
}

#[test]
fn net_ws_closing_refusals_protocol_errors_limits() {
    let Some(p) = ports() else { return };
    let u = |path: &str| format!("ws://127.0.0.1:{}{path}", p.ws);
    // The peer closes.
    let (a, _) = connect(&u("/close?code=4001&reason=bye"), "", 0).unwrap();
    assert_eq!(text(a, 5000), "bye-soon");
    assert_eq!(closed(a, 5000), ws::Closure { code: 4001, reason: "bye".into(), clean: true, by: ws::By::Peer });
    assert!(!ws::release(a));
    // We close: sends give `closing`, then `closed` by us once the echo came.
    let (b, _) = connect(&u("/echo"), "", 0).unwrap();
    ws::close(b, 1000, b"done").unwrap();
    assert_eq!(ws::send(b, true, b"x".to_vec()).unwrap_err().0, 4);
    assert_eq!(closed(b, 5000), ws::Closure { code: 1000, reason: "done".into(), clean: true, by: ws::By::Us });
    assert_eq!(ws::send(b, true, b"x".to_vec()).unwrap_err().0, status::GONE);
    ws::release(b);
    // Close codes and payload limits are checked before anything is queued.
    let (c, _) = connect(&u("/echo"), "", 10).unwrap();
    assert_eq!(ws::close(c, 1005, b"").unwrap_err().0, 8);
    assert_eq!(ws::close(c, 1000, &[b'r'; 124]).unwrap_err().0, 8);
    assert_eq!(ws::ping(c, false, vec![0; 126]).unwrap_err(), (9, 126, Vec::new(), Vec::new()));
    assert_eq!(ws::send(c, true, b"eleven byte".to_vec()).unwrap_err(), (6, 11, Vec::new(), Vec::new()));
    assert!(ws::release(c));
    // Refusals and network errors.
    assert_eq!(connect(&u("/refuse"), "", 0).unwrap_err(), (5, "HTTP 403 Forbidden".to_string()));
    assert_eq!(connect("ws://127.0.0.1:1/", "", 0).unwrap_err(), (status::NETWORK, "ConnectionRefused".to_string()));
    // A masked frame from the server: 1002, by us.
    let (d, _) = connect(&u("/badframe"), "", 0).unwrap();
    let cl = closed(d, 5000);
    assert_eq!((cl.code, cl.clean, cl.by), (1002, false, ws::By::Us));
    ws::release(d);
    // A message over max_message: 1009.
    let (e, _) = connect(&u("/big?n=1000"), "", 100).unwrap();
    let cl = closed(e, 5000);
    assert_eq!((cl.code, cl.clean, cl.by), (1009, false, ws::By::Us));
    ws::release(e);
    // A protocol the server picks.
    let (g, proto) = connect(&u("/echo"), "chat", 0).unwrap();
    assert_eq!(proto, "chat");
    ws::release(g);
}
