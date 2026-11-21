//! WebSocket client connections (`Host.ws!` kinds 20 to 28, docs/gpu/DESIGN.md 5.3 and
//! 6.8; blitz-design.md 6.3), one thread per connection, over tungstenite and our own
//! stream (plain TCP, or rustls for `wss://`).
//!
//! The thread owns the socket: DNS, TCP, TLS, the opening handshake, frames, Pong answers
//! (tungstenite's), keepalive Pings, the closing handshake and a bounded inbound queue of
//! whole messages. After the handshake the socket is non-blocking and the thread waits in
//! `poll` on it and on an eventfd that the main thread writes after it queued something.
//!
//! The main thread only touches `Shared` under its lock: sends, closes, Pings and Pongs
//! are queued (never wait); `receive` takes a queued message, or registers its waiter and
//! the thread posts a `ready` completion when a message (or the end) arrives. The message
//! stays queued until the next `receive`, so a canceled receive loses nothing.
//!
//! Closing (roc-websocket semantics): `close` queues a Close and later sends give
//! `closing`; `receive` gives the messages still queued, then `closed` (`by = us`, clean
//! once the peer's Close arrived, within 5 s). A peer's Close is echoed by tungstenite at
//! once, then `closed` (`by = peer`). A message over `max_message` fails the connection with
//! 1009, invalid UTF-8 with 1007, other protocol errors with 1002 (`by = us`, not clean);
//! a broken socket or a missing Pong is 1006 (`by = transport`). The end of the scope that
//! owns a connection (`release`) closes it with 1001.

use super::{Cancel, post, status};
use crate::completion::{Queue, Waiter};
use std::collections::{HashMap, VecDeque};
use std::io::{self, Read, Write};
use std::net::{Shutdown, TcpStream, ToSocketAddrs};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};
use tungstenite::protocol::{CloseFrame, WebSocketConfig, frame::coding::CloseCode};
use tungstenite::{Error as WsError, Message, WebSocket, client::IntoClientRequest};

/// Ping after this much silence; no Pong this long after it: the connection is dead.
/// `SHP_WS_KEEPALIVE_MS` sets both (the wire tests use 300 ms).
pub const KEEPALIVE_DEFAULT: Duration = Duration::from_secs(30);

fn keepalive() -> Duration {
    static K: std::sync::OnceLock<Duration> = std::sync::OnceLock::new();
    *K.get_or_init(|| std::env::var("SHP_WS_KEEPALIVE_MS").ok().and_then(|v| v.parse::<u64>().ok()).filter(|&ms| ms > 0).map(Duration::from_millis).unwrap_or(KEEPALIVE_DEFAULT))
}
/// The closing handshake gives up after this.
pub const CLOSE_TIMEOUT: Duration = Duration::from_secs(5);
/// DNS, TCP, TLS and the upgrade together.
pub const CONNECT_TIMEOUT: Duration = Duration::from_secs(30);
/// The inbound queue: at this many messages or bytes the thread stops reading.
pub const MAX_QUEUE_MESSAGES: usize = 1024;
pub const MAX_QUEUE_BYTES: usize = 16 << 20;
pub const DEFAULT_MAX_MESSAGE: u64 = 16 << 20;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum By {
    Peer = 0,
    Us = 1,
    Transport = 2,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Closure {
    pub code: u16,
    pub reason: String,
    pub clean: bool,
    pub by: By,
}

enum Out {
    Text(String),
    Binary(Vec<u8>),
    Ping(Vec<u8>),
    Pong(Vec<u8>),
    Close(u16, String),
}

#[derive(Default)]
struct Shared {
    inbox: VecDeque<(bool, Vec<u8>)>,
    inbox_bytes: usize,
    out: VecDeque<Out>,
    out_bytes: u64,
    closure: Option<Closure>,
    /// Our Close is queued or sent (close!, or the scope's end).
    closing: Option<(u16, String)>,
    released: bool,
    waiter: Option<Waiter>,
}

pub struct Conn {
    id: u64,
    max: u64,
    sh: Mutex<Shared>,
    wake: OwnedFd,
    /// A clone of the socket, to shut it down from the main thread (cancel, stop).
    sock: Mutex<Option<TcpStream>>,
    q: Queue,
}

impl Conn {
    fn lock(&self) -> MutexGuard<'_, Shared> {
        self.sh.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn poke(&self) {
        let one: u64 = 1;
        unsafe { libc::write(self.wake.as_raw_fd(), &one as *const u64 as *const libc::c_void, 8) };
    }

    fn shutdown(&self) {
        if let Some(s) = self.sock.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
            let _ = s.shutdown(Shutdown::Both);
        }
    }

    /// Wake the receive waiting on this connection, if any (from the thread).
    fn notify(&self, sh: &mut Shared) {
        if let Some(w) = sh.waiter.take() {
            post(&self.q, w, status::OK, 0, Vec::new(), Vec::new());
        }
    }
}

static NEXT: AtomicU64 = AtomicU64::new(1);
static CONNS: Mutex<Option<HashMap<u64, Arc<Conn>>>> = Mutex::new(None);
/// Set by `stop_all`: every connection thread ends by then.
static STOP_BY: Mutex<Option<Instant>> = Mutex::new(None);

fn conns() -> MutexGuard<'static, Option<HashMap<u64, Arc<Conn>>>> {
    CONNS.lock().unwrap_or_else(|e| e.into_inner())
}

fn get(id: u64) -> Option<Arc<Conn>> {
    conns().as_ref().and_then(|m| m.get(&id).cloned())
}

fn stop_by() -> Option<Instant> {
    *STOP_BY.lock().unwrap_or_else(|e| e.into_inner())
}

/// The close codes an endpoint may send (RFC 6455 7.4).
pub fn sendable_code(code: u16) -> bool {
    (1000..=1003).contains(&code) || (1007..=1014).contains(&code) || (3000..=4999).contains(&code)
}

// ================================================================ the main thread's side

/// Kind 20: start connecting; the completion goes to `w` (200 with the id and the
/// protocol, 5 refused, 0 network error). The id is known now; the handle cancels.
pub fn connect(w: Waiter, url: &str, protocols: &str, headers: Vec<(String, String)>, max: u64) -> (u64, Arc<Cancel>) {
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let fd = unsafe { libc::eventfd(0, libc::EFD_CLOEXEC | libc::EFD_NONBLOCK) };
    if fd < 0 {
        crate::roc::fatal("hostio: eventfd failed");
    }
    let conn = Arc::new(Conn {
        id,
        max: if max == 0 { DEFAULT_MAX_MESSAGE } else { max },
        sh: Mutex::new(Shared::default()),
        wake: unsafe { OwnedFd::from_raw_fd(fd) },
        sock: Mutex::new(None),
        q: super::queue(),
    });
    conns().get_or_insert_with(HashMap::new).insert(id, conn.clone());
    let c = Cancel::new();
    let cc = c.clone();
    let url = url.to_string();
    let protocols = protocols.to_string();
    super::spawn_thread(&format!("shp-ws-{id}"), move || thread_main(conn, w, url, protocols, headers, cc));
    (id, c)
}

/// What a receive finds.
pub enum Recv {
    Message(bool, Vec<u8>),
    Closed(Closure),
    Empty,
    Gone,
}

pub fn try_receive(id: u64) -> Recv {
    let Some(c) = get(id) else { return Recv::Gone };
    let mut sh = c.lock();
    if let Some((text, data)) = sh.inbox.pop_front() {
        sh.inbox_bytes -= data.len();
        drop(sh);
        // Room in the queue again: the thread may read.
        c.poke();
        return Recv::Message(text, data);
    }
    match &sh.closure {
        Some(cl) => Recv::Closed(cl.clone()),
        None => Recv::Empty,
    }
}

/// Register the receive's waiter, unless something arrived meanwhile (false).
pub fn arm(id: u64, w: Waiter) -> bool {
    let Some(c) = get(id) else { return false };
    let mut sh = c.lock();
    if !sh.inbox.is_empty() || sh.closure.is_some() {
        return false;
    }
    sh.waiter = Some(w);
    true
}

pub fn disarm(id: u64, w: Waiter) {
    if let Some(c) = get(id) {
        let mut sh = c.lock();
        if sh.waiter == Some(w) {
            sh.waiter = None;
        }
    }
}

/// The answer of a call that does not wait: Ok, or the error (status, num, text, body).
pub type Res = Result<u64, (u16, u64, Vec<u8>, Vec<u8>)>;

pub fn closed_err(cl: &Closure) -> (u16, u64, Vec<u8>, Vec<u8>) {
    (status::GONE, cl.code as u64, cl.reason.as_bytes().to_vec(), vec![cl.clean as u8, cl.by as u8])
}

/// A connection the app no longer owns (its scope ended): closed 1001 by us.
pub fn stale_err() -> (u16, u64, Vec<u8>, Vec<u8>) {
    closed_err(&Closure { code: 1001, reason: String::new(), clean: true, by: By::Us })
}

fn queue_out(id: u64, out: Out, len: u64, limit: Option<u64>) -> Res {
    let Some(c) = get(id) else { return Err(stale_err()) };
    let mut sh = c.lock();
    if let Some(cl) = &sh.closure {
        return Err(closed_err(cl));
    }
    if sh.closing.is_some() {
        return Err((4, 0, Vec::new(), Vec::new()));
    }
    if let Some(m) = limit {
        if len > m {
            return Err((6, len, Vec::new(), Vec::new()));
        }
    }
    sh.out_bytes += len;
    sh.out.push_back(out);
    drop(sh);
    c.poke();
    Ok(0)
}

/// Kinds 21, 22.
pub fn send(id: u64, text: bool, data: Vec<u8>) -> Res {
    let max = get(id).map(|c| c.max);
    let len = data.len() as u64;
    let out = if text { Out::Text(String::from_utf8_lossy(&data).into_owned()) } else { Out::Binary(data) };
    queue_out(id, out, len, max)
}

/// Kinds 26, 27.
pub fn ping(id: u64, pong: bool, data: Vec<u8>) -> Res {
    if data.len() > 125 {
        return Err((9, data.len() as u64, Vec::new(), Vec::new()));
    }
    queue_out(id, if pong { Out::Pong(data) } else { Out::Ping(data) }, 0, None)
}

/// Kind 25.
pub fn close(id: u64, code: u16, reason: &[u8]) -> Res {
    if !sendable_code(code) {
        return Err((8, 0, b"this close code may not be sent".to_vec(), Vec::new()));
    }
    if reason.len() > 123 {
        return Err((8, 0, b"the reason is over 123 bytes".to_vec(), Vec::new()));
    }
    let Ok(r) = std::str::from_utf8(reason) else { return Err((8, 0, b"the reason is not UTF-8".to_vec(), Vec::new())) };
    let Some(c) = get(id) else { return Err(stale_err()) };
    let mut sh = c.lock();
    if let Some(cl) = &sh.closure {
        return Err(closed_err(cl));
    }
    if sh.closing.is_some() {
        return Err((4, 0, Vec::new(), Vec::new()));
    }
    sh.closing = Some((code, r.to_string()));
    sh.out.push_back(Out::Close(code, r.to_string()));
    drop(sh);
    c.poke();
    Ok(0)
}

/// Kind 28.
pub fn buffered(id: u64) -> Res {
    let Some(c) = get(id) else { return Err(stale_err()) };
    let sh = c.lock();
    if let Some(cl) = &sh.closure {
        if sh.inbox.is_empty() {
            return Err(closed_err(cl));
        }
    }
    Ok(sh.out_bytes)
}

/// The scope that owns the connection ended (or its connect was canceled): Close 1001
/// unless it is closed or closing; the id is gone for the app. True when a Close went out.
pub fn release(id: u64) -> bool {
    let Some(c) = conns().as_mut().and_then(|m| m.remove(&id)) else { return false };
    let mut sh = c.lock();
    sh.released = true;
    let sent = sh.closure.is_none() && sh.closing.is_none();
    if sent {
        sh.closing = Some((1001, String::new()));
        sh.out.push_back(Out::Close(1001, String::new()));
    }
    drop(sh);
    c.poke();
    sent
}

/// R17: every connection closes (1001) and its thread ends within 2 s.
pub fn stop_all() {
    *STOP_BY.lock().unwrap_or_else(|e| e.into_inner()) = Some(Instant::now() + Duration::from_millis(1800));
    let ids: Vec<u64> = conns().as_ref().map(|m| m.keys().copied().collect()).unwrap_or_default();
    for id in ids {
        release(id);
    }
}

/// Connections still known to the app.
pub fn open_count() -> usize {
    conns().as_ref().map(|m| m.len()).unwrap_or(0)
}

// ================================================================ the connection thread

enum Stream {
    Plain(TcpStream),
    Tls(Box<rustls::StreamOwned<rustls::ClientConnection, TcpStream>>),
}

impl Stream {
    fn tcp(&self) -> &TcpStream {
        match self {
            Stream::Plain(s) => s,
            Stream::Tls(s) => &s.sock,
        }
    }
}

impl Read for Stream {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        match self {
            Stream::Plain(s) => s.read(b),
            Stream::Tls(s) => s.read(b),
        }
    }
}

impl Write for Stream {
    fn write(&mut self, b: &[u8]) -> io::Result<usize> {
        match self {
            Stream::Plain(s) => s.write(b),
            Stream::Tls(s) => s.write(b),
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        match self {
            Stream::Plain(s) => s.flush(),
            Stream::Tls(s) => s.flush(),
        }
    }
}

struct Target {
    tls: bool,
    host: String,
    port: u16,
}

fn target(url: &str) -> Result<Target, String> {
    let (tls, rest) = if let Some(r) = url.strip_prefix("wss://") {
        (true, r)
    } else if let Some(r) = url.strip_prefix("ws://") {
        (false, r)
    } else {
        return Err("UnsupportedUriScheme".into());
    };
    let auth = rest.split(['/', '?', '#']).next().unwrap_or("");
    let auth = auth.rsplit('@').next().unwrap_or(auth);
    let (host, port) = if let Some(h) = auth.strip_prefix('[') {
        let (h, p) = h.split_once(']').ok_or("InvalidUrl")?;
        (h.to_string(), p.strip_prefix(':').map(|p| p.parse::<u16>()).transpose().map_err(|_| "InvalidUrl")?)
    } else {
        match auth.rsplit_once(':') {
            Some((h, p)) => (h.to_string(), Some(p.parse::<u16>().map_err(|_| "InvalidUrl")?)),
            None => (auth.to_string(), None),
        }
    };
    if host.is_empty() {
        return Err("InvalidUrl".into());
    }
    Ok(Target { tls, host, port: port.unwrap_or(if tls { 443 } else { 80 }) })
}

enum Opened {
    Ok(WebSocket<Stream>, String),
    Refused(String),
    Failed(String),
}

fn open(conn: &Conn, url: &str, protocols: &str, headers: &[(String, String)], c: &Cancel) -> Opened {
    let deadline = Instant::now() + CONNECT_TIMEOUT;
    let t = match target(url) {
        Ok(t) => t,
        Err(e) => return Opened::Failed(e),
    };
    let addrs: Vec<std::net::SocketAddr> = match (t.host.as_str(), t.port).to_socket_addrs() {
        Ok(a) => a.collect(),
        Err(_) => return Opened::Failed("UnknownHostName".into()),
    };
    let mut last = String::from("UnknownHostName");
    let mut tcp = None;
    for a in addrs {
        if c.is_canceled() {
            return Opened::Failed("Canceled".into());
        }
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Opened::Failed("Timeout".into());
        }
        match TcpStream::connect_timeout(&a, left) {
            Ok(s) => {
                tcp = Some(s);
                break;
            }
            Err(e) => last = super::kind_name(&e),
        }
    }
    let Some(tcp) = tcp else { return Opened::Failed(last) };
    let _ = tcp.set_nodelay(true);
    if let Ok(cl) = tcp.try_clone() {
        *conn.sock.lock().unwrap_or_else(|e| e.into_inner()) = Some(cl);
    }
    let sc = conn.sock.lock().unwrap_or_else(|e| e.into_inner()).as_ref().and_then(|s| s.try_clone().ok());
    c.on_cancel(move || {
        if let Some(s) = sc {
            let _ = s.shutdown(Shutdown::Both);
        }
    });
    let left = deadline.saturating_duration_since(Instant::now()).max(Duration::from_millis(1));
    let _ = tcp.set_read_timeout(Some(left));
    let _ = tcp.set_write_timeout(Some(left));
    let stream = if t.tls {
        let cfg = match super::tls::client_config() {
            Ok(c) => c,
            Err(e) => return Opened::Failed(format!("TlsFailure: {e}")),
        };
        let name = match rustls::pki_types::ServerName::try_from(t.host.clone()) {
            Ok(n) => n,
            Err(_) => return Opened::Failed("InvalidUrl".into()),
        };
        match rustls::ClientConnection::new(cfg, name) {
            Ok(cc) => Stream::Tls(Box::new(rustls::StreamOwned::new(cc, tcp))),
            Err(e) => return Opened::Failed(format!("TlsFailure: {e}")),
        }
    } else {
        Stream::Plain(tcp)
    };
    let mut req = match url.into_client_request() {
        Ok(r) => r,
        Err(_) => return Opened::Failed("InvalidUrl".into()),
    };
    if !protocols.is_empty() {
        match protocols.parse() {
            Ok(v) => {
                req.headers_mut().insert("Sec-WebSocket-Protocol", v);
            }
            Err(_) => return Opened::Failed("BadHeader".into()),
        }
    }
    for (n, v) in headers {
        let (Ok(n), Ok(v)) = (tungstenite::http::HeaderName::from_bytes(n.as_bytes()), tungstenite::http::HeaderValue::from_str(v)) else {
            return Opened::Failed("BadHeader".into());
        };
        req.headers_mut().append(n, v);
    }
    let max = conn.max as usize;
    let cfg = WebSocketConfig::default().max_message_size(Some(max)).max_frame_size(Some(max));
    match tungstenite::client::client_with_config(req, stream, Some(cfg)) {
        Ok((ws, resp)) => {
            let proto = resp.headers().get("sec-websocket-protocol").and_then(|v| v.to_str().ok()).unwrap_or("").to_string();
            Opened::Ok(ws, proto)
        }
        Err(tungstenite::HandshakeError::Failure(WsError::Http(r))) => {
            let s = r.status();
            Opened::Refused(format!("HTTP {} {}", s.as_u16(), s.canonical_reason().unwrap_or("")).trim_end().to_string())
        }
        Err(tungstenite::HandshakeError::Failure(e)) => Opened::Failed(handshake_error(&e)),
        Err(tungstenite::HandshakeError::Interrupted(_)) => Opened::Failed("Timeout".into()),
    }
}

fn handshake_error(e: &WsError) -> String {
    match e {
        WsError::Io(io) if matches!(io.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => "Timeout".into(),
        WsError::Io(io) => super::kind_name(io),
        WsError::Tls(t) => format!("TlsFailure: {t}"),
        WsError::Protocol(p) => format!("HandshakeFailed: {p}"),
        other => format!("{other}"),
    }
}

fn thread_main(conn: Arc<Conn>, w: Waiter, url: String, protocols: String, headers: Vec<(String, String)>, c: Arc<Cancel>) {
    let opened = open(&conn, &url, &protocols, &headers, &c);
    c.clear();
    let (mut ws, proto) = match opened {
        _ if c.is_canceled() => {
            post(&conn.q, w, status::CANCELED, 0, Vec::new(), Vec::new());
            conn.shutdown();
            conns().as_mut().map(|m| m.remove(&conn.id));
            return;
        }
        Opened::Ok(ws, p) => (ws, p),
        Opened::Refused(why) => {
            conns().as_mut().map(|m| m.remove(&conn.id));
            return post(&conn.q, w, 5, 0, why, Vec::new());
        }
        Opened::Failed(why) => {
            conns().as_mut().map(|m| m.remove(&conn.id));
            return post(&conn.q, w, status::NETWORK, 0, why, Vec::new());
        }
    };
    let _ = ws.get_ref().tcp().set_nonblocking(true);
    post(&conn.q, w, status::OK, conn.id, proto, Vec::new());
    run(&conn, &mut ws);
    conn.shutdown();
}

/// The connection's loop until its end (closure, and the socket is done or timed out).
fn run(conn: &Conn, ws: &mut WebSocket<Stream>) {
    let sock: RawFd = ws.get_ref().tcp().as_raw_fd();
    let mut last_rx = Instant::now();
    let mut ping_at: Option<Instant> = None;
    let mut close_at: Option<Instant> = None;
    let mut want_write = false;
    // After the closure: wait for the peer to close the socket (or a timeout), then end.
    let mut end_at: Option<Instant> = None;
    loop {
        // 1. What the app queued.
        let outs: Vec<Out> = {
            let mut sh = conn.lock();
            sh.out_bytes = 0;
            sh.out.drain(..).collect()
        };
        for o in outs {
            let r = match o {
                Out::Text(t) => ws.write(Message::text(t)),
                Out::Binary(b) => ws.write(Message::binary(b)),
                Out::Ping(p) => ws.write(Message::Ping(p.into())),
                Out::Pong(p) => ws.write(Message::Pong(p.into())),
                Out::Close(code, reason) => {
                    close_at.get_or_insert(Instant::now());
                    ws.close(Some(CloseFrame { code: CloseCode::from(code), reason: reason.into() }))
                }
            };
            match r {
                Ok(()) => {}
                Err(WsError::Io(e)) if e.kind() == io::ErrorKind::WouldBlock => want_write = true,
                Err(WsError::Protocol(_)) | Err(WsError::AlreadyClosed) | Err(WsError::ConnectionClosed) => {}
                Err(e) => {
                    fail(conn, ws, &e);
                    end_at.get_or_insert(Instant::now());
                }
            }
        }
        if ws.can_write() || want_write {
            match ws.flush() {
                Ok(()) => want_write = false,
                Err(WsError::Io(e)) if e.kind() == io::ErrorKind::WouldBlock => want_write = true,
                Err(WsError::ConnectionClosed) | Err(WsError::AlreadyClosed) => want_write = false,
                Err(e) => {
                    want_write = false;
                    fail(conn, ws, &e);
                    end_at.get_or_insert(Instant::now());
                }
            }
        }
        // 2. Read while the inbound queue has room.
        let full = {
            let sh = conn.lock();
            sh.inbox.len() >= MAX_QUEUE_MESSAGES || sh.inbox_bytes >= MAX_QUEUE_BYTES
        };
        let mut done = false;
        if !full {
            loop {
                match ws.read() {
                    Ok(m) => {
                        last_rx = Instant::now();
                        ping_at = None;
                        match m {
                            Message::Text(t) => push(conn, true, t.as_bytes().to_vec()),
                            Message::Binary(b) => push(conn, false, b.to_vec()),
                            Message::Close(f) => {
                                let mut sh = conn.lock();
                                if sh.closure.is_none() {
                                    let cl = match &sh.closing {
                                        Some((code, reason)) => Closure { code: *code, reason: reason.clone(), clean: true, by: By::Us },
                                        None => Closure {
                                            code: f.as_ref().map(|f| u16::from(f.code)).unwrap_or(1005),
                                            reason: f.as_ref().map(|f| f.reason.to_string()).unwrap_or_default(),
                                            clean: true,
                                            by: By::Peer,
                                        },
                                    };
                                    sh.closure = Some(cl);
                                    conn.notify(&mut sh);
                                }
                                drop(sh);
                                let _ = ws.flush();
                                end_at.get_or_insert(Instant::now());
                            }
                            _ => {}
                        }
                        if conn.lock().inbox.len() >= MAX_QUEUE_MESSAGES {
                            break;
                        }
                    }
                    Err(WsError::Io(e)) if e.kind() == io::ErrorKind::WouldBlock => break,
                    Err(WsError::ConnectionClosed) | Err(WsError::AlreadyClosed) => {
                        set_closure(conn, Closure { code: 1006, reason: String::new(), clean: false, by: By::Transport });
                        done = true;
                        break;
                    }
                    Err(e) => {
                        fail(conn, ws, &e);
                        done = true;
                        break;
                    }
                }
            }
        }
        if done {
            return;
        }
        // 3. Timers: keepalive, the closing handshake, the end, the exit.
        let now = Instant::now();
        let closed = conn.lock().closure.is_some();
        if !closed {
            match ping_at {
                None if now.duration_since(last_rx) >= keepalive() && close_at.is_none() => {
                    ping_at = Some(now);
                    let _ = ws.write(Message::Ping(Vec::new().into()));
                    let _ = ws.flush();
                }
                Some(p) if now.duration_since(p) >= keepalive() => {
                    set_closure(conn, Closure { code: 1006, reason: String::new(), clean: false, by: By::Transport });
                    return;
                }
                _ => {}
            }
            if let Some(t) = close_at {
                if now.duration_since(t) >= CLOSE_TIMEOUT {
                    let (code, reason) = conn.lock().closing.clone().unwrap_or((1001, String::new()));
                    set_closure(conn, Closure { code, reason, clean: false, by: By::Us });
                    return;
                }
            }
        }
        if let Some(t) = end_at {
            if now.duration_since(t) >= CLOSE_TIMEOUT {
                return;
            }
        }
        let stop = stop_by();
        if let Some(s) = stop {
            if now >= s {
                let (code, reason) = conn.lock().closing.clone().unwrap_or((1001, String::new()));
                set_closure(conn, Closure { code, reason, clean: false, by: By::Us });
                return;
            }
        }
        // 4. Wait for the socket, the app, or the next timer.
        let mut next = if let Some(p) = ping_at { p + keepalive() } else { last_rx + keepalive() };
        if let Some(t) = close_at {
            next = next.min(t + CLOSE_TIMEOUT);
        }
        if let Some(t) = end_at {
            next = next.min(t + CLOSE_TIMEOUT);
        }
        if let Some(s) = stop {
            next = next.min(s);
        }
        let ms = next.saturating_duration_since(Instant::now()).as_millis().min(i32::MAX as u128) as i32;
        let full = {
            let sh = conn.lock();
            sh.inbox.len() >= MAX_QUEUE_MESSAGES || sh.inbox_bytes >= MAX_QUEUE_BYTES
        };
        let mut ev = 0;
        if !full {
            ev |= libc::POLLIN;
        }
        if want_write {
            ev |= libc::POLLOUT;
        }
        let mut fds = [libc::pollfd { fd: sock, events: ev, revents: 0 }, libc::pollfd { fd: conn.wake.as_raw_fd(), events: libc::POLLIN, revents: 0 }];
        unsafe { libc::poll(fds.as_mut_ptr(), 2, ms.max(0)) };
        if fds[1].revents != 0 {
            let mut v: u64 = 0;
            unsafe { libc::read(conn.wake.as_raw_fd(), &mut v as *mut u64 as *mut libc::c_void, 8) };
        }
    }
}

fn push(conn: &Conn, text: bool, data: Vec<u8>) {
    let mut sh = conn.lock();
    sh.inbox_bytes += data.len();
    sh.inbox.push_back((text, data));
    conn.notify(&mut sh);
}

fn set_closure(conn: &Conn, cl: Closure) {
    let mut sh = conn.lock();
    if sh.closure.is_none() {
        sh.closure = Some(cl);
    }
    conn.notify(&mut sh);
}

/// Fail the connection after an error (RFC 6455 7.1.7): a Close with the code for a
/// protocol error, then the closure (`by = us`, not clean); a broken socket is 1006.
fn fail(conn: &Conn, ws: &mut WebSocket<Stream>, e: &WsError) {
    let code = match e {
        WsError::Capacity(_) => 1009,
        WsError::Utf8(_) => 1007,
        WsError::Protocol(tungstenite::error::ProtocolError::ResetWithoutClosingHandshake) => 0,
        WsError::Protocol(_) => 1002,
        _ => 0,
    };
    if code == 0 {
        set_closure(conn, Closure { code: 1006, reason: String::new(), clean: false, by: By::Transport });
        return;
    }
    let _ = ws.close(Some(CloseFrame { code: CloseCode::from(code), reason: "".into() }));
    let _ = ws.flush();
    set_closure(conn, Closure { code, reason: String::new(), clean: false, by: By::Us });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn targets() {
        let t = target("wss://example.com/x?y").unwrap();
        assert!(t.tls && t.host == "example.com" && t.port == 443);
        let t = target("ws://127.0.0.1:8080").unwrap();
        assert!(!t.tls && t.host == "127.0.0.1" && t.port == 8080);
        let t = target("ws://[::1]:9/p").unwrap();
        assert!(t.host == "::1" && t.port == 9);
        assert!(target("http://a").is_err());
        assert!(sendable_code(1000) && !sendable_code(1005) && !sendable_code(1006) && sendable_code(4999));
    }
}
